use hbb_common::tokio::net::TcpSocket;
use std::{
    cmp::Reverse, io, mem, net::Ipv4Addr, os::windows::io::AsRawSocket, ptr, ptr::NonNull, slice,
};
use winapi::{
    shared::{
        ifdef::IfOperStatusUp,
        netioapi::{
            FreeMibTable, GetBestRoute2, GetIfEntry2, GetIpInterfaceEntry,
            GetUnicastIpAddressTable, MIB_IF_ROW2, MIB_IPFORWARD_ROW2, MIB_IPINTERFACE_ROW,
            MIB_UNICASTIPADDRESS_ROW, MIB_UNICASTIPADDRESS_TABLE,
        },
        ws2def::{AF_INET, IPPROTO_IP},
        ws2ipdef::SOCKADDR_INET,
    },
    um::winsock2::{setsockopt, WSAGetLastError, SOCKET_ERROR},
};

struct AddressTable(NonNull<MIB_UNICASTIPADDRESS_TABLE>);

impl AddressTable {
    fn ipv4() -> Option<Self> {
        let mut table = ptr::null_mut();
        // Windows allocates and owns the row layout, including its alignment.
        if unsafe { GetUnicastIpAddressTable(AF_INET as u16, &mut table) } != 0 {
            return None;
        }
        NonNull::new(table).map(Self)
    }

    fn rows(&self) -> &[MIB_UNICASTIPADDRESS_ROW] {
        let table = self.0.as_ptr();
        // The SDK declares a one-element array for a variable-length table.
        unsafe {
            let first = ptr::addr_of!((*table).Table).cast::<MIB_UNICASTIPADDRESS_ROW>();
            slice::from_raw_parts(first, (*table).NumEntries as usize)
        }
    }
}

impl Drop for AddressTable {
    fn drop(&mut self) {
        unsafe { FreeMibTable(self.0.as_ptr().cast()) };
    }
}

pub(super) fn find_ipv4(in_subnet: impl Fn(Ipv4Addr) -> bool) -> Option<Ipv4Addr> {
    let table = AddressTable::ipv4()?;
    table.rows().iter().find_map(|row| {
        let ip = row_ipv4(row);
        (in_subnet(ip) && is_netbird_interface(row.InterfaceIndex) == Some(true)).then_some(ip)
    })
}

pub(super) fn gateway_interface(peer: Ipv4Addr) -> Option<u32> {
    let table = AddressTable::ipv4()?;
    let mut destination: SOCKADDR_INET = unsafe { mem::zeroed() };
    unsafe {
        let ipv4 = destination.Ipv4_mut();
        ipv4.sin_family = AF_INET as u16;
        *ipv4.sin_addr.S_un.S_addr_mut() = u32::from_ne_bytes(peer.octets());
    }

    table
        .rows()
        .iter()
        .filter(|row| !row_ipv4(row).is_loopback())
        .map(|row| row.InterfaceIndex)
        .filter(|&index| is_netbird_interface(index) == Some(false))
        .filter_map(|index| {
            let rank = route_rank(index, &destination)?;
            Some((rank, index))
        })
        .min()
        .map(|(_, index)| index)
}

fn route_rank(index: u32, destination: &SOCKADDR_INET) -> Option<(Reverse<u8>, u64)> {
    let mut route: MIB_IPFORWARD_ROW2 = unsafe { mem::zeroed() };
    let mut source: SOCKADDR_INET = unsafe { mem::zeroed() };
    if unsafe {
        GetBestRoute2(
            ptr::null_mut(),
            index,
            ptr::null(),
            destination,
            0,
            &mut route,
            &mut source,
        )
    } != 0
    {
        return None;
    }

    let mut interface: MIB_IPINTERFACE_ROW = unsafe { mem::zeroed() };
    interface.Family = AF_INET as u16;
    interface.InterfaceIndex = index;
    if unsafe { GetIpInterfaceEntry(&mut interface) } != 0 {
        return None;
    }
    // Windows prefers the most specific prefix, then the combined route and interface metric.
    let metric = u64::from(route.Metric) + u64::from(interface.Metric);
    Some((Reverse(route.DestinationPrefix.PrefixLength), metric))
}

pub(super) fn set_outgoing_interface(socket: &TcpSocket, index: u32) -> io::Result<()> {
    // The Windows SDK defines IP_UNICAST_IF as 31 and expects an index in network byte order.
    const IP_UNICAST_IF: i32 = 31;
    let index = index.to_be();
    let result = unsafe {
        setsockopt(
            socket.as_raw_socket() as _,
            IPPROTO_IP,
            IP_UNICAST_IF,
            ptr::addr_of!(index).cast(),
            mem::size_of_val(&index) as i32,
        )
    };
    if result == SOCKET_ERROR {
        return Err(io::Error::from_raw_os_error(unsafe { WSAGetLastError() }));
    }
    Ok(())
}

fn row_ipv4(row: &MIB_UNICASTIPADDRESS_ROW) -> Ipv4Addr {
    // The table was requested with AF_INET, so its address union contains IPv4.
    let address = unsafe { *row.Address.Ipv4().sin_addr.S_un.S_addr() };
    Ipv4Addr::from(address.to_ne_bytes())
}

fn is_netbird_interface(index: u32) -> Option<bool> {
    // GetIfEntry2 takes a zeroed row with the interface index filled in.
    let mut interface: MIB_IF_ROW2 = unsafe { mem::zeroed() };
    interface.InterfaceIndex = index;
    if unsafe { GetIfEntry2(&mut interface) } != 0 || interface.OperStatus != IfOperStatusUp {
        return None;
    }
    Some(
        windows_string(&interface.Alias).eq_ignore_ascii_case("wt0")
            || windows_string(&interface.Description)
                .to_ascii_lowercase()
                .contains("netbird"),
    )
}

fn windows_string(value: &[u16]) -> String {
    let len = value
        .iter()
        .position(|unit| *unit == 0)
        .unwrap_or(value.len());
    String::from_utf16_lossy(&value[..len])
}
