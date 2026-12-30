import AppKit
import Carbon.HIToolbox
import ServiceManagement

/// 전역 단축키 하나.
struct Combo: Codable, Equatable {
    var code: Int, modifiers: Int, label: String   // modifiers 는 Carbon 값

    /// 눌린 키로 만든다. 다른 앱을 방해할 키면 까닭을 돌려준다.
    static func from(_ e: NSEvent) -> Result<Combo, Refusal> {
        let f = e.modifierFlags, function = functionKeys[Int(e.keyCode)]
        let parts: [(NSEvent.ModifierFlags, Int, String)] = [(.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")]
        let held = parts.filter { f.contains($0.0) }, name = function ?? (e.keyCode == UInt16(kVK_Space) ? "Space" : letter(e.keyCode))
        guard let name else { return .failure(Refusal(why: "이 키는 쓸 수 없습니다")) }
        if function == nil {
            guard f.contains(.command) || f.contains(.option) || f.contains(.control) else { return .failure(Refusal(why: "⌘ ⌥ ⌃ 가운데 하나와 함께 누르세요")) }
            if name != "Space", f.intersection([.command, .option, .control, .shift]) == .command { return .failure(Refusal(why: "⌘\(name) 는 다른 앱이 씁니다. ⌥ 나 ⌃ 를 더하세요")) }
        }
        return .success(Combo(code: Int(e.keyCode), modifiers: held.reduce(0) { $0 | $1.1 }, label: held.map(\.2).joined() + name))
    }
    struct Refusal: Error { let why: String }

    private static let functionKeys: [Int: String] = Dictionary(uniqueKeysWithValues:
        [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
            .enumerated().map { ($0.element, "F\($0.offset + 1)") })
    /// 한글 입력 상태에서도 자판에 적힌 영문을 얻는다.
    private static func letter(_ code: UInt16) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0, n = 0, out = [UniChar](repeating: 0, count: 4)
        let ok = data.withUnsafeBytes { UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &n, &out) }
        let s = String(utf16CodeUnits: out, count: n).uppercased()
        return ok == noErr && s.contains(where: { !$0.isWhitespace && $0.unicodeScalars.allSatisfy { $0.value > 32 && $0.value != 127 } }) ? s : nil
    }
}

/// 단축키와 처음 켰을 때의 안내. 안내는 목록의 줄로 보이고, ↩ 로 바로 바뀐다.
@MainActor final class Setup {
    var onMode: (Mode) -> Void = { _ in }, onShow: (Mode) -> Void = { _ in }, onChange: () -> Void = {}, say: (String) -> Void = { _ in }
    /// 시스템이 띄우는 물음이 가리지 않게 비켜 준다.
    var onLeave: () -> Void = {}
    private(set) var failed: [String] = []
    /// ⌘Space 를 Spotlight 이 쓰고 있어 ⌥Space 로 대신 연다. 키를 직접 정했으면 보지 않는다.
    private(set) var besideSpotlight = Setup.spotlightHoldsKey
    private var keys: [HotKey] = []
    private var recording: (name: String, monitor: Any)?
    private var watch: Timer?
    private let store = UserDefaults.standard

    var openKey: Combo { saved("openKey") ?? (besideSpotlight ? Combo(code: kVK_Space, modifiers: optionKey, label: "⌥Space") : Self.commandSpace) }
    var clipsKey: Combo { saved("clipsKey") ?? Combo(code: kVK_ANSI_V, modifiers: optionKey, label: "⌥V") }
    private static let commandSpace = Combo(code: kVK_Space, modifiers: cmdKey, label: "⌘Space")
    private func saved(_ name: String) -> Combo? { store.data(forKey: name).flatMap { try? JSONDecoder().decode(Combo.self, from: $0) } }

    // MARK: 단축키

