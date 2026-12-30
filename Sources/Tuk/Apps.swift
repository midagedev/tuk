import AppKit
import TukCore

struct AppEntry {
    let id: String      // bundle id. 없으면 경로.
    var url: URL
    let name: String
    let terms: [Term]
    var pid: pid_t?     // 떠 있으면
    var running: Bool { pid != nil }
}

/// 설치된 앱 목록과 사용 기록. Spotlight 색인을 쓰지 않고 폴더를 직접 읽는다.
final class Apps {
    private(set) var all: [AppEntry] = []
    var onChange: () -> Void = {}
    var onQuit: (String) -> Void = { _ in }
    private var used = UserDefaults.standard.dictionary(forKey: "used") as? [String: Double] ?? [:]
    private var picked = UserDefaults.standard.dictionary(forKey: "picked") as? [String: String] ?? [:]
    private var extra: [String: AppEntry] = [:]
    private let queue = DispatchQueue(label: "apps", qos: .userInitiated)

    // MARK: 사용량
    private(set) var usage: [pid_t: Usage] = [:]
    var onUsage: () -> Void = {}
    private var usageTimer: DispatchSourceTimer?, vitalsTimer: DispatchSourceTimer?
    /// 이 컴퓨터의 최근 예순 번. 맨 뒤가 지금이다.
    private(set) var vitals: [Vitals] = []
    static let vitalsLength = 60
    var onVitals: () -> Void = {}

    /// 닫혀 있을 때는 10초에 한 번만 재고, 열면 바로 재며 원래 빠르기로 돌아간다.
    func pace(open: Bool) {
        guard open != isOpen, ProcessInfo.processInfo.environment["TUK_SHOT"] == nil else { return }
        isOpen = open
        for (timer, seconds) in [(vitalsTimer, 2.0), (usageTimer, 3.0)] {
            timer?.schedule(deadline: open ? .now() : .now() + 10, repeating: open ? seconds : 10, leeway: .milliseconds(open ? Int(seconds * 100) : 2000))
        }
    }
    private var isOpen = true

