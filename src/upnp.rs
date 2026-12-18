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
#[cfg(windows)]
const DEFAULT_MAPPING_PORT: u16 = 48000;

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
        bail!("Invalid mapped TCP address");
    };
    if port <= 0 || i32::from(addr.port()) != port || !is_public_ipv4(*addr.ip()) {
        bail!("Invalid mapped TCP address");
    }
    let ticket = Uuid::parse_str(ticket)?;
    let mut stream = TcpStream::connect(addr).await?;
    stream.set_nodelay(true)?;
    stream.write_all(ticket.as_bytes()).await?;
    let local_addr = stream.local_addr()?;
    Ok(Stream::from(stream, local_addr))
}

#[cfg(windows)]
pub(crate) use mapping::{apply_default_options, enabled, Mapping};

#[cfg(windows)]
mod gateway;

#[cfg(windows)]
mod pcp;

#[cfg(windows)]
mod mapping {
    use super::*;
    use hbb_common::{
        config::{self, Config},
        futures::future::select_ok,
        log, try_into_v4,
    };
    use igd_next::{
        aio::{
            tokio::{search_gateway, Tokio},
            Gateway,
        },
        AddPortError,
        PortMappingProtocol::TCP,
        SearchOptions,
    };
    use std::{
        future::Future,
        io,
        net::{IpAddr, SocketAddrV4},
    };
    use tokio::{
        io::AsyncReadExt,
        net::TcpListener,
        sync::{Semaphore, SemaphorePermit},
        time::{sleep_until, timeout, timeout_at, Instant},
    };

    const MAPPING_LEASE: u32 = 120;
    const LEASE_DURATION: Duration = Duration::from_secs(MAPPING_LEASE as u64);
    const MAPPING_DESCRIPTION: &str = "TnursRemoteDesk";
    const ROUTER_TIMEOUT: Duration = Duration::from_millis(1100);
    const ACCEPT_TIMEOUT: Duration = Duration::from_secs(4);
    const RENEW_RETRY: Duration = Duration::from_secs(5);
    const ALLOW_UPNP: &str = "allow-upnp-p2p";
    const ALLOW_PCP: &str = "allow-pcp-p2p";
    static PENDING_MAPPINGS: Semaphore = Semaphore::const_new(2);

    pub(crate) fn apply_default_options() {
        let mut settings = config::DEFAULT_SETTINGS.write().unwrap();
        for key in [ALLOW_UPNP, ALLOW_PCP] {
            settings
                .entry(key.to_owned())
                .or_insert_with(|| "Y".to_owned());
        }
    }

    pub(crate) fn enabled() -> bool {
        tcp_allowed()
            && (Config::get_option(ALLOW_UPNP) == "Y" || Config::get_option(ALLOW_PCP) == "Y")
    }

    fn tcp_allowed() -> bool {
        Config::get_option("stop-service") != "Y" && !config::is_disable_tcp_listen()
    }

    enum Router {
        Upnp(Gateway<Tokio>),
        Pcp(pcp::Client),
    }

    impl Router {
        fn method(&self) -> &'static str {
            match self {
                Self::Upnp(_) => "UPnP",
                Self::Pcp(_) => "PCP",
            }
        }

