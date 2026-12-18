use hbb_common::{
    tokio::{
        task::spawn_blocking,
        time::{timeout_at, Instant},
    },
    ResultType,
};
use std::{io, mem, net::Ipv4Addr, ptr};
use winapi::{
    shared::{
        ifdef::IfOperStatusUp,
        winerror::{ERROR_BUFFER_OVERFLOW, NO_ERROR},
        ws2def::{AF_INET, SOCKADDR_IN, SOCKET_ADDRESS},
    },
    um::{
        iphlpapi::GetAdaptersAddresses,
        iptypes::{
            GAA_FLAG_INCLUDE_GATEWAYS, GAA_FLAG_SKIP_ANYCAST, GAA_FLAG_SKIP_DNS_SERVER,
            GAA_FLAG_SKIP_MULTICAST, IP_ADAPTER_ADDRESSES_LH,
        },
    },
};

pub(super) async fn resolve(local_ip: Ipv4Addr, deadline: Instant) -> ResultType<Ipv4Addr> {
    let lookup = spawn_blocking(move || ipv4_gateway(local_ip));
    let result = timeout_at(deadline, lookup).await??;
    Ok(result?)
}

fn ipv4_gateway(local_ip: Ipv4Addr) -> io::Result<Ipv4Addr> {
    // Let Windows report configured gateways without probing unrelated adapters over ARP.
    // Start with the buffer size recommended by GetAdaptersAddresses.
    let mut bytes = 15 * 1024u32;
    for _ in 0..3 {
        let count = bytes as usize / mem::size_of::<IP_ADAPTER_ADDRESSES_LH>() + 1;
        let mut buffer = Vec::<mem::MaybeUninit<IP_ADAPTER_ADDRESSES_LH>>::with_capacity(count);
        buffer.resize_with(count, mem::MaybeUninit::uninit);
        let first = buffer.as_mut_ptr().cast::<IP_ADAPTER_ADDRESSES_LH>();
        let flags = GAA_FLAG_INCLUDE_GATEWAYS
            | GAA_FLAG_SKIP_ANYCAST
            | GAA_FLAG_SKIP_MULTICAST
            | GAA_FLAG_SKIP_DNS_SERVER;
        let status = unsafe {
            GetAdaptersAddresses(AF_INET as u32, flags, ptr::null_mut(), first, &mut bytes)
        };
        match status {
            NO_ERROR => {
                // All linked addresses belong to the initialized Windows buffer.
                return unsafe { find_gateway(first, local_ip) }.ok_or_else(|| {
                    io::Error::new(
                        io::ErrorKind::NotFound,
                        "No gateway on the active IPv4 interface",
                    )
                });
            }
            ERROR_BUFFER_OVERFLOW => continue,
            error => return Err(io::Error::from_raw_os_error(error as i32)),
        }
    }
    Err(io::Error::from_raw_os_error(ERROR_BUFFER_OVERFLOW as i32))
}

// The caller keeps the GetAdaptersAddresses buffer alive throughout this traversal.
unsafe fn find_gateway(
    mut adapter: *const IP_ADAPTER_ADDRESSES_LH,
    local_ip: Ipv4Addr,
) -> Option<Ipv4Addr> {
    while let Some(row) = adapter.as_ref() {
        adapter = row.Next;
        if row.OperStatus != IfOperStatusUp {
            continue;
        }
        let mut unicast = row.FirstUnicastAddress;
        while let Some(address) = unicast.as_ref() {
            if socket_ipv4(&address.Address) == Some(local_ip) {
                let mut gateway = row.FirstGatewayAddress;
                while let Some(address) = gateway.as_ref() {
                    if let Some(ip) = socket_ipv4(&address.Address) {
                        if !ip.is_unspecified() && !ip.is_multicast() && !ip.is_loopback() {
                            return Some(ip);
                        }
                    }
                    gateway = address.Next;
                }
                break;
            }
            unicast = address.Next;
        }
    }
    None
}

