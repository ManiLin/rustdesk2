#[cfg(windows)]
use hbb_common::{
    anyhow::anyhow,
    config::{Config, LocalConfig},
};
use hbb_common::{
    bail,
    protobuf::{Message, UnknownValueRef},
    rendezvous_proto::RelayResponse,
    sodiumoxide::crypto::sign,
    tokio::{self, io::AsyncWriteExt, net::TcpSocket},
    ResultType, Stream,
};
use std::net::{Ipv4Addr, SocketAddrV4};
use uuid::Uuid;

#[cfg(windows)]
mod adapter;

pub(crate) const PORT: u16 = 49000;
// Fork-specific fixed32 field in PunchHoleRequest, PunchHole, FetchLocalAddr and
// RelayResponse. Keep the field number and IPv4 representation in sync with hbbs.
const ADDRESS_FIELD: u32 = 50126;
const SIGNED_OFFER_FIELD: u32 = 50127;
#[cfg(windows)]
const GATEWAY_OPTION: &str = "netbird-gateway-ip";

fn in_netbird_subnet(ip: Ipv4Addr) -> bool {
    ip.octets().starts_with(&[100, 126])
}

pub(crate) fn address(message: &impl Message) -> Option<Ipv4Addr> {
    let UnknownValueRef::Fixed32(value) = message
        .special_fields()
        .unknown_fields()
        .get(ADDRESS_FIELD)?
    else {
        return None;
    };
    let ip = Ipv4Addr::from(value);
    in_netbird_subnet(ip).then_some(ip)
}

pub(crate) fn advertise(message: &mut impl Message, ip: Ipv4Addr) {
    message
        .mut_special_fields()
        .mut_unknown_fields()
        .add_fixed32(ADDRESS_FIELD, ip.into());
}

fn offer_data(source: Ipv4Addr, target: Ipv4Addr, ticket: Uuid) -> [u8; 32] {
    let mut data = [0; 32];
    data[..8].copy_from_slice(b"NetBird\0");
    data[8..12].copy_from_slice(&source.octets());
    data[12..16].copy_from_slice(&target.octets());
    data[16..].copy_from_slice(ticket.as_bytes());
    data
}

#[cfg(windows)]
pub(crate) fn sign_offer(
    response: &mut RelayResponse,
    source: Ipv4Addr,
    target: Ipv4Addr,
    ticket: Uuid,
) -> ResultType<()> {
    let (secret_key, _) = Config::get_key_pair();
    let key = sign::SecretKey::from_slice(&secret_key)
        .ok_or_else(|| anyhow!("Missing device signing key"))?;
    let proof = sign::sign(&offer_data(source, target, ticket), &key);
    response
        .mut_special_fields()
        .mut_unknown_fields()
        .add_length_delimited(SIGNED_OFFER_FIELD, proof);
    Ok(())
}

pub(crate) fn verify_offer(
    response: &RelayResponse,
    source: Ipv4Addr,
    target: Ipv4Addr,
    device_key: [u8; 32],
) -> ResultType<()> {
    let ticket = Uuid::parse_str(&response.uuid)?;
    let Some(UnknownValueRef::LengthDelimited(proof)) = response
        .special_fields()
        .unknown_fields()
        .get(SIGNED_OFFER_FIELD)
    else {
        bail!("Missing NetBird offer signature");
    };
    let expected = offer_data(source, target, ticket);
    if proof.len() != expected.len() + sign::SIGNATUREBYTES
        || sign::verify(proof, &sign::PublicKey(device_key)).as_deref() != Ok(expected.as_slice())
    {
        bail!("Invalid NetBird offer signature");
    }
    Ok(())
}

pub(crate) async fn local_ip() -> Option<Ipv4Addr> {
    #[cfg(windows)]
    {
        tokio::task::spawn_blocking(|| adapter::find_ipv4(in_netbird_subnet))
            .await
            .ok()
            .flatten()
    }
    #[cfg(not(windows))]
    None
}