        fn option(&self) -> &'static str {
            match self {
                Self::Upnp(_) => ALLOW_UPNP,
                Self::Pcp(_) => ALLOW_PCP,
            }
        }
    }

    struct Lease {
        router: Router,
        external_addr: SocketAddrV4,
        expires_at: Instant,
        renew_at: Instant,
    }

    impl Lease {
        async fn open(local_addr: SocketAddrV4) -> ResultType<Self> {
            let deadline = Instant::now() + ROUTER_TIMEOUT;
            let gateway = match gateway::resolve(*local_addr.ip(), deadline).await {
                Ok(ip) => Some(ip),
                Err(err) => {
                    log::debug!("Could not resolve IPv4 gateway for port mapping: {err}");
                    None
                }
            };
            if Config::get_option(ALLOW_PCP) == "Y" {
                let result = match gateway {
                    Some(ip) => Self::open_pcp(local_addr, ip, deadline).await,
                    None => Err(hbb_common::anyhow::anyhow!(
                        "No PCP gateway on the IPv4 interface"
                    )),
                };
                match result {
                    Ok(lease) => return Ok(lease),
                    Err(err) if Config::get_option(ALLOW_UPNP) == "Y" => {
                        log::debug!("Could not open PCP MAP: {err}");
                    }
                    Err(err) => return Err(err),
                }
            }
            if Config::get_option(ALLOW_UPNP) == "Y" {
                Self::open_upnp(local_addr, gateway).await
            } else {
                bail!("Automatic port mapping is disabled")
            }
        }

        fn new(
            router: Router,
            external_addr: SocketAddrV4,
            requested_at: Instant,
            duration: Duration,
        ) -> Self {
            Self {
                router,
                external_addr,
                expires_at: requested_at + duration,
                renew_at: requested_at + duration / 2,
            }
        }

        async fn open_pcp(
            local_addr: SocketAddrV4,
            gateway: Ipv4Addr,
            deadline: Instant,
        ) -> ResultType<Self> {
            let lease = timeout_at(deadline, async {
                let client = pcp::Client::connect(local_addr, gateway).await?;
                let requested_at = Instant::now();
                let requested_port = if local_addr.port() == DEFAULT_MAPPING_PORT {
                    DEFAULT_MAPPING_PORT
                } else {
                    0
                };
                let requested = SocketAddrV4::new(Ipv4Addr::UNSPECIFIED, requested_port);
                let Some((external_addr, duration)) = client.map(requested, MAPPING_LEASE).await?
                else {
                    bail!("PCP MAP did not grant a lease");
                };
                Ok(Self::new(
                    Router::Pcp(client),
                    external_addr,
                    requested_at,
                    duration,
                ))
            })
            .await??;
            if lease.port() == 0 || !is_public_ipv4(*lease.external_addr.ip()) {
                lease.close().await;
                bail!("PCP MAP did not grant a public IPv4 endpoint");
            }
            Ok(lease)
        }

        async fn open_upnp(
            local_addr: SocketAddrV4,
            router_ip: Option<Ipv4Addr>,
        ) -> ResultType<Self> {
            timeout(ROUTER_TIMEOUT, async {
                let options = || SearchOptions {
                    bind_addr: SocketAddrV4::new(*local_addr.ip(), 0).into(),
                    timeout: Some(ROUTER_TIMEOUT),
                    ..Default::default()
                };
                // Send both discovery requests within the same deadline. A router may
                // accept unicast SSDP while multicast is filtered or routed elsewhere.
                let mut searches = vec![Box::pin(search_gateway(options()))];
                if let Some(ip) = router_ip {
                    searches.push(Box::pin(search_gateway(SearchOptions {
                        broadcast_address: SocketAddrV4::new(ip, 1900).into(),
                        ..options()
                    })));
                }
                let (gateway, _) = select_ok(searches).await?;
                let IpAddr::V4(external_ip) = gateway.get_external_ip().await? else {
                    bail!("The UPnP gateway did not return an IPv4 address");
                };
                if !is_public_ipv4(external_ip) {
                    bail!("The UPnP gateway does not have a public IPv4 address");
                }
                let requested_at = Instant::now();
                let external_port = Self::map_upnp_port(&gateway, local_addr).await?;
                Ok(Self::new(
                    Router::Upnp(gateway),
                    SocketAddrV4::new(external_ip, external_port),
                    requested_at,
                    LEASE_DURATION,
                ))
            })
            .await?
        }

        async fn map_upnp_port(
            gateway: &Gateway<Tokio>,
            local_addr: SocketAddrV4,
        ) -> ResultType<u16> {
            if local_addr.port() == DEFAULT_MAPPING_PORT {
                match gateway
                    .add_port(
                        TCP,
                        DEFAULT_MAPPING_PORT,
                        local_addr.into(),
                        MAPPING_LEASE,
                        MAPPING_DESCRIPTION,
                    )
                    .await
                {
                    Ok(()) => return Ok(DEFAULT_MAPPING_PORT),
                    Err(AddPortError::PortInUse) => {}
                    Err(err) => return Err(err.into()),
                }
            }
            Ok(gateway
                .add_any_port(TCP, local_addr.into(), MAPPING_LEASE, MAPPING_DESCRIPTION)
                .await?)
        }

        fn method(&self) -> &'static str {
            self.router.method()
        }

        fn port(&self) -> u16 {
            self.external_addr.port()
        }

        fn accepts_connections(&self) -> bool {
            tcp_allowed() && Config::get_option(self.router.option()) == "Y"
        }

        async fn refresh(&self, local_addr: SocketAddrV4) -> ResultType<(SocketAddrV4, Duration)> {
            match &self.router {
                Router::Upnp(gateway) => {
                    gateway
                        .add_port(
                            TCP,
                            self.external_addr.port(),
                            local_addr.into(),
                            MAPPING_LEASE,
                            MAPPING_DESCRIPTION,
                        )
                        .await?;
                    Ok((self.external_addr, LEASE_DURATION))
                }
                Router::Pcp(client) => client
                    .map(self.external_addr, MAPPING_LEASE)
                    .await?
                    .ok_or_else(|| hbb_common::anyhow::anyhow!("PCP MAP did not renew the lease")),
            }
        }

        async fn keep_alive(&mut self, local_addr: SocketAddrV4) {
            while self.renew_at < self.expires_at {
                sleep_until(self.renew_at).await;
                let requested_at = Instant::now();
                if requested_at >= self.expires_at {
                    break;
                }
                let result = timeout(ROUTER_TIMEOUT, self.refresh(local_addr)).await;
                match result {
                    Ok(Ok((external_addr, duration))) => {
                        let previous_addr = self.external_addr;
                        self.external_addr = external_addr;
                        self.expires_at = requested_at + duration;
                        if previous_addr != external_addr {
                            log::debug!("{} changed the mapped endpoint", self.router.method());
                            self.close().await;
                            break;
                        }
                        self.renew_at = requested_at + duration / 2;
                        continue;
                    }
                    Ok(Err(err)) => {
                        log::debug!("Could not renew {} mapping: {err}", self.router.method())
                    }
                    Err(err) => {
                        log::debug!("Timed out renewing {} mapping: {err}", self.router.method())
                    }
                }
                self.renew_at = Instant::now() + RENEW_RETRY;
            }
            // Let the established TCP session finish even if the router lease expires.
            std::future::pending::<()>().await;
        }

        async fn close(&self) {
            if Instant::now() >= self.expires_at {
                return;
            }
            let result = timeout(ROUTER_TIMEOUT, async {
                match &self.router {
                    Router::Upnp(gateway) => {
                        gateway.remove_port(TCP, self.external_addr.port()).await?
                    }
                    Router::Pcp(client) => {
                        client.map(self.external_addr, 0).await?;
                    }
                }
                Ok::<_, hbb_common::anyhow::Error>(())
            })
            .await;
            match result {
                Ok(Ok(())) => {}
                Ok(Err(err)) => {
                    log::debug!("Could not remove {} mapping: {err}", self.router.method())
                }
                Err(err) => {
                    log::debug!("Timed out removing {} mapping: {err}", self.router.method())
                }
            }
        }
    }

    pub(crate) struct Mapping {
        listener: TcpListener,
        local_addr: SocketAddrV4,
        lease: Lease,
        pending: SemaphorePermit<'static>,
    }

    impl Mapping {
        pub(crate) async fn open(local_addr: SocketAddr) -> ResultType<Self> {
            let pending = PENDING_MAPPINGS.try_acquire()?;
            let SocketAddr::V4(local_addr) = try_into_v4(local_addr) else {
                bail!("Port mapping requires an IPv4 route to the ID server");
            };
            let listener =
                bind_mapping_listener(SocketAddrV4::new(*local_addr.ip(), DEFAULT_MAPPING_PORT))
                    .await?;
            let SocketAddr::V4(local_addr) = listener.local_addr()? else {
                bail!("Port mapping requires an IPv4 listener");
            };
            let lease = Lease::open(local_addr).await?;
            log::info!(
                "{} opened TCP mapping from local port {} to external port {}",
                lease.method(),
                local_addr.port(),
                lease.port()
            );
            Ok(Self {
                listener,
                local_addr,
                lease,
                pending,
            })
        }

        pub(crate) fn port(&self) -> u16 {
            self.lease.port()
        }

        pub(crate) async fn close(&self) {
            self.lease.close().await;
        }

        async fn accept(&self, peer: SocketAddr, ticket: Uuid) -> ResultType<(Stream, SocketAddr)> {
            timeout(ACCEPT_TIMEOUT, async {
                loop {
                    let (mut stream, addr) = self.listener.accept().await?;
                    if addr.ip() != try_into_v4(peer).ip() || !self.lease.accepts_connections() {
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
                        return Ok((Stream::from(stream, self.local_addr.into()), addr));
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
                        listener,
                        local_addr,
                        mut lease,
                        pending,
                    } = self;
                    drop(pending);
                    log::info!("Accepted mapped TCP connection via {}", lease.method());
                    tokio::select! {
                        result = handle_connection(stream, addr) => {
                            if let Err(err) = result {
                                log::debug!("Mapped TCP connection ended: {err}");
                            }
                        }
                        _ = lease.keep_alive(local_addr) => {}
                    }
                    lease.close().await;
                    // Reserve the local port until its lease is removed.
                    drop(listener);
                }
                Err(err) => {
                    log::debug!("No connection to {} mapping: {err}", self.lease.method());
                    self.close().await;
                }
            }
        }
    }

    async fn bind_mapping_listener(preferred: SocketAddrV4) -> io::Result<TcpListener> {
        match TcpListener::bind(preferred).await {
            Err(err)
                if matches!(
                    err.kind(),
                    io::ErrorKind::AddrInUse | io::ErrorKind::PermissionDenied
                ) =>
            {
                TcpListener::bind(SocketAddrV4::new(*preferred.ip(), 0)).await
            }
            result => result,
        }
    }

    #[cfg(test)]
    #[tokio::test]
    async fn mapping_listener_falls_back_when_preferred_port_is_occupied() {
        let occupied = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await.unwrap();
        let SocketAddr::V4(preferred) = occupied.local_addr().unwrap() else {
            panic!("Expected an IPv4 listener");
        };
        let fallback = bind_mapping_listener(preferred).await.unwrap();
        assert_ne!(fallback.local_addr().unwrap().port(), preferred.port());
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
