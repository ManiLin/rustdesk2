use std::{mem, net::Ipv4Addr, ptr, ptr::NonNull, slice};
use winapi::shared::{
    ifdef::IfOperStatusUp,
    netioapi::{
        FreeMibTable, GetIfEntry2, GetUnicastIpAddressTable, MIB_IF_ROW2, MIB_UNICASTIPADDRESS_ROW,
        MIB_UNICASTIPADDRESS_TABLE,
    },
    ws2def::AF_INET,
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
        // The table was requested with AF_INET, so its address union contains IPv4.
        let address = unsafe { *row.Address.Ipv4().sin_addr.S_un.S_addr() };
        let ip = Ipv4Addr::from(address.to_ne_bytes());
        (in_subnet(ip) && is_netbird_interface(row.InterfaceIndex)).then_some(ip)
    })
}

fn is_netbird_interface(index: u32) -> bool {
    // GetIfEntry2 takes a zeroed row with the interface index filled in.
    let mut interface: MIB_IF_ROW2 = unsafe { mem::zeroed() };
    interface.InterfaceIndex = index;
    if unsafe { GetIfEntry2(&mut interface) } != 0 || interface.OperStatus != IfOperStatusUp {
        return false;
    }
    windows_string(&interface.Alias).eq_ignore_ascii_case("wt0")
        || windows_string(&interface.Description)
            .to_ascii_lowercase()
            .contains("netbird")
}

fn windows_string(value: &[u16]) -> String {
    let len = value
        .iter()
        .position(|unit| *unit == 0)
        .unwrap_or(value.len());
    String::from_utf16_lossy(&value[..len])
}
