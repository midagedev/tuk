import Darwin
import Foundation

/// 이 컴퓨터 전체의 사용량(0…1)과 macOS 가 판단한 메모리 압박(1 보통, 2 주의, 4 위험).
public struct Load {
    public let cpu: Double, memory: Double, pressure: Int

    public init(cpu: Double = 0) {
        self.cpu = cpu
        var vm = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        // 활성 상태 보기의 "사용된 메모리": 앱 + 와이어드 + 압축.
        let pages = Double(vm.internal_page_count) - Double(vm.purgeable_count) + Double(vm.wire_count) + Double(vm.compressor_page_count)
        memory = status == KERN_SUCCESS ? min(max(pages * Double(getpagesize()) / Double(ProcessInfo.processInfo.physicalMemory), 0), 1) : 0
        var level: Int32 = 1, size = MemoryLayout<Int32>.size
        pressure = sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 ? Int(level) : 1
    }
}
