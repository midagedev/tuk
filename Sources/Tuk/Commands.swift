import AppKit
import TukCore

/// 이름으로 찾아 하는 일. 두 가지다: 언제나 있는 명령(`all`), 고른 것에 할 수 있는 동작(⌘K).
@MainActor final class Commands {
    var onShow: (Mode) -> Void = { _ in }, say: (String) -> Void = { _ in }, clipboard: Clipboard?
    /// 터미널에 이 줄을 넣고 돌린다.
    var onShell: (String) -> Void = { _ in }

    /// 줄의 이름, 찾을 때 쓰는 다른 이름들, 그림, 하는 일.
    static func make(_ id: String, _ title: String, _ symbol: String, _ other: [String] = [], note: String = "명령", state: String = "", stays: Bool = false, _ run: @escaping () -> Void) -> Place {
        Place(id: "do:" + id, app: "", title: title, note: note, state: state, urgent: false, terms: ([title] + other).map(Term.init), symbol: symbol, stays: stays, open: run)
    }

    lazy var all: [Place] = {
        let make = Self.make
        @MainActor func settings(_ title: String, _ symbol: String, _ id: String, _ other: [String]) -> Place {
            make("pane." + id, title + " 설정", symbol, other, "시스템 설정", "", false) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:" + id)!) }
        }
        return [
            make("lock", "화면 잠그기", "lock", ["lock screen", "잠금"], "명령", "", false) { Self.lock() },
            make("sleep", "잠자기", "moon", ["sleep"], "명령", "", false) { [weak self] in self?.script("tell application \"System Events\" to sleep") },
            make("dark", "다크 모드 바꾸기", "circle.lefthalf.filled", ["dark mode", "라이트 모드", "light mode"], "명령", "", false) { [weak self] in
                self?.script("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
            },
            make("shot", "화면 찍기", "camera.viewfinder", ["screenshot", "스크린샷", "캡처"], "명령", "", false) { Self.launch("/System/Applications/Utilities/Screenshot.app") },
            make("saver", "화면 보호기", "sparkles.tv", ["screen saver"], "명령", "", false) { Self.launch("/System/Library/CoreServices/ScreenSaverEngine.app") },
            make("trash", "휴지통 열기", "trash", ["trash"], "명령", "", false) { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash")) },
            make("downloads", "다운로드 폴더", "arrow.down.circle", ["downloads"], "폴더", "", false) { Self.folder(.downloadsDirectory) },
            make("documents", "문서 폴더", "doc", ["documents"], "폴더", "", false) { Self.folder(.documentDirectory) },
            make("desktop", "데스크탑 폴더", "menubar.dock.rectangle", ["desktop"], "폴더", "", false) { Self.folder(.desktopDirectory) },
            make("home", "홈 폴더", "house", ["home"], "폴더", "", false) { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory())) },
            make("clips", "클립보드 기록 보기", "doc.on.clipboard", ["clipboard"], "tuk", "", true) { [weak self] in self?.onShow(.clips) },
            make("terminal", "터미널 탭", "terminal", ["shell", "셸"], "tuk", "", true) { [weak self] in self?.onShow(.terminal) },
            make("setup", "tuk 설정", "gearshape", ["settings", "단축키", "환경설정"], "tuk", "", true) { [weak self] in self?.onShow(.setup) },
            settings("소리", "speaker.wave.2", "com.apple.Sound-Settings.extension", ["sound", "출력 장치", "볼륨"]),
            settings("디스플레이", "display", "com.apple.Displays-Settings.extension", ["display", "해상도", "모니터"]),
            settings("블루투스", "wave.3.right", "com.apple.BluetoothSettings", ["bluetooth"]),
            settings("와이파이", "wifi", "com.apple.wifi-settings-extension", ["wifi", "wi-fi"]),
            settings("네트워크", "network", "com.apple.Network-Settings.extension", ["network", "vpn"]),
            settings("키보드", "keyboard", "com.apple.Keyboard-Settings.extension", ["keyboard", "입력 소스"]),
            settings("트랙패드", "hand.point.up.left", "com.apple.Trackpad-Settings.extension", ["trackpad"]),
            settings("마우스", "computermouse", "com.apple.Mouse-Settings.extension", ["mouse"]),
            settings("배터리", "battery.75percent", "com.apple.Battery-Settings.extension", ["battery"]),
            settings("알림", "bell", "com.apple.Notifications-Settings.extension", ["notifications"]),
            settings("집중 모드", "moon.circle", "com.apple.Focus-Settings.extension", ["focus", "방해 금지"]),
            settings("개인정보 보호", "hand.raised", "com.apple.settings.PrivacySecurity.extension", ["privacy", "security", "보안", "권한"]),
            settings("로그인 항목", "person.badge.key", "com.apple.LoginItems-Settings.extension", ["login items"]),
            settings("데스크탑 및 Dock", "dock.rectangle", "com.apple.Desktop-Settings.extension", ["dock", "핫 코너"]),
            settings("배경화면", "photo", "com.apple.Wallpaper-Settings.extension", ["wallpaper"]),
            settings("저장 공간", "internaldrive", "com.apple.settings.Storage", ["storage", "용량"]),
            settings("소프트웨어 업데이트", "arrow.triangle.2.circlepath", "com.apple.Software-Update-Settings.extension", ["software update"]),
        ]
    }()