    func register() {
        keys = []
        failed = []
        besideSpotlight = Self.spotlightHoldsKey
        for (combo, mode) in [(openKey, Mode.apps), (clipsKey, .clips)] {
            if let k = HotKey(key: combo.code, modifiers: combo.modifiers, action: { [weak self] in self?.onMode(mode) }) { keys.append(k) }
            else { failed.append(combo.label); NSLog("단축키 등록 실패: %@", combo.label) }
        }
        // Spotlight 의 단축키를 끄면 알아서 ⌘Space 로 옮긴다.
        watch?.invalidate()
        watch = besideSpotlight && saved("openKey") == nil ? .scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.recording == nil, !Self.spotlightHoldsKey { self.register(); self.say("이제 ⌘Space 로 엽니다"); self.onChange() } }
        } : nil
    }

    /// 시스템 설정에서 Spotlight 의 ⌘Space 가 켜져 있는가. 바꾼 적이 없으면 켜져 있다.
    private static var spotlightHoldsKey: Bool {
        if ProcessInfo.processInfo.environment["TUK_ALONE"] != nil { return true }   // 새 Mac 인 척한다
        let domain = "com.apple.symbolichotkeys" as CFString
        CFPreferencesAppSynchronize(domain)
        guard let spot = (CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, domain) as? [String: Any])?["64"] as? [String: Any] else { return true }
        guard (spot["enabled"] as? NSNumber)?.boolValue != false else { return false }
        // 켜져 있어도 다른 키로 옮겼으면 ⌘Space 는 비어 있다. [글자, 키 번호, 조합키]
        guard let p = (spot["value"] as? [String: Any])?["parameters"] as? [NSNumber], p.count == 3 else { return true }
        return p[1].intValue == kVK_Space && p[2].intValue == 1 << 20
    }

    private func record(_ name: String) {
        cancel()
        keys = []   // 지금 쓰는 키도 다시 고를 수 있게 잠시 놓는다
        guard let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in self?.take(e); return nil }) else { return register() }
        recording = (name, monitor)
        onChange()
    }
    private func take(_ e: NSEvent) {
        guard let name = recording?.name else { return }
        if e.keyCode == UInt16(kVK_Escape) { return cancel() }
        switch Combo.from(e) {
        case .failure(let r): say(r.why)
        case .success(let combo):
            guard combo != (name == "openKey" ? clipsKey : openKey) else { return say("\(combo.label) 는 tuk 이 이미 씁니다") }
            let before = store.data(forKey: name)
            store.set(try? JSONEncoder().encode(combo), forKey: name)
            cancel()
            if failed.contains(combo.label) { store.set(before, forKey: name); register(); say("\(combo.label) 는 다른 앱이 쓰고 있습니다") }
            else { say(name == "openKey" ? "이제 \(combo.label) 로 엽니다" : "이제 \(combo.label) 로 클립보드를 엽니다") }
            onChange()
        }
    }
    /// 키 받기를 그만두고 단축키를 되살린다. 창이 닫힐 때도 부른다.
    func cancel() {
        guard let r = recording else { return }
        NSEvent.removeMonitor(r.monitor)
        recording = nil
        register()
        onChange()
    }

    // MARK: 안내

    private var path: String { Bundle.main.bundlePath }
    private var homeless: Bool { ProcessInfo.processInfo.environment["TUK_ALONE"] != nil || !path.hasPrefix("/Applications/") && !path.hasPrefix(NSHomeDirectory() + "/Applications/") && !path.contains("/build/") }

    func rows() -> [Place] {
        func row(_ id: String, _ symbol: String, _ title: String, _ note: String, _ state: String, _ help: String, _ open: @escaping () -> Void) -> Place {
            Place(id: "setup:" + id, app: "", title: title, note: note, state: state, urgent: false, terms: [], symbol: symbol, help: help, open: open)
        }
        var all: [Place] = []
        if homeless {
            all.append(row("move", "arrow.down.app", "응용 프로그램으로 옮기기", "↩ 옮기고 다시 켜기", "권장", "지금은 내려받은 자리에서 돌고 있습니다.\n\n응용 프로그램 폴더로 옮겨야 로그인할 때 시작과 권한이 제대로 유지됩니다.") { [weak self] in self?.move() })
        }
        let a = recording?.name == "openKey", b = recording?.name == "clipsKey"
        all.append(row("open", "keyboard", "여는 키", a ? "새 키를 누르세요 (esc 취소)" : "↩ 다른 키로 바꾸기", a ? "…" : openKey.label,
                       "어느 앱에서든 \(openKey.label) 로 열고, 한 번 더 누르면 닫습니다.\n\n열리면 바로 칩니다. ↩ 로 가고, ⌘1–9 로 그 줄에 바로 갑니다.\n\n⌘Q 는 tuk 이 아니라 고른 앱을 종료합니다.") { [weak self] in self?.record("openKey") })
        if besideSpotlight, saved("openKey") == nil {
            all.append(row("spotlight", "magnifyingglass", "⌘Space 로 열기", "↩ 키보드 설정 열기", "Spotlight 이 씀", "⌘Space 를 지금은 Spotlight 이 쓰고 있습니다.\n\n열리는 설정에서\n1. 키보드 단축키…\n2. Spotlight\n3. 'Spotlight 검색 보기' 끄기\n\n끄고 나면 tuk 이 알아서 ⌘Space 로 옮겨 갑니다.") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
            })
        }
        all.append(row("clips", "doc.on.clipboard", "클립보드 키", b ? "새 키를 누르세요 (esc 취소)" : "↩ 다른 키로 바꾸기", b ? "…" : clipsKey.label,
                       "\(clipsKey.label) 로 복사한 것을 최근 것부터 봅니다. 글, 그림, 파일을 1,000개까지 둡니다.\n\n이 Mac 에만, 암호화하지 않고 남깁니다. 암호 관리자가 감추라고 표시한 것은 남기지 않습니다.") { [weak self] in self?.record("clipsKey") })
        let paste = Clipboard.canPaste
        all.append(row("paste", "arrow.right.doc.on.clipboard", "자동 붙여넣기", paste ? "골라서 ↩ 하면 바로 붙습니다" : "↩ 권한 요청하기", paste ? "켜짐" : "꺼짐",
                       "고른 기록을 쓰던 앱에 바로 붙여넣습니다. 손쉬운 사용 권한이 필요합니다.\n\n권한이 없으면 복사까지만 하니, ⌘V 를 직접 누르면 됩니다.") { [weak self] in
            if Clipboard.canPaste { self?.say("이미 켜져 있습니다") } else { self?.onLeave(); Clipboard.requestPaste() }
        })
        let on = Windows.isOn, sees = Windows.canSee
        all.append(row("windows", "macwindow.on.rectangle", "창 탭", on ? "↩ 끄기" : "↩ 켜기", !on ? "꺼짐" : sees ? "켜짐" : "권한 필요",
                       "열린 창들을 그림으로 펼쳐 놓고 골라 갑니다. 켜면 탭이 하나 생깁니다.\n\n화면 기록 권한이 필요합니다. 허락한 뒤 tuk 을 다시 켜세요.\n\n창 탭을 볼 때 한 장씩만 작게 뜨고, 닫으면 바로 버립니다. 저장하거나 보내지 않습니다.") { [weak self] in
            Windows.isOn.toggle()
            self?.onChange()
            if Windows.isOn, !Windows.canSee { self?.onLeave(); Windows.request() }
        })
        all.append(row("haptic", "hand.tap", "트랙패드 울림", Touch.isOn ? "↩ 끄기" : "↩ 켜기", Touch.isOn ? "켜짐" : "꺼짐",
                       "두 손가락으로 위아래로 쓸면 줄이 손을 따라 돌고, 한 줄마다 톡 울립니다. 옆으로 쓸면 탭이 바뀝니다.\n\n고른 뒤 다이얼 가운데를 누르면 열립니다.") { [weak self] in
            Touch.isOn.toggle()
            Touch.tap()
            self?.onChange()
        })
        let login = SMAppService.mainApp.status
        all.append(row("login", "power", "로그인할 때 시작", login == .enabled ? "↩ 끄기" : "↩ 켜기", login == .enabled ? "켜짐" : login == .requiresApproval ? "승인 필요" : "꺼짐",
                       "Mac 을 켜면 tuk 도 함께 켜집니다. 창 없이 메뉴 막대에만 있습니다.") { [weak self] in self?.toggleLogin() })
        all.append(row("start", "arrow.right", "시작하기", "↩ 앱 목록으로", "", "⇥ 로 앱, 클립보드, 터미널을 오갑니다. ⌘T 는 터미널로 바로 가고, 터미널에서 나올 때는 ⌃⇥ 입니다.\n\n이 화면은 ⌘, 로 언제든 다시 엽니다.") { [weak self] in self?.onShow(.apps) })
        return all
    }

    func toggleLogin() {
        do {
            switch SMAppService.mainApp.status {
            case .enabled: try SMAppService.mainApp.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try SMAppService.mainApp.register()
            }
        } catch { say("바꾸지 못했습니다: \(error.localizedDescription)") }
        onChange()
    }

    /// 자신을 응용 프로그램 폴더에 복사하고 그쪽을 켠다. 있던 것은 휴지통으로 보낸다.
    private func move() {
        let files = FileManager.default, to = URL(fileURLWithPath: "/Applications/Tuk.app")
        do {
            if files.fileExists(atPath: to.path) { try files.trashItem(at: to, resultingItemURL: nil) }
            try files.copyItem(at: URL(fileURLWithPath: path), to: to)
            // 이미 열기를 허락받아 돌고 있는 앱이다. 표시가 남으면 macOS 가 옮긴 앱을 또 임시 자리에서 켠다.
            let clear = try Process.run(URL(fileURLWithPath: "/usr/bin/xattr"), arguments: ["-dr", "com.apple.quarantine", to.path])
            clear.waitUntilExit()
            _ = try Process.run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "while kill -0 $1 2>/dev/null; do sleep 0.1; done; open \"$2\" --args --show setup", "sh", "\(getpid())", to.path])
            NSApp.terminate(nil)
        } catch { say("옮기지 못했습니다: \(error.localizedDescription)") }
    }
}