#[derive(Clone, Copy)]
pub(crate) enum Route {
    Adapter(Ipv4Addr),
    Gateway(Ipv4Addr),
}

impl Route {
    #[cfg(windows)]
    pub(crate) async fn candidates() -> [Option<Self>; 2] {
        let manual = LocalConfig::get_option_from_file(GATEWAY_OPTION);
        let detect_local = tokio::time::timeout(std::time::Duration::from_millis(300), local_ip());
        let (local, portal) = tokio::join!(
            detect_local,
            tokio::time::timeout(
                std::time::Duration::from_secs(2),
                crate::inventory_sync::lookup_netbird_gateway(),
            )
        );
        Self::ordered(local.ok().flatten(), portal.ok().flatten(), &manual)
    }

    #[cfg(not(windows))]
    pub(crate) async fn candidates() -> [Option<Self>; 2] {
        [None, None]
    }

    #[cfg(any(windows, test))]
    fn ordered(
        local: Option<Ipv4Addr>,
        portal: Option<Ipv4Addr>,
        manual: &str,
    ) -> [Option<Self>; 2] {
        let gateway = portal
            .filter(|&ip| in_netbird_subnet(ip))
            .or_else(|| manual.trim().parse::<Ipv4Addr>().ok())
            .filter(|&ip| in_netbird_subnet(ip) && Some(ip) != local)
            .map(Self::Gateway);
        match local {
            Some(ip) => [Some(Self::Adapter(ip)), gateway],
            None => [gateway, None],
        }
    }

    pub(crate) fn description(self) -> &'static str {
        match self {
            Self::Adapter(_) => "local NetBird adapter",
            Self::Gateway(_) => "NetBird gateway",
        }
    }

    fn bind_address(self) -> Option<SocketAddrV4> {
        match self {
            Self::Adapter(ip) => Some(SocketAddrV4::new(ip, 0)),
            // The gateway's overlay IP is the expected SNAT source, not a local address.
            Self::Gateway(_) => None,
        }
    }

    pub(crate) fn expected_source(self) -> Ipv4Addr {
        match self {
            Self::Adapter(ip) | Self::Gateway(ip) => ip,
        }
    }

    pub(crate) async fn connect(self, peer: Ipv4Addr, ticket: &str) -> ResultType<Stream> {
        let ticket = Uuid::parse_str(ticket)?;
        let source = self.expected_source();
        if source == peer || !in_netbird_subnet(source) || !in_netbird_subnet(peer) {
            bail!("Invalid NetBird endpoint");
        }
        let socket = TcpSocket::new_v4()?;
        if let Some(local) = self.bind_address() {
            socket.bind(local.into())?;
        }
        #[cfg(windows)]
        if matches!(self, Self::Gateway(_)) {
            let index = tokio::task::spawn_blocking(move || adapter::gateway_interface(peer))
                .await?
                .ok_or_else(|| anyhow!("No LAN route to NetBird peer {peer}"))?;
            adapter::set_outgoing_interface(&socket, index)?;
        }
        let mut stream = socket.connect(SocketAddrV4::new(peer, PORT).into()).await?;
        stream.set_nodelay(true)?;
        stream.write_all(ticket.as_bytes()).await?;
        let local_addr = stream.local_addr()?;
        Ok(Stream::from(stream, local_addr))
    }
}

#[cfg(windows)]
pub(crate) use listener::{offer, serve};

#[cfg(windows)]
mod listener {
    use super::*;
    use hbb_common::{
        config::{self, Config},
        log,
        tokio::{
            io::AsyncReadExt,
            net::{TcpListener, TcpStream},
            sync::{oneshot, Semaphore},
            time::{sleep, timeout, Instant},
        },
    };
    use std::{
        collections::HashMap,
        net::SocketAddr,
        sync::{Arc, Mutex},
        time::Duration,
    };

    const INTERFACE_CHECK_INTERVAL: Duration = Duration::from_secs(3);
    const TICKET_TIMEOUT: Duration = Duration::from_secs(5);
    const READ_TIMEOUT: Duration = Duration::from_millis(500);
    const MAX_PENDING: usize = 32;

