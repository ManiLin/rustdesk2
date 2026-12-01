use hbb_common::{bail, tokio, ResultType, Stream};
use std::{
    net::{Ipv4Addr, SocketAddr},
    time::Duration,
};
use tokio::{io::AsyncWriteExt, net::TcpStream};
use uuid::Uuid;

// The rendezvous messages already reserve an int32 for a UPnP port.
// In PunchHoleRequest and PunchHole, -1 advertises support for a mapped TCP offer.
pub(crate) const TCP_OFFER_SUPPORTED: i32 = -1;
pub(crate) const CONNECT_TIMEOUT: Duration = Duration::from_secs(2);

fn is_public_ipv4(ip: Ipv4Addr) -> bool {
    !matches!(
        ip.octets(),
        [0 | 10 | 127 | 224..=255, ..]
            | [100, 64..=127, ..]
            | [169, 254, ..]
            | [172, 16..=31, ..]
            | [192, 0, 0 | 2, _]
            | [192, 168, ..]
            | [198, 18 | 19, ..]
            | [198, 51, 100, _]
            | [203, 0, 113, _]
    )
}

pub(crate) async fn connect(addr: SocketAddr, port: i32, ticket: &str) -> ResultType<Stream> {
    let SocketAddr::V4(addr) = addr else {
        bail!("Invalid UPnP address");
    };
    if port <= 0 || i32::from(addr.port()) != port || !is_public_ipv4(*addr.ip()) {
        bail!("Invalid UPnP address");
    }
    let ticket = Uuid::parse_str(ticket)?;
    let mut stream = TcpStream::connect(addr).await?;
    stream.set_nodelay(true)?;
    stream.write_all(ticket.as_bytes()).await?;
    let local_addr = stream.local_addr()?;
    Ok(Stream::from(stream, local_addr))
}

#[cfg(windows)]
pub(crate) use mapping::{enabled, Mapping};

#[cfg(windows)]
mod mapping {
    use super::*;
    use hbb_common::{
        config::{self, Config},
        log, try_into_v4,
    };
    use igd_next::{
        aio::{
            tokio::{search_gateway, Tokio},
            Gateway,
        },
        PortMappingProtocol::TCP,
        SearchOptions,
    };
    use std::{
        future::Future,
        net::{IpAddr, SocketAddrV4},
    };
    use tokio::{
        io::AsyncReadExt,
        net::TcpListener,
        sync::{Semaphore, SemaphorePermit},
        time::{interval_at, timeout, Instant},
    };

    const MAPPING_LEASE: u32 = 120;
    const LEASE_DURATION: Duration = Duration::from_secs(MAPPING_LEASE as u64);
    const MAPPING_DESCRIPTION: &str = "TnursRemoteDesk";
    const ROUTER_TIMEOUT: Duration = Duration::from_millis(1100);
    const ACCEPT_TIMEOUT: Duration = Duration::from_secs(4);
    const RENEW_INTERVAL: Duration = Duration::from_secs(60);
    static PENDING_MAPPINGS: Semaphore = Semaphore::const_new(2);

    pub(crate) fn enabled() -> bool {
        Config::get_option("allow-upnp-p2p") == "Y"
            && Config::get_option("stop-service") != "Y"
            && !config::is_disable_tcp_listen()
    }

    pub(crate) struct Mapping {
        gateway: Gateway<Tokio>,
        listener: TcpListener,
        local_addr: SocketAddr,
        external_port: u16,
        expires_at: Instant,
        pending: SemaphorePermit<'static>,
    }

    impl Mapping {
        pub(crate) async fn open(local_addr: SocketAddr) -> ResultType<Self> {
            let pending = PENDING_MAPPINGS.try_acquire()?;
            let SocketAddr::V4(local_addr) = try_into_v4(local_addr) else {
                bail!("UPnP requires an IPv4 route to the ID server");
            };
            let bind_addr = SocketAddrV4::new(*local_addr.ip(), 0).into();
            timeout(ROUTER_TIMEOUT, async {
                let listener = TcpListener::bind(bind_addr).await?;
                let local_addr = listener.local_addr()?;
                let gateway = search_gateway(SearchOptions {
                    bind_addr,
                    timeout: Some(ROUTER_TIMEOUT),
                    ..Default::default()
                })
                .await?;
                let IpAddr::V4(external_ip) = gateway.get_external_ip().await? else {
                    bail!("The UPnP gateway did not return an IPv4 address");
                };
                if !is_public_ipv4(external_ip) {
                    bail!("The UPnP gateway does not have a public IPv4 address");
                }
                let expires_at = Instant::now() + LEASE_DURATION;
                let external_port = gateway
                    .add_any_port(TCP, local_addr, MAPPING_LEASE, MAPPING_DESCRIPTION)
                    .await?;
                Ok(Self {
                    gateway,
                    listener,
                    local_addr,
                    external_port,
                    expires_at,
                    pending,
                })
            })
            .await?
        }

