//! What the computer is doing. Nothing here runs unless Stats is on screen and asks.
use crate::apps;
use crate::sound::{ask, wmi};
use crate::util::{narrow, reg_text, wide, yes};
use serde_json::{json, Value};
use std::cell::RefCell;
use std::collections::HashMap;
use std::sync::mpsc::{channel, Sender};
use std::sync::Mutex;
use std::time::{Duration, Instant};
use windows::core::{w, HSTRING, PCWSTR};
use windows::Devices::Enumeration::*;
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Dxgi::*;
use windows::Win32::NetworkManagement::IpHelper::*;
use windows::Win32::NetworkManagement::Ndis::*;
use windows::Win32::NetworkManagement::WiFi::*;
use windows::Win32::Networking::WinSock::*;
use windows::Win32::Storage::FileSystem::*;
use windows::Win32::System::Ioctl::*;
use windows::Win32::System::Performance::*;
use windows::Win32::System::Power::*;
use windows::Win32::System::ProcessStatus::*;
use windows::Win32::System::Registry::HKEY_LOCAL_MACHINE;
use windows::Win32::System::SystemInformation::*;
use windows::Win32::System::Threading::*;
use windows::Win32::System::WinRT::*;
use windows::Win32::System::IO::*;

windows::core::link!("ntdll.dll" "system" fn NtQuerySystemInformation(class: u32, info: *mut std::ffi::c_void, len: u32, ret: *mut u32) -> i32);

#[derive(Default)]
struct Last {
    when: Option<Instant>,
    cores: Vec<(i64, i64, i64)>,
    net: (u64, u64),
    disk: (u64, u64),
    apps: HashMap<u32, (i64, u64, u64)>,
    loads: [f64; 3],
}
thread_local! { static LAST: RefCell<Last> = RefCell::new(Last::default()); }

