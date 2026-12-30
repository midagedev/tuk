import AppKit
import TukCore

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var controller: PanelController!
    private var clipboard: Clipboard!
    private var statusItem: NSStatusItem!
    private let setup = Setup()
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
        controller = PanelController(apps: apps, places: places, clipboard: clipboard, setup: setup)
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
                if env["TUK_MODE"] == "windows" { self.controller.pretend() }
                self.controller.show(["setup": .setup, "clips": .clips, "places": .places, "terminal": .terminal, "windows": .windows][env["TUK_MODE"] ?? ""] ?? .apps, query: query, onScreen: false)
                if let text = env["TUK_TYPE"] {
                    RunLoop.main.run(until: Date().addingTimeInterval(env["TUK_SHELL"] == nil ? 5 : 0.5))
                    // | 로 나누면 사이를 두고 친다. ⌃C 처럼 도는 중에 눌러야 하는 것을 볼 때 쓴다.
                    for part in text.components(separatedBy: "|") { self.controller.type(part); RunLoop.main.run(until: Date().addingTimeInterval(0.7)) }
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
        setup.register()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Look.statusIcon()
        statusItem.menu = NSMenu()
        statusItem.menu?.delegate = self

        // 창도 Dock 아이콘도 없는 앱이라, 처음 켰을 때 한 번은 스스로 안내한다.
        let store = UserDefaults.standard, met = store.bool(forKey: "met") || store.object(forKey: "picked") != nil
        store.set(true, forKey: "met")
        if !met { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.controller.show(.setup); self.controller.react("tuk 이 켜졌습니다. \(self.setup.openKey.label) 로 언제든 엽니다", for: 10) } }

        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--show"), i + 1 < args.count {
            let query = i + 2 < args.count ? args[i + 2] : ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.controller.show(["clips": .clips, "setup": .setup][args[i + 1]] ?? .apps, query: query)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        controller.show(.apps)
        return false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, on: Bool = false) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
        }
        if !setup.failed.isEmpty { add("단축키를 등록하지 못함: \(setup.failed.joined(separator: ", "))", nil) }
        add("앱 열기  \(setup.openKey.label)", #selector(showApps))
        add("클립보드  \(setup.clipsKey.label)", #selector(showClips))
        menu.addItem(.separator())
        add("설정…", #selector(showSetup))
        add("클립보드 기록 모두 지우기…", #selector(clearHistory))
        menu.addItem(.separator())
        add("종료", #selector(quit))
    }

    @objc private func showApps() { controller.show(.apps) }
    @objc private func showClips() { controller.show(.clips) }
    @objc private func showSetup() { controller.show(.setup) }
    @objc private func quit() { NSApp.terminate(nil) }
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