        pub(crate) fn port(&self) -> u16 {
            self.external_port
        }

        pub(crate) async fn close(&self) {
            close_mapping(&self.gateway, self.external_port, self.expires_at).await;
        }

        async fn accept(&self, peer: SocketAddr, ticket: Uuid) -> ResultType<(Stream, SocketAddr)> {
            timeout(ACCEPT_TIMEOUT, async {
                loop {
                    let (mut stream, addr) = self.listener.accept().await?;
                    if addr.ip() != try_into_v4(peer).ip() || !enabled() {
                        continue;
                    }
                    let mut received_ticket = [0; 16];
                    if matches!(
                        timeout(
                            Duration::from_millis(250),
                            stream.read_exact(&mut received_ticket)
                        )
                        .await,
                        Ok(Ok(_))
                    ) && received_ticket == *ticket.as_bytes()
                    {
                        stream.set_nodelay(true)?;
                        return Ok((Stream::from(stream, self.local_addr), addr));
                    }
                }
            })
            .await?
        }

        pub(crate) async fn serve<Fut>(
            self,
            peer: SocketAddr,
            ticket: Uuid,
            handle_connection: impl FnOnce(Stream, SocketAddr) -> Fut,
        ) where
            Fut: Future<Output = ResultType<()>>,
        {
            match self.accept(peer, ticket).await {
                Ok((stream, addr)) => {
                    let Self {
                        gateway,
                        listener,
                        local_addr,
                        external_port,
                        mut expires_at,
                        pending,
                    } = self;
                    drop(listener);
                    drop(pending);
                    let renew = async {
                        let mut timer =
                            interval_at(Instant::now() + RENEW_INTERVAL, RENEW_INTERVAL);
                        loop {
                            timer.tick().await;
                            let now = Instant::now();
                            if now >= expires_at {
                                continue;
                            }
                            let renewal = gateway.add_port(
                                TCP,
                                external_port,
                                local_addr,
                                MAPPING_LEASE,
                                MAPPING_DESCRIPTION,
                            );
                            match timeout(ROUTER_TIMEOUT, renewal).await {
                                Ok(Ok(())) => expires_at = now + LEASE_DURATION,
                                Ok(Err(err)) => log::debug!("Could not renew UPnP mapping: {err}"),
                                Err(err) => log::debug!("Timed out renewing UPnP mapping: {err}"),
                            }
                        }
                    };
                    tokio::select! {
                        result = handle_connection(stream, addr) => {
                            if let Err(err) = result {
                                log::debug!("UPnP connection ended: {err}");
                            }
                        }
                        _ = renew => {}
                    }
                    close_mapping(&gateway, external_port, expires_at).await;
                }
                Err(err) => {
                    log::debug!("No connection to UPnP mapping: {err}");
                    self.close().await;
                }
            }
        }
    }

    async fn close_mapping(gateway: &Gateway<Tokio>, port: u16, expires_at: Instant) {
        if Instant::now() >= expires_at {
            return;
        }
        match timeout(ROUTER_TIMEOUT, gateway.remove_port(TCP, port)).await {
            Ok(Ok(())) => {}
            Ok(Err(err)) => log::debug!("Could not remove UPnP mapping: {err}"),
            Err(err) => log::debug!("Timed out removing UPnP mapping: {err}"),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mapped_endpoint_must_have_a_public_ipv4_address() {
        for ip in [
            [0, 0, 0, 0],
            [10, 0, 0, 1],
            [100, 64, 0, 1],
            [127, 0, 0, 1],
            [169, 254, 0, 1],
            [172, 16, 0, 1],
            [192, 168, 0, 1],
            [224, 0, 0, 1],
        ] {
            assert!(!is_public_ipv4(ip.into()), "{ip:?}");
        }
        assert!(is_public_ipv4([1, 1, 1, 1].into()));
    }
}
