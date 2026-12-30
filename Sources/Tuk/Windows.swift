import AppKit
import ScreenCaptureKit
import TukCore

/// 열려 있는 창 하나.
struct Pane {
    let id: CGWindowID, pid: pid_t, app: String, url: URL?, title: String, size: CGSize
    let terms: [Term]
    func matches(_ q: Query, _ raw: String) -> Bool { terms.contains { $0.score(q) >= 600 } || title.localizedCaseInsensitiveContains(raw) }
}

/// 창의 목록과 미리보기. 창 탭을 보는 동안에만 일한다: 목록은 열 때 한 번, 그림은 보이는 것만 한 장씩 작게 뜨고, 닫으면 버린다.
@MainActor final class Windows {
    var onChange: () -> Void = {}, onPicture: (CGWindowID) -> Void = { _ in }
    private(set) var all: [Pane] = []
    private(set) var pictures: [CGWindowID: CGImage] = [:]
    private var tried = Set<CGWindowID>(), wanted: [Pane] = [], task: Task<Void, Never>?, sources: [CGWindowID: SCWindow]?
    private(set) var cost = (count: 0, seconds: 0.0)
    /// 시험할 때는 스스로 띄운 창만 본다. 자기 창은 권한 없이 뜰 수 있다.
    private static let alone = ProcessInfo.processInfo.environment["TUK_ALONE"] != nil

    /// 스스로 켠 사람에게만 있다. 꺼져 있으면 목록도 그림도 읽지 않는다.
    static var isOn: Bool {
        get { alone ? ProcessInfo.processInfo.environment["TUK_MODE"] == "windows" : UserDefaults.standard.bool(forKey: "windows") }
        set { if !alone { UserDefaults.standard.set(newValue, forKey: "windows") } }
    }
    static var canSee: Bool { alone || CGPreflightScreenCaptureAccess() }
    static func request() { CGRequestScreenCaptureAccess() }

