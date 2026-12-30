import Darwin
import Foundation
import IOKit
import IOKit.ps

/// 이 컴퓨터의 한순간. 모두 권한 없이 읽는 값이다. 빠르기는 앞서 잰 때와의 차이로 구한다.
public struct Vitals {
    public var cores: [Double] = []                 // 코어마다 0…1
    public var cpu: Double { cores.isEmpty ? 0 : cores.reduce(0, +) / Double(cores.count) }
    public var app = 0.0, wired = 0.0, packed = 0.0, memory = 0.0, swap = 0.0   // 바이트. memory 는 달린 양
    public var gpu: Double?
    public var netIn = 0.0, netOut = 0.0, diskRead = 0.0, diskWrite = 0.0       // 초당 바이트
    public var diskFree = 0.0, diskSize = 0.0
    public var battery: Int?, charging = false
    public var thermal = 0                          // ProcessInfo.ThermalState
    public var uptime = 0.0
    public init() {}

    public static func size(_ bytes: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = max(0, bytes), i = 0
        while v >= 999.5, i < units.count - 1 { v /= 1000; i += 1 }
        return (i == 0 || v >= 99.5 ? String(format: "%.0f ", v) : String(format: "%.1f ", v)) + units[i]
    }
    /// 메모리는 macOS 처럼 1024 로 센다.
    public static func gigs(_ bytes: Double) -> String { let v = bytes / 1_073_741_824; return String(format: v >= 99.5 || v == v.rounded() ? "%.0f" : "%.1f", v) }
    public static func since(_ seconds: Double) -> String {
        let m = Int(seconds / 60)
        return m >= 1440 ? "\(m / 1440)일" : m >= 60 ? "\(m / 60)시간" : "\(m)분"
    }
}

public final class VitalsSampler {
    private var ticks: [(busy: UInt32, all: UInt32)] = [], net: [String: (UInt32, UInt32)] = [:], disk: (Double, Double)?, last: Date?
    public init() {}

    public func sample(now: Date = Date()) -> Vitals {
        var v = Vitals()
        let gap = last.map { max(now.timeIntervalSince($0), 0.05) }
        last = now
        v.cores = cores()
        memory(&v)
        v.gpu = Self.stats("IOAccelerator", "PerformanceStatistics").compactMap { $0["Device Utilization %"] as? Double }.max().map { min($0 / 100, 1) }
        let n = network()
        let d = Self.stats("IOBlockStorageDriver", "Statistics").reduce((0.0, 0.0)) { ($0.0 + ($1["Bytes (Read)"] as? Double ?? 0), $0.1 + ($1["Bytes (Write)"] as? Double ?? 0)) }
        if let gap {
            (v.netIn, v.netOut) = (n.0 / gap, n.1 / gap)
            if let disk { (v.diskRead, v.diskWrite) = (max(0, d.0 - disk.0) / gap, max(0, d.1 - disk.1) / gap) }
        }
        disk = d
        var fs = statfs()
        if statfs("/System/Volumes/Data", &fs) == 0 || statfs("/", &fs) == 0 { v.diskFree = Double(fs.f_bavail) * Double(fs.f_bsize); v.diskSize = Double(fs.f_blocks) * Double(fs.f_bsize) }
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for s in list {
                guard let p = IOPSGetPowerSourceDescription(info, s)?.takeUnretainedValue() as? [String: Any], p[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                      let now = p[kIOPSCurrentCapacityKey] as? Int, let full = p[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
                v.battery = now * 100 / full
                v.charging = p[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            }
        }
        v.thermal = ProcessInfo.processInfo.thermalState.rawValue
        var boot = timeval(), size = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 { v.uptime = now.timeIntervalSince1970 - Double(boot.tv_sec) }
        return v
    }

    private func cores() -> [Double] {
        var n: natural_t = 0, info: processor_info_array_t?, count: mach_msg_type_number_t = 0
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &n, &info, &count) == KERN_SUCCESS, let info else { return [] }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(count) * MemoryLayout<integer_t>.stride)) }
        let now = (0..<Int(n)).map { i -> (busy: UInt32, all: UInt32) in
            let t = (0..<Int(CPU_STATE_MAX)).map { UInt32(bitPattern: info[i * Int(CPU_STATE_MAX) + $0]) }
            let busy = t[Int(CPU_STATE_USER)] &+ t[Int(CPU_STATE_SYSTEM)] &+ t[Int(CPU_STATE_NICE)]
            return (busy, busy &+ t[Int(CPU_STATE_IDLE)])
        }
        defer { ticks = now }
        guard ticks.count == now.count else { return now.map { _ in 0 } }
        return zip(now, ticks).map { a, b in let all = a.all &- b.all; return all == 0 ? 0 : min(1, Double(a.busy &- b.busy) / Double(all)) }
    }

    private func memory(_ v: inout Vitals) {
        var vm = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let status = withUnsafeMutablePointer(to: &vm) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) } }
        v.memory = Double(ProcessInfo.processInfo.physicalMemory)
        if status == KERN_SUCCESS {
            let page = Double(getpagesize())
            v.app = max(0, Double(vm.internal_page_count) - Double(vm.purgeable_count)) * page
            v.wired = Double(vm.wire_count) * page
            v.packed = Double(vm.compressor_page_count) * page
        }
        var s = xsw_usage(), size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &s, &size, nil, 0) == 0 { v.swap = Double(s.xsu_used) }
    }

    /// 실제 랜 장치(en*)만 센다. VPN 까지 더하면 같은 것을 두 번 센다. 계수기는 32비트라 넘치면 돌아온다.
    private func network() -> (Double, Double) {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return (0, 0) }
        defer { freeifaddrs(first) }
        var sum = (0.0, 0.0), seen: [String: (UInt32, UInt32)] = [:], p = first
        while let i = p {
            p = i.pointee.ifa_next
            let name = String(cString: i.pointee.ifa_name)
            guard name.hasPrefix("en"), i.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), let d = i.pointee.ifa_data?.assumingMemoryBound(to: if_data.self).pointee else { continue }
            seen[name] = (d.ifi_ibytes, d.ifi_obytes)
            if let b = net[name] { sum.0 += Double(d.ifi_ibytes &- b.0); sum.1 += Double(d.ifi_obytes &- b.1) }
        }
        net = seen
        return sum
    }

    private static func stats(_ kind: String, _ key: String) -> [[String: Any]] {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kind), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        var out: [[String: Any]] = []
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            if let d = IORegistryEntryCreateCFProperty(s, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] { out.append(d) }
        }
        return out
    }
}
