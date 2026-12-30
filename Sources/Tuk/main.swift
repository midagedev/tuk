import AppKit
import Carbon.HIToolbox
import TukCore
import ServiceManagement

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var controller: PanelController!
    private var clipboard: Clipboard!
    private var statusItem: NSStatusItem!
    private var hotKeys: [HotKey] = []
    private var failedKeys: [String] = []
    private let apps = Apps()
    private let places = Places()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 시험할 때는 실제 클립보드와 기록을 건드리지 않도록 둘 다 바꿀 수 있다.
        let env = ProcessInfo.processInfo.environment
        let directory = env["TUK_DATA"].map { URL(fileURLWithPath: $0) }
            ?? URL.applicationSupportDirectory.appending(path: "dev.midagedev.tuk")
        let board = env["TUK_PASTEBOARD"].map { NSPasteboard(name: .init($0)) } ?? .general
        do { clipboard = Clipboard(store: try ClipStore(directory: directory), board: board) }
        catch {
            if env["TUK_SHOT"] != nil { print(error); exit(1) }   // 시험 중에는 화면에 경고를 띄우지 않는다
            let alert = NSAlert(error: error)
            alert.messageText = "클립보드 기록을 열지 못했습니다"
            alert.runModal()
            return NSApp.terminate(nil)
        }
        controller = PanelController(apps: apps, places: places, clipboard: clipboard)
        apps.refresh()
        places.refresh()
        apps.watchActivations()
        apps.watchUsage(every: env["TUK_SHOT"] == nil || env["TUK_HOLD"] != nil ? 3 : 0.1)
        apps.watchVitals(every: env["TUK_SHOT"] == nil || env["TUK_HOLD"] != nil ? 2 : 0.1)
        // 창을 띄우지 않고 모양과 한글 조합만 확인한다. 쓰는 사람의 입력을 가로채지 않는다.
        if let shot = env["TUK_SHOT"] {
            let query = env["TUK_QUERY"] ?? ""
            // 타이머여야 기다리는 동안에도 셸의 출력이 들어온다.
            Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { _ in MainActor.assumeIsolated {
                self.controller.show(["clips": .clips, "places": .places, "terminal": .terminal][env["TUK_MODE"] ?? ""] ?? .apps, query: query, onScreen: false)
                if let text = env["TUK_TYPE"] {
                    RunLoop.main.run(until: Date().addingTimeInterval(env["TUK_SHELL"] == nil ? 5 : 0.5))
                    self.controller.type(text)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.7))
                }
                if let words = env["TUK_SAY"] { self.controller.react(words) }
                let start = Date()
                for _ in 0..<20 { _ = self.apps.search(query) }
                print(String(format: "앱 찾기 %.2f ms", Date().timeIntervalSince(start) * 50))
                if env["TUK_MODE"] == "terminal" { print("화면:", self.controller.terminalText.debugDescription) }
                do { try self.controller.snapshot(to: shot) } catch { print(error) }
                print("한글 조합 유지:", self.controller.composes(["ㄸ", "떠", "떻"]))
                NSApp.terminate(nil)
            } }
            return
        }
        clipboard.start()
        registerKeys()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Look.statusIcon()
        statusItem.menu = NSMenu()
        statusItem.menu?.delegate = self

        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--show"), i + 1 < args.count {
            let query = i + 2 < args.count ? args[i + 2] : ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.controller.show(args[i + 1] == "clips" ? .clips : .apps, query: query)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        controller.show(.apps)
        return false
    }

    private func registerKeys() {
        let keys: [(String, Int, Int, Mode)] = [
            ("⌘Space", kVK_Space, cmdKey, .apps),
            ("⌥V", kVK_ANSI_V, optionKey, .clips),
        ]
        for (label, key, modifiers, mode) in keys {
            if let k = HotKey(key: key, modifiers: modifiers, action: { [weak self] in self?.controller.toggle(mode) }) { hotKeys.append(k) }
            else { failedKeys.append(label); NSLog("단축키 등록 실패: %@", label) }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, on: Bool = false) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
        }
        if !failedKeys.isEmpty { add("단축키를 등록하지 못함: \(failedKeys.joined(separator: ", "))", nil) }
        add("앱 열기  ⌘Space", #selector(showApps))
        add("클립보드  ⌥V", #selector(showClips))
        menu.addItem(.separator())
        if !Clipboard.canPaste { add("자동 붙여넣기 권한 요청…", #selector(requestPaste)) }
        add("로그인할 때 시작", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        add("클립보드 기록 모두 지우기…", #selector(clearHistory))
        menu.addItem(.separator())
        add("종료", #selector(quit))
    }

    @objc private func showApps() { controller.show(.apps) }
    @objc private func showClips() { controller.show(.clips) }
    @objc private func requestPaste() { Clipboard.requestPaste() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error: error).runModal() }
    }
    @objc private func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "클립보드 기록을 모두 지울까요?"
        alert.informativeText = "되돌릴 수 없습니다."
        alert.addButton(withTitle: "지우기").hasDestructiveAction = true
        alert.addButton(withTitle: "취소")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do { try clipboard.store.deleteAll() } catch { NSAlert(error: error).runModal() }
    }
}

let delegate = MainActor.assumeIsolated { AppDelegate() }
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