    func refresh(apps: [AppEntry]) {
        let list = CGWindowListCopyWindowInfo(Self.alone ? .optionAll : [.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var known: [pid_t: (name: String, url: URL?, terms: [Term])?] = [:]
        func owner(_ pid: pid_t) -> (name: String, url: URL?, terms: [Term])? {
            if let k = known[pid] { return k }
            let a = NSRunningApplication(processIdentifier: pid)
            let found = a.flatMap { a -> (name: String, url: URL?, terms: [Term])? in
                guard a.activationPolicy == .regular, pid != getpid() else { return nil }
                let e = apps.first { $0.id == a.bundleIdentifier }, name = e?.name ?? a.localizedName ?? ""
                return (name, a.bundleURL, e?.terms ?? [Term(name)])
            }
            known[pid] = .some(found)
            return found
        }
        var here: [Pane] = [], away: [Pane] = []
        for w in list {
            guard Self.alone || w[kCGWindowLayer as String] as? Int == 0, let id = w[kCGWindowNumber as String] as? CGWindowID, let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  (w[kCGWindowAlpha as String] as? Double ?? 0) > 0,
                  let b = w[kCGWindowBounds as String], let r = CGRect(dictionaryRepresentation: b as! CFDictionary), r.width > 120, r.height > 80 else { continue }
            let title = w[kCGWindowName as String] as? String ?? ""
            if Self.alone {
                let parts = title.components(separatedBy: " — ")
                guard pid == getpid(), parts.count == 2 else { continue }
                let e = apps.first { $0.url.deletingPathExtension().lastPathComponent == parts[0] }
                here.append(Pane(id: id, pid: pid, app: e?.name ?? parts[0], url: e?.url, title: parts[1], size: r.size, terms: e?.terms ?? [Term(parts[0])]))
                continue
            }
            guard let o = owner(pid) else { continue }
            let pane = Pane(id: id, pid: pid, app: o.name, url: o.url, title: title, size: r.size, terms: o.terms)
            if w[kCGWindowIsOnscreen as String] as? Bool == true { here.append(pane) }
            // 최소화했거나 다른 데스크탑에 있는 창. 앱이 숨겨 둔 빈 창과는 제목과 자리로 가른다.
            else if !title.isEmpty, Self.hasSpace(id) { away.append(pane) }
        }
        // 지금 쓰던 창은 앞쪽 창들의 끝으로 보낸다. 앱 목록처럼 ↩ 만 누르면 바로 앞에 쓰던 창으로 간다.
        if here.count > 1 { here.append(here.removeFirst()) }
        all = here + away
        sources = nil
    }

    private static let space: ((CGWindowID) -> Bool)? = {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let a = dlsym(lib, "CGSMainConnectionID"), let b = dlsym(lib, "CGSCopySpacesForWindows") else { return nil }
        let me = unsafeBitCast(a, to: (@convention(c) () -> Int32).self)()
        let ask = unsafeBitCast(b, to: (@convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?).self)
        return { (ask(me, 7, [$0] as CFArray)?.takeRetainedValue()).map { CFArrayGetCount($0) > 0 } ?? false }
    }()
    private static func hasSpace(_ id: CGWindowID) -> Bool { space?(id) ?? false }

    func search(_ raw: String) -> [Pane] {
        let raw = raw.trimmingCharacters(in: .whitespaces), q = Query(raw)
        return q.isEmpty ? all : all.filter { $0.matches(q, raw) }
    }

    /// 이 창들의 그림을 앞에서부터 뜬다. 이미 뜬 것은 다시 뜨지 않는다.
    func look(_ panes: [Pane]) {
        guard Self.canSee else { return }
        wanted = panes.filter { !tried.contains($0.id) }
        guard task == nil, !wanted.isEmpty else { return }
        task = Task { [weak self] in
            await self?.work()
            if !Task.isCancelled { self?.task = nil }
        }
    }
    private func work() async {
        if sources == nil {
            let content: SCShareableContent
            do { content = Self.alone ? try await SCShareableContent.currentProcess : try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false) }
            catch { return NSLog("창 목록 실패: %@", error.localizedDescription) }
            guard !Task.isCancelled else { return }
            sources = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
        }
        while !Task.isCancelled, let pane = wanted.first {
            wanted.removeFirst()
            tried.insert(pane.id)
            guard let source = sources?[pane.id] else { if Self.alone { print("없는 창", pane.title, sources?.count ?? -1) }; continue }
            let k = min(560 / pane.size.width, 400 / pane.size.height, 2), how = SCStreamConfiguration()
            (how.width, how.height) = (Int(pane.size.width * k), Int(pane.size.height * k))
            how.showsCursor = false
            how.ignoreShadowsSingleWindow = true
            let t = CACurrentMediaTime()
            var image: CGImage?
            do { image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: source), configuration: how) }
            catch { NSLog("창 그림 실패: %@", error.localizedDescription) }   // 그새 닫힌 창
            guard !Task.isCancelled else { return }
            if let image { pictures[pane.id] = image; cost.count += 1; cost.seconds += CACurrentMediaTime() - t; onPicture(pane.id) }
        }
    }

    /// 창이 닫혔다. 남의 화면을 찍은 그림은 남기지 않는다.
    func forget() {
        task?.cancel()
        (task, sources, all, pictures, tried, wanted) = (nil, nil, [], [:], [], [])
    }

    // MARK: 꺼내기

    private nonisolated static let number: (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError)? = {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow").map { unsafeBitCast($0, to: (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError).self) }
    }()

    /// 그 창을 맨 앞으로. 손쉬운 사용 권한이 없으면 앱까지만 앞으로 온다.
    static func open(_ p: Pane) {
        DispatchQueue.global(qos: .userInteractive).async {
            raise(p)
            guard let url = p.url else { return }
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
                if let error { NSLog("창 꺼내기 실패: %@", error.localizedDescription) } else { raise(p) }
            }
        }
    }
    private nonisolated static func raise(_ p: Pane) {
        guard AXIsProcessTrusted() else { return }
        let app = AXUIElementCreateApplication(p.pid)
        AXUIElementSetMessagingTimeout(app, 0.5)   // 멎은 앱을 오래 기다리지 않는다
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success, let windows = value as? [AXUIElement] else { return }
        func title(_ w: AXUIElement) -> String? { var t: CFTypeRef?; AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &t); return t as? String }
        let found = windows.first { var n: CGWindowID = 0; return number?($0, &n) == .success && n == p.id } ?? windows.first { !p.title.isEmpty && title($0) == p.title }
        guard let found else { return }
        var small: CFTypeRef?
        if AXUIElementCopyAttributeValue(found, kAXMinimizedAttribute as CFString, &small) == .success, small as? Bool == true { AXUIElementSetAttributeValue(found, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        AXUIElementSetAttributeValue(found, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(found, kAXRaiseAction as CFString)
    }
}