unsafe fn socket_ipv4(address: &SOCKET_ADDRESS) -> Option<Ipv4Addr> {
    if address.lpSockaddr.is_null()
        || address.iSockaddrLength < mem::size_of::<SOCKADDR_IN>() as i32
    {
        return None;
    }
    let sockaddr = &*address.lpSockaddr.cast::<SOCKADDR_IN>();
    if sockaddr.sin_family != AF_INET as u16 {
        return None;
    }
    Some(Ipv4Addr::from(
        (*sockaddr.sin_addr.S_un.S_addr()).to_ne_bytes(),
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    use winapi::{
        shared::ifdef::IfOperStatusDown,
        um::iptypes::{IP_ADAPTER_GATEWAY_ADDRESS_LH, IP_ADAPTER_UNICAST_ADDRESS_LH},
    };

    fn sockaddr(ip: Ipv4Addr) -> SOCKADDR_IN {
        let mut address: SOCKADDR_IN = unsafe { mem::zeroed() };
        address.sin_family = AF_INET as u16;
        unsafe { *address.sin_addr.S_un.S_addr_mut() = u32::from_ne_bytes(ip.octets()) };
        address
    }

    fn socket_address(address: &mut SOCKADDR_IN) -> SOCKET_ADDRESS {
        SOCKET_ADDRESS {
            lpSockaddr: (address as *mut SOCKADDR_IN).cast(),
            iSockaddrLength: mem::size_of::<SOCKADDR_IN>() as i32,
        }
    }

    #[test]
    fn selects_gateway_only_from_active_interface_with_local_address() {
        let local = Ipv4Addr::new(192, 168, 0, 156);
        let expected = Ipv4Addr::new(192, 168, 0, 10);
        let mut local_socket = sockaddr(local);
        let mut unrelated_socket = sockaddr(Ipv4Addr::new(192, 168, 1, 100));
        let mut expected_socket = sockaddr(expected);
        let mut wrong_socket = sockaddr(Ipv4Addr::new(192, 168, 1, 1));

        let mut local_node: IP_ADAPTER_UNICAST_ADDRESS_LH = unsafe { mem::zeroed() };
        local_node.Address = socket_address(&mut local_socket);
        let mut unrelated_node: IP_ADAPTER_UNICAST_ADDRESS_LH = unsafe { mem::zeroed() };
        unrelated_node.Address = socket_address(&mut unrelated_socket);
        let mut expected_gateway: IP_ADAPTER_GATEWAY_ADDRESS_LH = unsafe { mem::zeroed() };
        expected_gateway.Address = socket_address(&mut expected_socket);
        let mut wrong_gateway: IP_ADAPTER_GATEWAY_ADDRESS_LH = unsafe { mem::zeroed() };
        wrong_gateway.Address = socket_address(&mut wrong_socket);

        let mut matching: IP_ADAPTER_ADDRESSES_LH = unsafe { mem::zeroed() };
        matching.OperStatus = IfOperStatusUp;
        matching.FirstUnicastAddress = &mut local_node;
        matching.FirstGatewayAddress = &mut expected_gateway;

        let mut unrelated: IP_ADAPTER_ADDRESSES_LH = unsafe { mem::zeroed() };
        unrelated.OperStatus = IfOperStatusUp;
        unrelated.FirstUnicastAddress = &mut unrelated_node;
        unrelated.FirstGatewayAddress = &mut wrong_gateway;
        unrelated.Next = &mut matching;

        let mut disconnected: IP_ADAPTER_ADDRESSES_LH = unsafe { mem::zeroed() };
        disconnected.OperStatus = IfOperStatusDown;
        disconnected.FirstUnicastAddress = &mut local_node;
        disconnected.FirstGatewayAddress = &mut wrong_gateway;
        disconnected.Next = &mut unrelated;

        assert_eq!(
            unsafe { find_gateway(&disconnected, local) },
            Some(expected)
        );
        matching.OperStatus = IfOperStatusDown;
        assert_eq!(unsafe { find_gateway(&disconnected, local) }, None);
    }
}