pub fn call(what: &str, v: &Value) -> Option<Value> {
    if what == "about" {
        let e = small();
        let n = unsafe { GetActiveProcessorCount(0xFFFF) } as usize;
        let cpu = reg_text(HKEY_LOCAL_MACHINE, "HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0", "ProcessorNameString").unwrap_or_default();
        return Some(json!({"cpu": cpu.trim().replace("(R)", "").replace("(TM)", ""), "performance": n - e.len().min(n), "efficiency": e.len(), "efficiencyCores": e}));
    }
    LAST.with(|l| Some(unsafe { sample(&mut l.borrow_mut(), v) }))
}
/// The small cores, on processors that have two kinds.
fn small() -> Vec<usize> {
    unsafe {
        let mut n = 0;
        let _ = GetSystemCpuSetInformation(None, 0, &mut n, None, None);
        let mut b = vec![0u64; (n as usize).div_ceil(8)];
        if !GetSystemCpuSetInformation(Some(b.as_mut_ptr().cast()), n, &mut n, None, None).as_bool() {
            return vec![];
        }
        let (mut all, mut at) = (vec![], 0usize);
        while at < n as usize {
            let i = &*(b.as_ptr().cast::<u8>().add(at).cast::<SYSTEM_CPU_SET_INFORMATION>());
            let c = &i.Anonymous.CpuSet;
            all.push((c.LogicalProcessorIndex as usize, c.EfficiencyClass));
            if i.Size == 0 {
                break;
            }
            at += i.Size as usize;
        }
        let top = all.iter().map(|c| c.1).max().unwrap_or(0);
        all.into_iter().filter(|c| c.1 < top).map(|c| c.0).collect()
    }
}
unsafe fn sample(l: &mut Last, v: &Value) -> Value {
    let now = Instant::now();
    let secs = l.when.replace(now).map(|w| (now - w).as_secs_f64().max(0.05));
    let mut out = json!({});

    // The processor, a core at a time.
    let n = GetActiveProcessorCount(0xFFFF) as usize;
    let mut b = vec![[0i64; 6]; n];
    let mut got = 0;
    let _ = NtQuerySystemInformation(8, b.as_mut_ptr().cast(), (n * 48) as u32, &mut got);
    let cores: Vec<(i64, i64, i64)> = b.iter().map(|c| (c[0], c[1] - c[0], c[2])).collect();
    let e = small();
    if l.cores.len() == n {
        let d: Vec<[f64; 3]> = cores.iter().zip(&l.cores).map(|(a, b)| [(a.0 - b.0) as f64, (a.1 - b.1) as f64, (a.2 - b.2) as f64]).collect();
        let sum = |i: usize| d.iter().map(|c| c[i]).sum::<f64>();
        let all = d.iter().flatten().sum::<f64>().max(1.);
        let busy: Vec<f64> = d.iter().map(|c| ((c[1] + c[2]) / c.iter().sum::<f64>().max(1.)).clamp(0., 1.)).collect();
        let mean = |small: bool| {
            let x: Vec<f64> = busy.iter().enumerate().filter(|(i, _)| e.contains(i) == small).map(|x| *x.1).collect();
            if x.is_empty() { 0. } else { x.iter().sum::<f64>() / x.len() as f64 }
        };
        // Windows keeps no load average: how many cores are busy, smoothed the way it is smoothed elsewhere.
        let load = busy.iter().sum::<f64>();
        for (x, over) in l.loads.iter_mut().zip([60., 300., 900.]) {
            let k = (-secs.unwrap_or(1.) / over).exp();
            *x = if *x == 0. { load } else { *x * k + load * (1. - k) };
        }
        out["cpu"] = json!({"user": sum(2) / all, "system": sum(1) / all, "idle": sum(0) / all, "cores": busy, "efficiency": mean(true), "performance": mean(false), "load1": l.loads[0], "load5": l.loads[1], "load15": l.loads[2]});
    }
    l.cores = cores;
    out["uptime"] = json!(GetTickCount64() as f64 / 1000.);

    let all = processes();

    // Memory, by the Mac's names for it.
    let mut m = MEMORYSTATUSEX { dwLength: std::mem::size_of::<MEMORYSTATUSEX>() as u32, ..Default::default() };
    let _ = GlobalMemoryStatusEx(&mut m);
    let mut p = PERFORMANCE_INFORMATION::default();
    let _ = GetPerformanceInfo(&mut p, std::mem::size_of_val(&p) as u32);
    let page = p.PageSize.max(4096) as f64;
    let (total, free) = (m.ullTotalPhys as f64, m.ullAvailPhys as f64);
    let wired = (p.KernelNonpaged as f64 + p.KernelPaged as f64 * 0.7) * page;
    let packed = all.iter().find(|p| p.name == "Memory Compression" || p.name == "MemCompression").map(|p| p.memory as f64).unwrap_or(0.);
    let cached = (p.SystemCache as f64 * page).min(free);
    let used = (total - free).max(0.);
    let load = m.dwMemoryLoad;
    out["memory"] = json!({"total": total, "app": (used - wired - packed).max(0.), "wired": wired.min(used), "compressed": packed, "cached": cached, "free": (free - cached).max(0.),
        "swapTotal": (m.ullTotalPageFile as f64 - total).max(0.), "swapUsed": ((m.ullTotalPageFile - m.ullAvailPageFile) as f64 - used).max(0.), "pressure": if load >= 95 { 4 } else if load >= 85 { 2 } else { 1 }});

    let (down, up, about) = network(yes(v, "slow") || l.net == (0, 0));
    let (read, write) = disks();
    if let Some(s) = secs {
        let per = |a: u64, b: u64| if b == 0 { 0. } else { a.saturating_sub(b) as f64 / s };
        out["down"] = json!(per(down, l.net.0));
        out["up"] = json!(per(up, l.net.1));
        out["read"] = json!(per(read, l.disk.0));
        out["write"] = json!(per(write, l.disk.1));
    }
    (l.net, l.disk) = ((down, up), (read, write));
    (out["totalDown"], out["totalUp"], out["totalRead"], out["totalWritten"]) = (json!(down), json!(up), json!(read), json!(write));
    out["network"] = about;
    out["volumes"] = volumes();

    if yes(v, "processes") {
        let s = secs.unwrap_or(0.);
        let mut l2 = HashMap::new();
        let mut rows: Vec<(&Proc, f64, f64, f64)> = vec![];
        for p in &all {
            let (mut c, mut r, mut w) = (0., 0., 0.);
            if let Some(o) = l.apps.get(&p.pid).filter(|_| s > 0.) {
                c = (p.cpu - o.0).max(0) as f64 / 1e7 / s * 100.;
                r = p.read.saturating_sub(o.1) as f64 / s;
                w = p.write.saturating_sub(o.2) as f64 / s;
            }
            l2.insert(p.pid, (p.cpu, p.read, p.write));
            if p.pid > 4 {
                rows.push((p, c, r, w));
            }
        }
        l.apps = l2;
        let mut top = |key: &dyn Fn(&(&Proc, f64, f64, f64)) -> f64| {
            rows.sort_by(|a, b| key(b).total_cmp(&key(a)));
            json!(rows.iter().take(8).filter(|r| key(r) > 0.).map(|r| json!({"pid": r.0.pid, "name": named(r.0), "cpu": r.1, "memory": r.0.memory, "read": r.2, "write": r.3})).collect::<Vec<_>>())
        };
        out["topCPU"] = top(&|r| r.1);
        out["topMemory"] = top(&|r| r.0.memory as f64);
        out["topDisk"] = top(&|r| r.2 + r.3);
    }
    // What takes longer to find is found on the side, and shown the next time.
    let slow = side(v);
    for k in ["gpu", "temps", "bluetooth"] {
        if !slow[k].is_null() {
            out[k] = slow[k].clone();
        }
    }
    out["battery"] = battery(&slow["battery"]);
    out
}

