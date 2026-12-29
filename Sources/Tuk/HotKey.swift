import AppKit
import Carbon.HIToolbox

/// 전역 단축키. Carbon 등록은 별도 권한이 필요 없다.
final class HotKey {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static let installed: Void = {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            HotKey.actions[id.id]?()
            return noErr
        }, 1, &spec, nil, nil)
    }()

    private var ref: EventHotKeyRef?
    private let id: UInt32

    /// 다른 앱이 이미 등록한 단축키면 nil.
    init?(key: Int, modifiers: Int, action: @escaping () -> Void) {
        _ = Self.installed
        id = Self.nextID
        Self.nextID += 1
        let status = RegisterEventHotKey(UInt32(key), UInt32(modifiers), EventHotKeyID(signature: 0x54554B20, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr else { return nil }
        Self.actions[id] = action
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        Self.actions[id] = nil
    }
}
