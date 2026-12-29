import Darwin
import Foundation

/// 앱 하나(헬퍼 프로세스까지 합친 것)의 최근 사용량.
public struct Usage {
    public static let length = 40
    public private(set) var cpu: [Double] = []      // 코어 하나 = 100
    public private(set) var memory: [Double] = []   // 바이트. 활성 상태 보기의 "메모리"와 같은 값

    public init() {}
    mutating func add(cpu c: Double, memory m: Double) {
        cpu = Array((cpu + [c]).suffix(Self.length))
        memory = Array((memory + [m]).suffix(Self.length))
    }

    public var cpuText: String { "\(Int((cpu.last ?? 0).rounded()))%" }
    public var memoryText: String {
        let mb = (memory.last ?? 0) / 1_048_576
        return mb >= 1000 ? String(format: mb >= 10_240 ? "%.0f GB" : "%.1f GB", mb / 1024) : "\(Int(mb.rounded())) MB"
    }

    /// 그래프 높이(0…1). CPU 는 0 부터 그리고, 조용한 앱의 작은 떨림이 커 보이지 않게 최소 눈금을 둔다.
    public var cpuShape: [Double] {
        let top = max(cpu.max() ?? 0, 25)
        return cpu.map { $0 / top }
    }
    /// 메모리는 늘고 주는 것이 보이도록 자기 범위로 그린다. 변화가 20% 보다 작으면 거의 평평하다.
    public var memoryShape: [Double] {
        guard let low = memory.min(), let high = memory.max(), high > 0 else { return [] }
        let span = max(high - low, high * 0.2)
        return memory.map { 0.5 + ($0 - (low + high) / 2) / span }
    }
}

/// 모든 프로세스를 읽어 책임 앱별로 더한다. 한 번에 몇 ms. 한 큐에서만 쓴다.
public final class UsageSampler {
    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    /// 공개된 API 가 아니라서, 없으면 프로세스 자신에게만 더한다.
    private static let responsible = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: Responsible.self) }
    private let owner: (pid_t) -> pid_t
    private var ticks: [pid_t: UInt64] = [:]
    private var last: UInt64 = 0
    private var history: [pid_t: Usage] = [:]

    public init(owner: ((pid_t) -> pid_t)? = nil) {
        self.owner = owner ?? { pid in
            let r = Self.responsible?(pid) ?? pid
            return r > 0 ? r : pid
        }
    }

    public func sample() -> [pid_t: Usage] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        let now = mach_absolute_time()   // 잠자는 동안은 흐르지 않는다
        var nextTicks: [pid_t: UInt64] = [:]
        var sums: [pid_t: (ticks: UInt64, memory: UInt64)] = [:]
        for pid in pids.prefix(max(count, 0)) where pid > 0 {
            var r = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &r) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            guard status == 0 else { continue }   // 다른 사용자의 프로세스
            let total = r.ri_user_time + r.ri_system_time
            nextTicks[pid] = total
            // 지난번 이후 새로 생긴 프로세스는 전부, 처음 보는 오래된 프로세스는 0 으로 센다.
            let before = ticks[pid] ?? (last > 0 && r.ri_proc_start_abstime > last ? 0 : total)
            let id = owner(pid)
            let s = sums[id] ?? (0, 0)
            sums[id] = (s.ticks + (total >= before ? total - before : 0), s.memory + r.ri_phys_footprint)
        }
        let first = last == 0
        let elapsed = Double(now - last)
        ticks = nextTicks
        last = now
        var next: [pid_t: Usage] = [:]
        for (id, s) in sums {
            var u = history[id] ?? Usage()
            if !first { u.add(cpu: Double(s.ticks) / elapsed * 100, memory: Double(s.memory)) }
            next[id] = u
        }
        history = next
        return next
    }
}