// MARK: Programs

struct Proc {
    pid: u32,
    name: String,
    cpu: i64,
    memory: u64,
    read: u64,
    write: u64,
}
fn named(p: &Proc) -> String {
    thread_local! { static KNOWN: RefCell<HashMap<(u32, String), String>> = RefCell::new(HashMap::new()); }
    KNOWN.with(|k| {
        let mut k = k.borrow_mut();
        if k.len() > 400 {
            k.clear();
        }
        k.entry((p.pid, p.name.clone())).or_insert_with(|| apps::exe(p.pid).map(|e| apps::called(&e)).unwrap_or_else(|| p.name.trim_end_matches(".exe").into())).clone()
    })
}
/// Every program running, all at once and without asking each.
unsafe fn processes() -> Vec<Proc> {
    let mut b: Vec<u64> = vec![0; 1 << 16];
    loop {
        let mut n = 0;
        let r = NtQuerySystemInformation(5, b.as_mut_ptr().cast(), (b.len() * 8) as u32, &mut n);
        if r == 0xC0000004u32 as i32 {
            b.resize((n as usize / 8) + (1 << 13), 0);
            continue;
        }
        if r != 0 {
            return vec![];
        }
        break;
    }
    let base = b.as_ptr().cast::<u8>();
    let (mut at, mut out) = (0usize, vec![]);
    loop {
        let p = base.add(at);
        let g = |o: usize| *(p.add(o) as *const u64);
        let len = *(p.add(56) as *const u16) as usize / 2;
        let name = if len == 0 { "System".into() } else { String::from_utf16_lossy(std::slice::from_raw_parts(g(64) as *const u16, len)) };
        out.push(Proc { pid: g(80) as u32, name, cpu: (g(40) + g(48)) as i64, memory: g(8).max(if g(8) == 0 { g(144) } else { 0 }), read: g(232), write: g(240) });
        let next = *(p as *const u32) as usize;
        if next == 0 {
            return out;
        }
        at += next;
    }
}

// MARK: Network and disks