    func watchVitals(every seconds: Double = 2) {
        let sampler = VitalsSampler()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "vitals", qos: .utility))
        timer.schedule(deadline: .now(), repeating: seconds, leeway: .milliseconds(Int(seconds * 100)))
        var first = true
        timer.setEventHandler { [weak self] in
            let v = sampler.sample()
            if first { first = false; return }   // 첫 값은 견줄 앞의 값이 없다
            DispatchQueue.main.async {
                guard let self else { return }
                self.vitals = (self.vitals + [v]).suffix(Self.vitalsLength)
                self.onVitals()
            }
        }
        timer.resume()
        vitalsTimer = timer
    }

    /// 추이를 바로 보여 줄 수 있게 창이 닫혀 있어도 천천히 잰다.
    func watchUsage(every seconds: Double = 3) {
        let sampler = UsageSampler()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "usage", qos: .utility))
        timer.schedule(deadline: .now(), repeating: seconds, leeway: .milliseconds(Int(seconds * 100)))
        timer.setEventHandler { [weak self] in
            let usage = sampler.sample()
            DispatchQueue.main.async { self?.usage = usage; self?.onUsage() }
        }
        timer.resume()
        usageTimer = timer
    }

    /// 최근 다섯 번 내내 코어 하나 반 넘게 쓰는 앱 가운데 가장 바쁜 것.
    func busiest() -> (name: String, cpu: Double)? {
        usage.compactMap { pid, u -> (name: String, cpu: Double)? in
            let recent = u.cpu.suffix(5)
            guard recent.count == 5, let low = recent.min(), low > 150,
                  let name = NSRunningApplication(processIdentifier: pid)?.localizedName else { return nil }
            return (name, recent.last ?? low)
        }.max { $0.cpu < $1.cpu }
    }

    var load: Load {
        Load(cpu: vitals.last?.cpu ?? 0)
    }

    /// 이름에 한글이 없는 앱의 한글 별칭.
    private static let aliases: [String: String] = [
        "com.google.Chrome": "크롬", "com.apple.Safari": "사파리", "com.apple.dt.Xcode": "엑스코드", "com.apple.finder": "파인더",
        "com.microsoft.teams2": "팀즈", "com.microsoft.Outlook": "아웃룩", "com.microsoft.OneDrive": "원드라이브", "com.microsoft.Word": "워드",
        "com.microsoft.Excel": "엑셀", "com.microsoft.Powerpoint": "파워포인트", "com.microsoft.onenote.mac": "원노트", "com.microsoft.edgemac": "엣지",
        "com.microsoft.VSCode": "브이에스코드", "com.todesktop.230313mzl4w4u92": "커서", "com.bitwarden.desktop": "비트워든", "com.1password.1password": "원패스워드",
        "com.googlecode.iterm2": "아이텀", "com.mitchellh.ghostty": "고스티", "dev.warp.Warp-Stable": "워프", "com.github.wez.wezterm": "웨즈텀",
        "com.anthropic.claudefordesktop": "클로드", "com.openai.chat": "챗지피티", "com.tinyspeck.slackmacgap": "슬랙", "notion.id": "노션", "md.obsidian": "옵시디언",
        "com.linear": "리니어", "com.figma.Desktop": "피그마", "com.bohemiancoding.sketch3": "스케치", "com.hnc.Discord": "디스코드", "us.zoom.xos": "줌",
        "com.spotify.client": "스포티파이", "ru.keepcoder.Telegram": "텔레그램", "net.whatsapp.WhatsApp": "왓츠앱", "jp.naver.line.mac": "라인",
        "org.mozilla.firefox": "파이어폭스", "company.thebrowser.Browser": "아크", "com.brave.Browser": "브레이브", "com.naver.Whale": "웨일",
        "com.docker.docker": "도커", "com.postmanlabs.mac": "포스트맨", "com.github.GitHubClient": "깃허브", "com.jetbrains.intellij": "인텔리제이", "com.jetbrains.intellij.ce": "인텔리제이",
        "com.jetbrains.WebStorm": "웹스톰", "com.jetbrains.pycharm": "파이참", "com.jetbrains.datagrip": "데이터그립", "com.google.android.studio": "안드로이드 스튜디오",
        "com.adobe.Photoshop": "포토샵", "com.adobe.illustrator": "일러스트레이터", "com.adobe.PremierePro": "프리미어", "org.blenderfoundation.blender": "블렌더",
        "com.unity3d.unityhub": "유니티", "org.videolan.vlc": "브이엘씨", "com.colliderli.iina": "이나", "com.valvesoftware.steam": "스팀", "dev.midagedev.battle": "배틀",
        "com.citrolabs.ego.lite": "이고", "io.tailscale.ipn.macsys": "테일스케일",
    ]

    func refresh() {
        queue.async {
            let found = Self.scan()
            DispatchQueue.main.async {
                guard found.map(\.url) != self.all.map(\.url) else { return }
                self.all = found
                self.onChange()
            }
        }
    }

    private static func scan() -> [AppEntry] {
        let fm = FileManager.default
        let roots = ["/Applications", "/System/Applications", "/System/Cryptexes/App/System/Applications",
                     NSHomeDirectory() + "/Applications"]
        var urls = [URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")]
        func walk(_ dir: URL, _ depth: Int) {
            for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] {
                if u.pathExtension == "app" { urls.append(u) }
                else if depth > 0 && u.hasDirectoryPath { walk(u, depth - 1) }
            }
        }
        roots.forEach { walk(URL(fileURLWithPath: $0), 1) }

        var seen = Set<String>()
        // Safari 처럼 두 경로로 보이는 앱은 하나만.
        return urls.map(entry).filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func entry(_ url: URL) -> AppEntry {
        let bundleID = Bundle(url: url)?.bundleIdentifier
        var name = FileManager.default.displayName(atPath: url.path)
        if name.hasSuffix(".app") { name.removeLast(4) }
        let file = url.deletingPathExtension().lastPathComponent
        let names = [name, file, bundleID.flatMap { aliases[$0] }].compactMap { $0 }
        return AppEntry(id: bundleID ?? url.path, url: url, name: name, terms: Set(names).map(Term.init))
    }

    // MARK: 떠 있는 앱

    /// 앱이 앞으로 나올 때마다 시각을 적어 최근에 쓴 순서를 안다. 권한은 필요 없다.
    func watchActivations() {
        // 켜기 전의 순서는 화면에 쌓인 창 순서로 짐작한다.
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let pids = windows.filter { $0[kCGWindowLayer as String] as? Int == 0 }.compactMap { $0[kCGWindowOwnerPID as String] as? pid_t }
        let now = Date().timeIntervalSince1970
        var seeded = Set<String>()
        for pid in pids {
            guard let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular,
                  let id = Self.id(app), seeded.insert(id).inserted else { continue }
            used[id] = now - Double(seeded.count)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.activationPolicy == .regular, let id = Self.id(app) else { return }
            self.used[id] = Date().timeIntervalSince1970
            UserDefaults.standard.set(self.used, forKey: "used")
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.activationPolicy == .regular || app.isTerminated else { return }
            self?.onQuit(Self.id(app) ?? "")
        }
    }

    /// 저장할 것이 있으면 앱이 물어볼 수 있게 정상 종료를 요청한다.
    func quit(_ app: AppEntry) -> Bool {
        guard let pid = app.pid, app.id != "com.apple.finder" else { return false }
        return NSRunningApplication(processIdentifier: pid)?.terminate() ?? false
    }

    private static func id(_ app: NSRunningApplication) -> String? { app.bundleIdentifier ?? app.bundleURL?.path }

    /// 설치된 앱에 지금 떠 있는 앱을 겹친다. 다른 폴더에서 실행한 앱도 들어간다.
    private func current() -> [AppEntry] {
        var out = all
        var index = Dictionary(uniqueKeysWithValues: all.enumerated().map { ($1.id, $0) })
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            // 이미 끝났는데 macOS 의 목록에만 남은 앱이 있다. 프로세스가 정말 있는지 본다.
            if kill(app.processIdentifier, 0) != 0 && errno == ESRCH { continue }
            guard let id = Self.id(app), let url = app.bundleURL else { continue }
            if let i = index[id] {
                out[i].pid = app.processIdentifier
                out[i].url = url
            } else {
                var e = extra[id] ?? Self.entry(url)
                extra[id] = e
                e.pid = app.processIdentifier
                index[id] = out.count
                out.append(e)
            }
        }
        return out
    }

    /// TUK_APPS: 소개 그림을 찍을 때 보일 앱만 정한다. 쉼표로 나눈 파일 이름.
    private static let only = ProcessInfo.processInfo.environment["TUK_APPS"].map { Set($0.components(separatedBy: ",")) }

    func search(_ raw: String) -> [AppEntry] {
        let q = Query(raw)
        let front = NSWorkspace.shared.frontmostApplication.flatMap(Self.id)
        let ranked: [(AppEntry, Rank)] = current().compactMap { app in
            if let only = Self.only, !only.contains(app.url.deletingPathExtension().lastPathComponent) { return nil }
            let match = q.isEmpty ? 0 : app.terms.map { $0.score(q) }.max() ?? 0
            if !q.isEmpty && match == 0 { return nil }
            return (app, Rank(match: match, running: app.running, current: app.id == front,
                              used: used[app.id] ?? 0, picked: !q.isEmpty && picked[q.id] == app.id))
        }
        return ranked.sorted { q.isEmpty ? Rank.idle($0.1, $1.1) : Rank.typed($0.1, $1.1) }.map(\.0)
    }

    func open(_ app: AppEntry, query: String) {
        let q = Query(query)
        if !q.isEmpty {
            picked[q.id] = app.id
            UserDefaults.standard.set(picked, forKey: "picked")
        }
        // 떠 있는 앱이면 앞으로 가져오고, 닫힌 창은 다시 열린다.
        NSWorkspace.shared.openApplication(at: app.url, configuration: .init()) { _, error in
            if let error { NSLog("앱 열기 실패: %@", error.localizedDescription) }
        }
    }
}