    /// 앱 이름보다 앞서지 않게, 말의 첫머리가 맞는 것만. ">" 로 시작하면 명령만 넉넉히 찾는다.
    func search(_ raw: String, loose: Bool) -> [Place] {
        let q = Query(raw)
        guard !q.isEmpty else { return loose ? all : [] }
        return all.enumerated().map { ($0.offset, $0.element, $0.element.terms.map { $0.score(q) }.max() ?? 0) }
            .filter { $0.2 >= (loose ? 300 : 750) }.sorted { ($1.2, $0.0) < ($0.2, $1.0) }.map(\.1)
    }

    /// 맞는 것이 적을 때 끝에 붙는 두 줄.
    func fallback(_ raw: String) -> [Place] {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count > 1 else { return [] }
        var all: [Place] = []
        if let u = Self.site(s) { all.append(Self.make("site", u.host() ?? s, "globe", note: "기본 브라우저", state: "사이트 열기") { NSWorkspace.shared.open(u) }) }
        all.append(Self.make("web", "\"\(s)\" 웹에서 찾기", "magnifyingglass", note: "Google · 기본 브라우저", state: "웹") {
            var u = URLComponents(string: "https://www.google.com/search")!
            u.queryItems = [URLQueryItem(name: "q", value: s)]
            // + 는 빈칸으로 읽히므로 따로 바꾼다.
            u.percentEncodedQuery = u.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            u.url.map { _ = NSWorkspace.shared.open($0) }
        })
        all.append(Self.make("run", "\(s)", "terminal", note: "tuk 의 터미널에서 바로 돌립니다", state: "터미널에서 돌리기", stays: true) { [weak self] in self?.onShell(s) })
        return all
    }
    /// "github.com/x" 처럼 주소로 보이는 것.
    static func site(_ s: String) -> URL? {
        guard !s.contains(where: \.isWhitespace) else { return nil }
        if s.hasPrefix("http://") || s.hasPrefix("https://") { return URL(string: s).flatMap { $0.host() == nil ? nil : $0 } }
        let host = s.prefix { $0 != "/" }.split(separator: ".", omittingEmptySubsequences: false)
        guard host.count >= 2, host.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }),
              let last = host.last, last.count >= 2, last.allSatisfy(\.isLetter), !["app", "swift", "md", "txt", "sh", "py", "js", "ts", "json", "png", "jpg", "pdf", "zip"].contains(last.lowercased()) else { return nil }
        return URL(string: "https://" + s)
    }

    // MARK: 고른 것에 할 수 있는 동작

    func actions(app: AppEntry, windows: Bool, quit: @escaping () -> Void, open: @escaping () -> Void) -> [Place] {
        let make = Self.make, running = app.pid.flatMap { NSRunningApplication(processIdentifier: $0) }
        var all = [make("a.open", app.running ? "앞으로 가져오기" : "열기", "arrow.up.forward.app", [], app.name, "", false, open)]
        if windows, app.running { all.append(make("a.windows", "이 앱의 창 보기", "macwindow.on.rectangle", ["windows"], app.name, "→", true) { [weak self] in self?.onShow(.windows) }) }
        if let running {
            all.append(make("a.hide", "숨기기", "eye.slash", ["hide"], app.name, "", false) { running.hide() })
            all.append(make("a.others", "다른 앱 모두 숨기기", "eye.slash.circle", ["hide others"], app.name, "", false) {
                for a in NSWorkspace.shared.runningApplications where a.activationPolicy == .regular && a.processIdentifier != running.processIdentifier { a.hide() }
                running.unhide(); open()
            })
        }
        all.append(make("a.finder", "Finder 에서 보기", "folder", ["reveal", "show in finder"], app.name, "", false) { NSWorkspace.shared.activateFileViewerSelecting([app.url]) })
        all.append(make("a.path", "경로 복사", "link", ["copy path"], app.url.path, "", false) { [weak self] in self?.clipboard?.put(app.url.path) })
        if app.running, app.id != "com.apple.finder" { all.append(make("a.quit", "종료", "xmark.circle", ["quit"], app.name, "⌘Q", true, quit)) }
        return all
    }

    func actions(clip: Clip, text: String, paste: Bool, copy: @escaping (Bool) -> Void, delete: @escaping () -> Void) -> [Place] {
        let make = Self.make, what = clip.preview.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var all: [Place] = []
        if paste { all.append(make("c.paste", "붙여넣기", "arrow.right.doc.on.clipboard", ["paste"], what, "↩", false) { copy(true) }) }
        all.append(make("c.copy", "복사만", "doc.on.doc", ["copy"], what, "⌥↩", false) { copy(false) })
        func change(_ id: String, _ title: String, _ symbol: String, _ to: String) {
            if !to.isEmpty, to != text { all.append(make(id, title, symbol, [], String(to.prefix(120)).split(whereSeparator: \.isWhitespace).joined(separator: " "), "", false) { [weak self] in self?.clipboard?.put(to) }) }
        }
        switch clip.kind {
        case .text:
            if case .link = Glance(text), let u = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                all.append(make("c.link", "브라우저에서 열기", "globe", ["open link"], u.absoluteString, "", false) { NSWorkspace.shared.open(u) })
            }
            change("c.line", "한 줄로 복사", "text.alignleft", text.split(whereSeparator: \.isWhitespace).joined(separator: " "))
            change("c.upper", "대문자로 복사", "textformat.size.larger", text.uppercased())
            change("c.lower", "소문자로 복사", "textformat.size.smaller", text.lowercased())
            change("c.json", "JSON 펼쳐 복사", "curlybraces", Self.json(text) ?? "")
        case .files:
            let urls = text.split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
            all.append(make("c.open", "파일 열기", "doc", ["open"], what, "", false) { urls.forEach { NSWorkspace.shared.open($0) } })
            all.append(make("c.finder", "Finder 에서 보기", "folder", ["reveal"], what, "", false) { NSWorkspace.shared.activateFileViewerSelecting(urls) })
            all.append(make("c.paths", "경로 복사", "link", ["copy path"], text, "", false) { [weak self] in self?.clipboard?.put(text) })
        case .image: break
        }
        all.append(make("c.delete", "기록에서 지우기", "trash", ["delete"], what, "⌘⌫", true, delete))
        return all
    }
    private static func json(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count < 200_000, t.hasPrefix("{") || t.hasPrefix("["), let v = try? JSONSerialization.jsonObject(with: Data(t.utf8)),
              let d = try? JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted, .withoutEscapingSlashes]) else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    // MARK: 하는 일

    private static func launch(_ path: String) { NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init()) }
    private static func folder(_ d: FileManager.SearchPathDirectory) { FileManager.default.urls(for: d, in: .userDomainMask).first.map { _ = NSWorkspace.shared.open($0) } }
    /// 메뉴의 "화면 잠금" 과 같다. 공개된 길이 없어 login 의 것을 부르고, 없으면 화면 보호기를 켠다.
    private static func lock() {
        guard let l = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY), let f = dlsym(l, "SACLockScreenImmediate") else { return launch("/System/Library/CoreServices/ScreenSaverEngine.app") }
        _ = unsafeBitCast(f, to: (@convention(c) () -> Int32).self)()
    }
    /// 처음 한 번 macOS 가 System Events 를 다뤄도 되는지 묻는다. 답을 기다리는 동안 멎지 않게 따로 돌린다.
    private func script(_ source: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", source]
        p.terminationHandler = { if $0.terminationStatus != 0 { NSLog("명령 실패: %d", $0.terminationStatus) } }
        try? p.run()
    }
}