unsafe fn network(look: bool) -> (u64, u64, Value) {
    thread_local! { static ABOUT: RefCell<Value> = const { RefCell::new(Value::Null) }; }
    let mut t = std::ptr::null_mut();
    if GetIfTable2(&mut t).is_err() {
        return (0, 0, Value::Null);
    }
    let rows = std::slice::from_raw_parts((*t).Table.as_ptr(), (*t).NumEntries as usize);
    // Real ones only: Windows lists each again for every filter laid over it.
    let real = |r: &&MIB_IF_ROW2| r.InterfaceAndOperStatusFlags._bitfield & 1 != 0 && r.OperStatus == IfOperStatusUp;
    let (down, up) = rows.iter().filter(real).fold((0, 0), |a, r| (a.0 + r.InOctets, a.1 + r.OutOctets));
    if look {
        let mut best = 0;
        let _ = GetBestInterface(u32::from_ne_bytes([1, 1, 1, 1]), &mut best);
        let r = rows.iter().find(|r| r.InterfaceIndex == best).or_else(|| rows.iter().find(real));
        let v = r.map(|r| {
            let wifi = r.Type == IF_TYPE_IEEE80211;
            let mac = r.PhysicalAddress[..(r.PhysicalAddressLength as usize).min(32)].iter().map(|b| format!("{b:02x}")).collect::<Vec<_>>().join(":");
            let mut v = json!({"interface": narrow(&r.Alias), "kind": if wifi { "Wi-Fi" } else { "Ethernet" }, "mac": mac, "ip": address(r.InterfaceIndex)});
            if wifi {
                if let Some((s, rate, ch)) = air(&r.InterfaceGuid) {
                    (v["rssi"], v["rate"], v["channel"]) = (json!(s), json!(rate), json!(ch));
                }
            }
            v
        });
        ABOUT.with(|a| *a.borrow_mut() = v.unwrap_or(Value::Null));
    }
    FreeMibTable(t.cast());
    (down, up, ABOUT.with(|a| a.borrow().clone()))
}
unsafe fn address(index: u32) -> String {
    let mut t = std::ptr::null_mut();
    if GetUnicastIpAddressTable(AF_INET, &mut t).is_err() {
        return String::new();
    }
    let rows = std::slice::from_raw_parts((*t).Table.as_ptr(), (*t).NumEntries as usize);
    let s = rows.iter().find(|r| r.InterfaceIndex == index).map(|r| r.Address.Ipv4.sin_addr.S_un.S_addr.to_ne_bytes().map(|b| b.to_string()).join(".")).unwrap_or_default();
    FreeMibTable(t.cast());
    s
}
/// How strong the Wi-Fi is, how fast, and on which channel.
unsafe fn air(id: &windows::core::GUID) -> Option<(i32, f64, u32)> {
    let (mut h, mut v) = (HANDLE::default(), 0);
    if WlanOpenHandle(2, None, &mut v, &mut h) != 0 {
        return None;
    }
    let (mut n, mut p) = (0, std::ptr::null_mut());
    let mut out = None;
    if WlanQueryInterface(h, id, wlan_intf_opcode_current_connection, None, &mut n, &mut p, None) == 0 {
        let c = &(*p.cast::<WLAN_CONNECTION_ATTRIBUTES>()).wlanAssociationAttributes;
        // Nought to a hundred stands for -100 to -50.
        out = Some((c.wlanSignalQuality as i32 / 2 - 100, c.ulRxRate as f64 / 1000., 0));
        WlanFreeMemory(p);
    }
    if WlanQueryInterface(h, id, wlan_intf_opcode_channel_number, None, &mut n, &mut p, None) == 0 {
        if let Some(o) = &mut out {
            o.2 = *p.cast::<u32>();
        }
        WlanFreeMemory(p);
    }
    WlanCloseHandle(h, None);
    out
}
unsafe fn disks() -> (u64, u64) {
    let (mut r, mut w) = (0, 0);
    for i in 0..16 {
        let n = wide(&format!("\\\\.\\PhysicalDrive{i}"));
        let Ok(h) = CreateFileW(PCWSTR(n.as_ptr()), 0, FILE_SHARE_READ | FILE_SHARE_WRITE, None, OPEN_EXISTING, FILE_FLAGS_AND_ATTRIBUTES(0), None) else { continue };
        let (mut d, mut n) = (DISK_PERFORMANCE::default(), 0);
        if DeviceIoControl(h, IOCTL_DISK_PERFORMANCE, None, 0, Some((&raw mut d).cast()), std::mem::size_of_val(&d) as u32, Some(&mut n), None).is_ok() {
            r += d.BytesRead as u64;
            w += d.BytesWritten as u64;
        }
        let _ = CloseHandle(h);
    }
    (r, w)
}
unsafe fn volumes() -> Value {
    let on = GetLogicalDrives();
    json!((0..26u8)
        .filter(|i| on >> i & 1 == 1)
        .filter_map(|i| {
            let root = format!("{}:\\", (b'A' + i) as char);
            let r = HSTRING::from(&root);
            if !matches!(GetDriveTypeW(&r), 2 | 3) {
                return None;
            }
            let (mut free, mut total) = (0, 0);
            GetDiskFreeSpaceExW(&r, Some(&mut free), Some(&mut total), None).ok()?;
            let mut b = [0u16; 261];
            let _ = GetVolumeInformationW(&r, Some(&mut b), None, None, None, None);
            let n = narrow(&b);
            let letter = &root[..2];
            Some(json!({"name": if n.is_empty() { format!("Local Disk ({letter})") } else { format!("{n} ({letter})") }, "path": root, "total": total, "free": free}))
        })
        .collect::<Vec<_>>())
}

// MARK: Battery