    type Connection = (Stream, SocketAddr);

    struct Pending {
        source: Ipv4Addr,
        expires_at: Instant,
        socket: oneshot::Sender<Connection>,
    }

    #[derive(Default)]
    struct Offers {
        local_ip: Option<Ipv4Addr>,
        pending: HashMap<Uuid, Pending>,
    }

    lazy_static::lazy_static! {
        static ref OFFERS: Mutex<Offers> = Mutex::new(Offers::default());
    }

    pub(crate) struct Offer {
        ip: Ipv4Addr,
        ticket: Uuid,
        expires_at: Instant,
        socket: oneshot::Receiver<Connection>,
    }

    impl Offer {
        pub(crate) fn address(&self) -> Ipv4Addr {
            self.ip
        }

        pub(crate) fn ticket(&self) -> Uuid {
            self.ticket
        }

        pub(crate) async fn accept(mut self) -> ResultType<Connection> {
            Ok(tokio::time::timeout_at(self.expires_at, &mut self.socket).await??)
        }
    }

    impl Drop for Offer {
        fn drop(&mut self) {
            OFFERS.lock().unwrap().pending.remove(&self.ticket);
        }
    }

    fn enabled() -> bool {
        Config::get_option("stop-service") != "Y" && !config::is_disable_tcp_listen()
    }

    pub(crate) fn offer(source: Ipv4Addr) -> Option<Offer> {
        if !enabled() || !in_netbird_subnet(source) {
            return None;
        }
        let mut offers = OFFERS.lock().unwrap();
        let ip = offers.local_ip?;
        if ip == source || offers.pending.len() >= MAX_PENDING {
            return None;
        }
        let ticket = Uuid::new_v4();
        let expires_at = Instant::now() + TICKET_TIMEOUT;
        let (sender, socket) = oneshot::channel();
        offers.pending.insert(
            ticket,
            Pending {
                source,
                expires_at,
                socket: sender,
            },
        );
        Some(Offer {
            ip,
            ticket,
            expires_at,
            socket,
        })
    }

    pub(crate) async fn serve() {
        let limit = Arc::new(Semaphore::new(MAX_PENDING));
        loop {
            if enabled() {
                if let Some(ip) = local_ip().await {
                    if let Err(err) = listen(ip, &limit).await {
                        log::debug!("NetBird listener unavailable: {err}");
                    }
                }
            }
            sleep(INTERFACE_CHECK_INTERVAL).await;
        }
    }

    async fn listen(ip: Ipv4Addr, limit: &Arc<Semaphore>) -> ResultType<()> {
        let endpoint = SocketAddrV4::new(ip, PORT);
        let listener = TcpListener::bind(endpoint).await?;
        OFFERS.lock().unwrap().local_ip = Some(ip);
        log::info!("NetBird listening on {endpoint}");
        let mut check = tokio::time::interval_at(
            Instant::now() + INTERFACE_CHECK_INTERVAL,
            INTERFACE_CHECK_INTERVAL,
        );
        let result = loop {
            tokio::select! {
                _ = check.tick() => {
                    if !enabled() || local_ip().await != Some(ip) {
                        break Ok(());
                    }
                }
                accepted = listener.accept() => match accepted {
                    Ok((socket, SocketAddr::V4(peer))) if in_netbird_subnet(*peer.ip()) => {
                        if let Ok(permit) = limit.clone().try_acquire_owned() {
                            tokio::spawn(async move {
                                let _permit = permit;
                                if let Err(err) = accept(socket, peer).await {
                                    log::debug!("NetBird ticket rejected: {err}");
                                }
                            });
                        }
                    }
                    Ok(_) => {}
                    Err(err) => break Err(err.into()),
                }
            }
        };
        let mut offers = OFFERS.lock().unwrap();
        offers.local_ip = None;
        offers.pending.clear();
        result
    }

