import AppKit
import TukCore

/// 앱 안의 한 자리: battle 세션, ego 탭.
struct Place {
    let id: String
    let app: String        // 아이콘을 가져올 bundle id
    let title: String
    let note: String       // 이름 옆에 흐리게
    let state: String      // 오른쪽
    let urgent: Bool
    let terms: [Term]
    var symbol = "", help = ""   // 설정 화면의 줄과 명령
    var stays = false            // 하고 나서도 창이 남는다
    let open: () -> Void

    func matches(_ q: Query, _ raw: String) -> Bool {
        terms.contains { $0.score(q) >= 600 } || (raw.count >= 2 && note.localizedCaseInsensitiveContains(raw))
    }
}

/// 창을 열 때마다 각 앱의 CLI·AppleScript 로 읽는다. 메모리에만 두고 저장하지 않는다.
final class Places {
    var onChange: () -> Void = {}
    private var sessions: [Place] = []
    private var tabs: [Place] = []
    var all: [Place] { sessions + tabs }

    private let queue = DispatchQueue(label: "places", qos: .userInitiated, attributes: .concurrent)
    private var reading = false

    static let battle = "dev.midagedev.battle"
    static let ego = "com.citrolabs.ego.lite"

    /// TUK_ALONE: battle 도 ego 도 없는 컴퓨터인 척한다.
    private static let alone = ProcessInfo.processInfo.environment["TUK_ALONE"] != nil
    /// battle 이 깔려 있는가. 없으면 세션 탭을 두지 않는다. 창을 열 때마다 다시 본다.
    private(set) var hasBattle = !alone && appURL(battle) != nil

    func refresh() {
        guard !reading, !Self.alone else { return }
        hasBattle = Self.appURL(Self.battle) != nil
        reading = true
        let group = DispatchGroup(), has = hasBattle
        group.enter()
        queue.async {
            let tool = NSHomeDirectory() + "/Library/Application Support/battle/bin/battle"
            let found = !has ? [] : Self.run(tool, ["ls", "--json"]).map(Session.parse) ?? []
            DispatchQueue.main.async { self.sessions = found.map(Self.place); self.onChange(); group.leave() }
        }
        group.enter()
        queue.async {
            let found = self.readTabs()
            DispatchQueue.main.async { self.tabs = found; self.onChange(); group.leave() }
        }
        group.notify(queue: .main) { self.reading = false }
    }

    static func appURL(_ id: String) -> URL? {
        NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
    }

    // MARK: battle

    private static func place(_ s: Session) -> Place {
        Place(id: "battle:\(s.id)", app: battle, title: s.name,
              note: s.message.isEmpty ? (s.folder == s.name ? "" : s.folder) : s.message,
              state: s.stateText, urgent: s.state == "blocked", terms: [Term(s.name), Term(s.folder)]) {
            // 개발용 사본이 여럿 있을 수 있어, 떠 있는 battle 을 짚어 보낸다.
            guard let app = appURL(battle) else { return }
            let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
            let types = info?["CFBundleURLTypes"] as? [[String: Any]] ?? []
            let linked = types.contains { ($0["CFBundleURLSchemes"] as? [String] ?? []).contains("battle") }
            // 딥링크를 모르는 예전 battle 이면 앱만 앞으로 가져온다.
            if linked { NSWorkspace.shared.open([s.link], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) }
            else { NSWorkspace.shared.openApplication(at: app, configuration: .init()) }
        }
    }

    // MARK: ego

    private static let list = """
        function run(argv) {
          const out = [];
          for (const w of Application(argv[0]).windows()) {
            if (w.mode() === 'incognito') continue;
            const ids = w.tabs.id(), titles = w.tabs.title(), urls = w.tabs.url();
            ids.forEach((id, i) => out.push({ window: String(w.id()), id: String(id), title: titles[i] || '', url: urls[i] || '' }));
          }
          return JSON.stringify(out);
        }
        """
    private static let select = """
        function run(argv) {
          const app = Application(argv[0]);
          for (const w of app.windows()) {
            if (String(w.id()) !== argv[1]) continue;
            const i = w.tabs.id().map(String).indexOf(argv[2]);
            if (i >= 0) w.activeTabIndex = i + 1;
            w.index = 1;
          }
          app.activate();
        }
        """

    private func readTabs() -> [Place] {
        // 꺼져 있을 때 물으면 앱이 켜지므로 떠 있을 때만.
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: Self.ego).isEmpty else { return [] }
        switch Self.permission(ask: false) {
        case noErr: break
        case OSStatus(errAEEventWouldRequireUserConsent):
            return [Place(id: "ego:permission", app: Self.ego, title: "ego 탭도 여기서 찾기", note: "↩ 를 누르면 권한을 요청합니다",
                          state: "", urgent: false, terms: []) { [weak self] in
                self?.queue.async { _ = Self.permission(ask: true); DispatchQueue.main.async { self?.refresh() } }
            }]
        default: return []
        }
        struct Tab: Decodable { let window, id, title, url: String }
        guard let data = Self.run("/usr/bin/osascript", ["-l", "JavaScript", "-e", Self.list, Self.ego]),
              let found = try? JSONDecoder().decode([Tab].self, from: data) else { return [] }
        return found.map { t in
            let host = URL(string: t.url)?.host()?.replacingOccurrences(of: "www.", with: "") ?? ""
            return Place(id: "ego:\(t.id)", app: Self.ego, title: t.title.isEmpty ? t.url : t.title, note: host,
                         state: "탭", urgent: false, terms: [Term(t.title), Term(host)]) { [weak self] in
                self?.queue.async { _ = Self.run("/usr/bin/osascript", ["-l", "JavaScript", "-e", Self.select, Self.ego, t.window, t.id]) }
            }
        }
    }

    private static func permission(ask: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: ego)
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
    }

    // MARK: -

    /// 3초 안에 끝나지 않으면 그만둔다.
    private static func run(_ path: String, _ args: [String]) -> Data? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { NSLog("실행 실패: %@", error.localizedDescription); return nil }
        let stop = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: stop)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        stop.cancel()
        return p.terminationStatus == 0 ? data : nil
    }
}