unsafe fn battery(more: &Value) -> Value {
    let mut s = SYSTEM_POWER_STATUS::default();
    if GetSystemPowerStatus(&mut s).is_err() || s.BatteryFlag & 128 != 0 || s.BatteryLifePercent > 100 {
        return json!({"present": false, "onAC": true});
    }
    let mut b = SYSTEM_BATTERY_STATE::default();
    let _ = CallNtPowerInformation(SystemBatteryState, None, 0, Some((&raw mut b).cast()), std::mem::size_of_val(&b) as u32);
    let rate = b.Rate as i32 as f64;
    let charging = s.BatteryFlag & 8 != 0;
    let volts = more["volts"].as_f64().filter(|v| *v > 1.).unwrap_or(0.);
    let left = if charging && rate > 0. { Some(((b.MaxCapacity - b.RemainingCapacity.min(b.MaxCapacity)) as f64 / rate * 60.) as i64) } else if s.BatteryLifeTime != u32::MAX { Some(s.BatteryLifeTime as i64 / 60) } else { None };
    // Windows counts in milliwatt hours; the Mac in milliamp hours.
    let hours = |mwh: f64| if volts > 0. { (mwh / volts).round() } else { mwh };
    json!({"present": true, "percent": s.BatteryLifePercent, "charging": charging, "onAC": s.ACLineStatus == 1, "full": s.ACLineStatus == 1 && !charging && s.BatteryLifePercent >= 95,
        "source": if s.ACLineStatus == 1 { "Power Adapter" } else { "Battery" }, "timeLeft": left, "cycles": more["cycles"], "design": hours(more["design"].as_f64().unwrap_or(0.)), "max": hours(b.MaxCapacity as f64), "current": hours(b.RemainingCapacity as f64),
        "voltage": volts, "amperage": if volts > 0. { rate / 1000. / volts } else { 0. }, "systemPower": rate.abs() / 1000.})
}

// MARK: On the side

