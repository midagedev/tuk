import AppKit

/// 손가락이 트랙패드에서 느끼는 울림. 손가락이 닿아 있는 동안에만 부른다.
///
/// AppKit 의 공식 무늬 셋은 모두 같은 약한 울림으로 나가 느껴지지 않는다(battle 에서 재 봄). 그래서 공개되지 않은
/// MultitouchSupport 로 직접 울리고, 그것이 없는 macOS 에서는 AppKit 으로 돌아간다. 읽는 것은 없고 울리기만 한다.
enum Touch {
    /// 손으로 견주어 고른 울림. 2–6 가운데 이것이 톡 하고 끊긴다.
    private static let wave: Int32 = 6
    /// 시험 중에는 울리는 대신 적는다.
    nonisolated(unsafe) static var instead: (() -> Void)?

    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: "haptic") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "haptic") }
    }

    /// 곧 울릴 것 같으면 부른다. 블루투스 트랙패드는 여는 데 0.3초 걸린다.
    @MainActor static func ready() { if isOn, instead == nil { pads.wake() } }

    @MainActor static func tap() {
        guard isOn else { return }
        if let instead { return instead() }
        // 이벤트에 적힌 장치 번호(IOKit 등록 번호)로 만지는 쪽만 울린다.
        let from = NSApp.currentEvent?.cgEvent?.getIntegerValueField(CGEventField(rawValue: 87)!) ?? 0
        if Library.shared == nil { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        else { pads.play(from) }
    }

    private static let pads = Pads()

    /// 울리는 데 4ms 까지 걸려 따로 도는 줄에서 한다. 20초 쉬면 트랙패드를 놓는다.
    private final class Pads: @unchecked Sendable {
        private let queue = DispatchQueue(label: "tuk.touch", qos: .userInteractive)
        private var open: [(from: Int64, actuator: CFTypeRef)] = [], isOpen = false, turn = 0, stranger: Int64 = 0
        private var woken = 0.0   // 메인에서만

        func wake() {
            let now = CACurrentMediaTime()
            guard now - woken > 5 else { return }
            woken = now
            queue.async { self.prepare() }
        }
        func play(_ from: Int64) {
            let since = CACurrentMediaTime()
            queue.async { [self] in
                prepare()
                // 새로 붙은 트랙패드면 한 번 다시 찾는다. 마우스로 굴리는 중이면 찾아도 없으니 울리지 않는다.
                if from != 0, from != stranger, !open.contains(where: { $0.from == from }) { release(); prepare(); if !open.contains(where: { $0.from == from }) { stranger = from } }
                guard let n = open.firstIndex(where: { $0.from == from }) ?? (from == 0 && open.count == 1 ? 0 : nil) else { return }
                if CACurrentMediaTime() - since > 0.06 { return }   // 늦은 울림은 손가락이 하는 일과 맞지 않는다
                if Library.shared?.play(open[n].actuator, Touch.wave, 0, 0, 0) != 0 { release(); stranger = 0 }
            }
        }
        private func prepare() {
            turn += 1
            let mine = turn
            queue.asyncAfter(deadline: .now() + 20) { [self] in if turn == mine { release() } }
            guard !isOpen, let l = Library.shared else { return }
            isOpen = true
            for device in (l.list()?.takeRetainedValue() as? [AnyObject]) ?? [] {
                var number: UInt64 = 0, from: UInt64 = 0
                guard l.number(device, &number) == 0, IORegistryEntryGetRegistryEntryID(l.service(device), &from) == 0,
                      let actuator = l.make(number)?.takeRetainedValue(), l.open(actuator) == 0 else { continue }
                open.append((Int64(bitPattern: from), actuator))
            }
        }
        private func release() {
            open.forEach { _ = Library.shared?.close($0.actuator) }
            (open, isOpen) = ([], false)
        }
    }

    private struct Library: @unchecked Sendable {
        let list: @convention(c) () -> Unmanaged<CFArray>?
        let service: @convention(c) (AnyObject) -> io_service_t
        let number: @convention(c) (AnyObject, UnsafeMutablePointer<UInt64>) -> Int32
        let make: @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
        let open: @convention(c) (CFTypeRef) -> Int32
        let close: @convention(c) (CFTypeRef) -> Int32
        let play: @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32

        static let shared: Library? = {
            guard let lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY) else { return nil }
            func find<T>(_ name: String, _: T.Type) -> T? { dlsym(lib, name).map { unsafeBitCast($0, to: T.self) } }
            guard let a = find("MTDeviceCreateList", (@convention(c) () -> Unmanaged<CFArray>?).self),
                  let b = find("MTDeviceGetService", (@convention(c) (AnyObject) -> io_service_t).self),
                  let c = find("MTDeviceGetDeviceID", (@convention(c) (AnyObject, UnsafeMutablePointer<UInt64>) -> Int32).self),
                  let d = find("MTActuatorCreateFromDeviceID", (@convention(c) (UInt64) -> Unmanaged<CFTypeRef>?).self),
                  let e = find("MTActuatorOpen", (@convention(c) (CFTypeRef) -> Int32).self),
                  let f = find("MTActuatorClose", (@convention(c) (CFTypeRef) -> Int32).self),
                  let g = find("MTActuatorActuate", (@convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32).self) else { return nil }
            return Library(list: a, service: b, number: c, make: d, open: e, close: f, play: g)
        }()
    }
}