    async fn accept(mut socket: TcpStream, peer: SocketAddrV4) -> ResultType<()> {
        let mut ticket = [0; 16];
        timeout(READ_TIMEOUT, socket.read_exact(&mut ticket)).await??;
        let ticket = Uuid::from_bytes(ticket);
        let local = socket.local_addr()?;
        let sender = {
            let mut offers = OFFERS.lock().unwrap();
            let Some(pending) = offers.pending.get(&ticket) else {
                bail!("Unknown ticket");
            };
            if pending.source != *peer.ip() {
                bail!(
                    "Source {} does not match expected NetBird IP {}",
                    peer.ip(),
                    pending.source
                );
            }
            if Instant::now() >= pending.expires_at || !enabled() {
                bail!("Invalid ticket");
            }
            offers.pending.remove(&ticket).map(|pending| pending.socket)
        };
        if let Some(sender) = sender {
            socket.set_nodelay(true)?;
            if sender
                .send((Stream::from(socket, local), peer.into()))
                .is_err()
            {
                bail!("Connection request expired");
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prefers_local_adapter_and_retains_gateway_as_fallback() {
        let adapter = Ipv4Addr::new(100, 126, 20, 2);
        let gateway = Ipv4Addr::new(100, 126, 20, 1);
        assert!(matches!(
            Route::ordered(Some(adapter), Some(gateway), "100.126.20.4"),
            [Some(Route::Adapter(local)), Some(Route::Gateway(fallback))]
                if local == adapter && fallback == gateway
        ));
        assert!(matches!(
            Route::ordered(None, None, "100.126.20.1"),
            [Some(Route::Gateway(ip)), None] if ip == gateway
        ));
        for configured in ["", "192.168.0.10", "100.126.20.2"] {
            assert!(matches!(
                Route::ordered(Some(adapter), Some(Ipv4Addr::LOCALHOST), configured),
                [Some(Route::Adapter(ip)), None] if ip == adapter
            ));
        }
    }

    #[test]
    fn routed_connection_advertises_gateway_without_binding_to_it() {
        let ip = Ipv4Addr::new(100, 126, 20, 1);
        let gateway = Route::Gateway(ip);
        assert_eq!(gateway.expected_source(), ip);
        assert_eq!(gateway.bind_address(), None);

        let adapter = Route::Adapter(ip);
        assert_eq!(adapter.expected_source(), ip);
        assert_eq!(adapter.bind_address(), Some(SocketAddrV4::new(ip, 0)));
    }

    #[test]
    fn netbird_address_survives_rendezvous_serialization() {
        use hbb_common::rendezvous_proto::PunchHoleRequest;

        let ip = Ipv4Addr::new(100, 126, 20, 1);
        let mut request = PunchHoleRequest::new();
        advertise(&mut request, ip);
        let parsed =
            PunchHoleRequest::parse_from_bytes(&request.write_to_bytes().unwrap()).unwrap();
        assert_eq!(address(&parsed), Some(ip));

        let mut invalid = PunchHoleRequest::new();
        advertise(&mut invalid, Ipv4Addr::new(100, 127, 20, 1));
        assert_eq!(address(&invalid), None);
    }

    #[test]
    fn netbird_offer_signature_binds_both_endpoints_and_ticket() {
        hbb_common::sodiumoxide::init().unwrap();
        let (public, secret) = sign::gen_keypair();
        let ticket = Uuid::new_v4();
        let source = Ipv4Addr::new(100, 126, 20, 1);
        let target = Ipv4Addr::new(100, 126, 20, 2);
        let mut response = RelayResponse {
            uuid: ticket.to_string(),
            ..Default::default()
        };
        let proof = sign::sign(&offer_data(source, target, ticket), &secret);
        response
            .mut_special_fields()
            .mut_unknown_fields()
            .add_length_delimited(SIGNED_OFFER_FIELD, proof);
        assert!(verify_offer(&response, source, target, public.0).is_ok());
        assert!(verify_offer(&response, target, source, public.0).is_err());
        response.uuid = Uuid::new_v4().to_string();
        assert!(verify_offer(&response, source, target, public.0).is_err());
    }
}