static SIDE: Mutex<(Option<Sender<Value>>, Value)> = Mutex::new((None, Value::Null));
/// The last of what takes longer, having asked for the next.
fn side(v: &Value) -> Value {
    let mut s = SIDE.lock().unwrap();
    let tx = s.0.get_or_insert_with(|| {
        let (tx, rx) = channel::<Value>();
        std::thread::spawn(move || unsafe {
            let _ = RoInitialize(RO_INIT_MULTITHREADED);
            let mut q = Counters::new();
            let (mut slow, mut kept) = (None::<Instant>, json!({}));
            // Gone quiet for a minute, it lets go of everything.
            while let Ok(v) = rx.recv_timeout(Duration::from_secs(60)) {
                let v = rx.try_iter().last().unwrap_or(v);
                q.read(&mut kept);
                if slow.is_none_or(|t| t.elapsed() > Duration::from_secs(30)) {
                    slow = Some(Instant::now());
                    if let Some(s) = wmi("ROOT\\WMI") {
                        let one = |q: &str, f: &str| ask(&s, q, &[f]).first().map(|r| r[0]).filter(|n| n.is_finite());
                        kept["battery"] = json!({"volts": one("SELECT Voltage FROM BatteryStatus", "Voltage").map(|v| v / 1000.), "cycles": one("SELECT CycleCount FROM BatteryCycleCount", "CycleCount"), "design": one("SELECT DesignedCapacity FROM BatteryStaticData", "DesignedCapacity")});
                    }
                    if yes(&v, "bluetooth") {
                        kept["bluetooth"] = bluetooth().unwrap_or(json!([]));
                    }
                }
                SIDE.lock().unwrap().1 = kept.clone();
            }
            *SIDE.lock().unwrap() = (None, Value::Null);
        });
        tx
    });
    let _ = tx.send(v.clone());
    s.1.clone()
}
/// Windows' own counters, for the graphics card and how warm it is.
struct Counters {
    q: PDH_HQUERY,
    gpu: Option<PDH_HCOUNTER>,
    memory: Option<PDH_HCOUNTER>,
    warm: Option<PDH_HCOUNTER>,
    model: String,
}
impl Counters {
    unsafe fn new() -> Counters {
        let mut q = PDH_HQUERY::default();
        PdhOpenQueryW(None, 0, &mut q);
        let add = |p: PCWSTR| {
            let mut c = PDH_HCOUNTER::default();
            (PdhAddEnglishCounterW(q, p, 0, &mut c) == 0).then_some(c)
        };
        let c = Counters { q, gpu: add(w!("\\GPU Engine(*)\\Utilization Percentage")), memory: add(w!("\\GPU Adapter Memory(*)\\Total Committed")), warm: add(w!("\\Thermal Zone Information(*)\\High Precision Temperature")), model: card() };
        PdhCollectQueryData(q);
        c
    }
    unsafe fn all(&self, c: Option<PDH_HCOUNTER>) -> Vec<(String, f64)> {
        let Some(c) = c else { return vec![] };
        let (mut n, mut k) = (0, 0);
        PdhGetFormattedCounterArrayW(c, PDH_FMT(PDH_FMT_DOUBLE.0 | 0x8000), &mut n, &mut k, None);
        if n == 0 {
            return vec![];
        }
        let mut b = vec![0u64; (n as usize).div_ceil(8)];
        if PdhGetFormattedCounterArrayW(c, PDH_FMT(PDH_FMT_DOUBLE.0 | 0x8000), &mut n, &mut k, Some(b.as_mut_ptr().cast())) != 0 {
            return vec![];
        }
        std::slice::from_raw_parts(b.as_ptr().cast::<PDH_FMT_COUNTERVALUE_ITEM_W>(), k as usize).iter().filter(|i| i.FmtValue.CStatus == 0).map(|i| (i.szName.to_string().unwrap_or_default(), i.FmtValue.Anonymous.doubleValue)).collect()
    }
    unsafe fn read(&mut self, out: &mut Value) {
        PdhCollectQueryData(self.q);
        // Each program's share of each part of the card: a part's shares add up, and the busiest part is how busy it is.
        let mut parts: HashMap<String, f64> = HashMap::new();
        for (n, v) in self.all(self.gpu) {
            *parts.entry(n.split_once("_luid_").map(|x| x.1.to_string()).unwrap_or(n)).or_default() += v;
        }
        let busy = |kind: &str| parts.iter().filter(|p| p.0.contains(kind)).map(|p| *p.1).fold(0., f64::max).min(100.) / 100.;
        let memory = self.all(self.memory).iter().map(|m| m.1).fold(0., f64::max);
        out["gpu"] = json!({"model": self.model, "use": busy(""), "renderer": busy("engtype_3D"), "memory": memory});
        let warm: Vec<Value> = self.all(self.warm).into_iter().filter(|t| t.1 > 2732.).enumerate().map(|(i, t)| json!({"name": if i == 0 { "Computer".into() } else { format!("Computer {}", i + 1) }, "value": t.1 / 10. - 273.15})).collect();
        out["temps"] = json!(warm);
    }
}
impl Drop for Counters {
    fn drop(&mut self) {
        unsafe {
            PdhCloseQuery(self.q);
        }
    }
}
unsafe fn card() -> String {
    CreateDXGIFactory1::<IDXGIFactory1>().and_then(|f| f.EnumAdapters1(0)?.GetDesc1()).map(|d| narrow(&d.Description).replace("(R)", "").replace("(TM)", "")).unwrap_or_else(|_| "GPU".into())
}
/// What is connected by Bluetooth and says how full its battery is.
fn bluetooth() -> windows::core::Result<Value> {
    const BATTERY: &str = "{104EA319-6EE2-4701-BD47-8DDBF425BBE5} 2";
    const ADDRESS: &str = "System.Devices.Aep.DeviceAddress";
    let props = windows_collections::IIterable::<HSTRING>::from(vec![HSTRING::from(BATTERY), HSTRING::from(ADDRESS), HSTRING::from("System.Devices.Connected")]);
    let l = DeviceInformation::FindAllAsyncWithKindAqsFilterAndAdditionalProperties(&HSTRING::from("System.Devices.Present:=System.StructuredQueryType.Boolean#True"), &props, DeviceInformationKind::Device)?.join()?;
    let mut out: Vec<Value> = vec![];
    for d in l {
        let p = d.Properties()?;
        let Ok(b) = p.Lookup(&HSTRING::from(BATTERY)) else { continue };
        let Ok(b) = windows::core::Interface::cast::<windows::Foundation::IPropertyValue>(&b).and_then(|b| b.GetUInt8()) else { continue };
        let name = d.Name()?.to_string();
        if !out.iter().any(|o| o["name"] == name.as_str()) {
            out.push(json!({"name": name, "address": d.Id()?.to_string(), "battery": b}));
        }
    }
    Ok(json!(out))
}
