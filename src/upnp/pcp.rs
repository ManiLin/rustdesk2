use hbb_common::{
    bail,
    rand::{rngs::OsRng, RngCore},
    tokio::{net::UdpSocket, task::spawn_blocking},
    ResultType,
};
use std::{
    net::{Ipv6Addr, SocketAddrV4},
    time::Duration,
};

const VERSION: u8 = 2;
const MAP: u8 = 1;
const MAP_RESPONSE: u8 = 0x80 | MAP;
const TCP: u8 = 6;
const SERVER_PORT: u16 = 5351;
const MAP_SIZE: usize = 60;
const MAX_MESSAGE_SIZE: usize = 1100;

pub(super) struct Client {
    socket: UdpSocket,
    local: SocketAddrV4,
    nonce: [u8; 12],
}

impl Client {
    pub(super) async fn connect(local: SocketAddrV4) -> ResultType<Self> {
        let local_ip = *local.ip();
        let gateway = spawn_blocking(move || {
            default_net::get_interfaces()
                .into_iter()
                .filter(|interface| interface.ipv4.iter().any(|net| net.addr == local_ip))
                .find_map(|interface| interface.gateway)
        })
        .await?
        .ok_or_else(|| hbb_common::anyhow::anyhow!("No PCP gateway on the IPv4 interface"))?;
        let socket = UdpSocket::bind(SocketAddrV4::new(local_ip, 0)).await?;
        socket.connect((gateway.ip_addr, SERVER_PORT)).await?;
        let mut nonce = [0; 12];
        OsRng.try_fill_bytes(&mut nonce)?;
        Ok(Self {
            socket,
            local,
            nonce,
        })
    }

    pub(super) async fn map(
        &self,
        requested: SocketAddrV4,
        lifetime: u32,
    ) -> ResultType<Option<(SocketAddrV4, Duration)>> {
        let mut request = [0; MAP_SIZE];
        request[0] = VERSION;
        request[1] = MAP;
        request[4..8].copy_from_slice(&lifetime.to_be_bytes());
        request[8..24].copy_from_slice(&self.local.ip().to_ipv6_mapped().octets());
        request[24..36].copy_from_slice(&self.nonce);
        request[36] = TCP;
        request[40..42].copy_from_slice(&self.local.port().to_be_bytes());
        request[42..44].copy_from_slice(&requested.port().to_be_bytes());
        request[44..60].copy_from_slice(&requested.ip().to_ipv6_mapped().octets());
        self.socket.send(&request).await?;

        let mut reply = [0; MAX_MESSAGE_SIZE + 1];
        loop {
            let size = self.socket.recv(&mut reply).await?;
            if !(24..=MAX_MESSAGE_SIZE).contains(&size) || size % 4 != 0 || reply[1] != MAP_RESPONSE
            {
                continue;
            }
            if reply[0] != VERSION && reply[3] != 1 {
                continue;
            }
            if size >= MAP_SIZE
                && (reply[24..36] != self.nonce
                    || reply[36] != TCP
                    || reply[40..42] != self.local.port().to_be_bytes())
            {
                continue;
            }
            if reply[3] != 0 {
                bail!("PCP MAP returned result code {}", reply[3]);
            }
            if size < MAP_SIZE {
                continue;
            }
            let granted = u32::from_be_bytes(reply[4..8].try_into()?);
            if lifetime == 0 && granted == 0 {
                return Ok(None);
            }
            if lifetime == 0 || granted == 0 {
                // Ignore delayed responses to an earlier MAP on this socket.
                continue;
            }
            let external_ip = Ipv6Addr::from(<[u8; 16]>::try_from(&reply[44..60])?)
                .to_ipv4_mapped()
                .ok_or_else(|| hbb_common::anyhow::anyhow!("PCP did not assign an IPv4 address"))?;
            let external_port = u16::from_be_bytes(reply[42..44].try_into()?);
            return Ok(Some((
                SocketAddrV4::new(external_ip, external_port),
                Duration::from_secs(u64::from(granted)),
            )));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use hbb_common::tokio::{self, time::timeout};
    use std::net::Ipv4Addr;

    #[tokio::test]
    async fn map_ignores_wrong_nonce_and_uses_same_nonce_for_removal() {
        let router = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        let socket = UdpSocket::bind("127.0.0.1:0").await.unwrap();
        socket.connect(router.local_addr().unwrap()).await.unwrap();
        let client = Client {
            socket,
            local: "127.0.0.1:48000".parse().unwrap(),
            nonce: [17; 12],
        };
        let external: SocketAddrV4 = "192.0.2.1:43000".parse().unwrap();

        let exchange = async {
            let mut request = [0; MAP_SIZE];
            let (size, from) = router.recv_from(&mut request).await.unwrap();
            assert_eq!(size, MAP_SIZE);
            assert_eq!(&request[..2], &[VERSION, MAP]);
            assert_eq!(&request[24..36], &client.nonce);
            assert_eq!(request[36], TCP);
            assert_eq!(&request[40..42], &client.local.port().to_be_bytes());
            assert_eq!(
                u16::from_be_bytes(request[42..44].try_into().unwrap()),
                48000
            );
            assert_eq!(
                &request[44..60],
                &Ipv4Addr::UNSPECIFIED.to_ipv6_mapped().octets()
            );

            let mut response = [0; MAP_SIZE];
            response[..2].copy_from_slice(&[VERSION, MAP_RESPONSE]);
            response[4..8].copy_from_slice(&30u32.to_be_bytes());
            response[24..42].copy_from_slice(&request[24..42]);
            response[42..44].copy_from_slice(&external.port().to_be_bytes());
            response[44..60].copy_from_slice(&external.ip().to_ipv6_mapped().octets());

            response[24] ^= 1;
            router.send_to(&response, from).await.unwrap();
            response[24] ^= 1;
            router.send_to(&response, from).await.unwrap();

            let (_, from) = router.recv_from(&mut request).await.unwrap();
            assert_eq!(&request[4..8], &[0; 4]);
            assert_eq!(&request[24..60], &response[24..60]);
            response[4..8].fill(0);
            router.send_to(&response, from).await.unwrap();
        };
        let use_mapping = async {
            let requested = SocketAddrV4::new(Ipv4Addr::UNSPECIFIED, 48000);
            let granted = client.map(requested, 120).await.unwrap();
            assert_eq!(granted, Some((external, Duration::from_secs(30))));
            assert_eq!(client.map(external, 0).await.unwrap(), None);
        };
        timeout(Duration::from_secs(2), async {
            tokio::join!(exchange, use_mapping);
        })
        .await
        .unwrap();
    }
}
