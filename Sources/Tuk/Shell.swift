import AppKit
import Yeoul

/// 터미널 하나. 처음 열 때 셸을 시작하고, 창을 닫아도 계속 돈다. tuk 을 끝내면 함께 끝난다.
@MainActor final class Shell {
    /// 여백까지 포함한 칸. 보이지 않고 입력만 받는다. 보이는 것은 `paint` 로 그려 `Beam` 이 비춘다.
    let box = NSView()
    /// 화면이 바뀌었거나 곧 바뀐다.
    var onStir: () -> Void = {}
    private static let theme: Theme = { var t = Theme(); t.foreground = 0xFFDCA8; t.background = 0x120803; t.cursor = 0xFFF0D0; t.selection = 0x8A3A0C; return t }()
    private(set) var view: TerminalView?
    private var copy: NSBitmapImageRep?
    private(set) var title = ""
    private var pid: pid_t = 0
    /// 지금 폴더와 앞에서 도는 명령. 도는 것이 없으면 nil.
    var state: (folder: String, command: String?) {
        guard view != nil, pid > 0 else { return ("", nil) }
        var paths = proc_vnodepathinfo(), info = proc_bsdinfo()
        let a = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &paths, Int32(MemoryLayout<proc_vnodepathinfo>.size))
        let folder = a <= 0 ? "" : withUnsafeBytes(of: &paths.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0, info.e_tpgid > 0, info.e_tpgid != info.pbi_pgid else { return (folder, nil) }
        var name = [CChar](repeating: 0, count: 256)
        return (folder, proc_name(pid_t(info.e_tpgid), &name, 256) > 0 ? String(cString: name) : nil)
    }
    var onTitle: () -> Void = {}
    var onEnd: () -> Void = {}

    init() {
        box.alphaValue = 0
        box.isHidden = true
    }

    /// 지금 보이는 터미널을 `r` 안에 그린다.
    func paint(_ c: CGContext, _ r: CGRect) {
        let t = Self.theme.background
        c.setFillColor(Look.rgb(Int(t)).cgColor)
        c.fill(r)
        guard let view, box.bounds.width > 0 else { return }
        if copy?.size != view.bounds.size { copy = view.bitmapImageRepForCachingDisplay(in: view.bounds) }
        guard let copy else { return }
        view.cacheDisplay(in: view.bounds, to: copy)   // yeoul 은 AppKit 이 그리게 할 때만 줄을 채운다
        let k = r.width / box.bounds.width
        copy.draw(in: NSRect(x: r.minX + view.frame.minX * k, y: r.minY + (box.bounds.height - view.frame.maxY) * k, width: view.frame.width * k, height: view.frame.height * k),
                  from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
    }

    func start() {
        guard view == nil else { return }
        let v = TerminalView(frame: box.bounds.insetBy(dx: 10, dy: 8), font: Self.font, theme: Self.theme)
        v.autoresizingMask = [.width, .height]
        do {
            let process = try LocalProcess(Self.command())
            v.connect(process)
            pid = process.pid
            process.onOutput = { [weak self, weak v] in v?.write($0); self?.onStir() }
            // 셸이 끝나면(exit, ⌃D) 다음에 열 때 새로 시작한다.
            process.onExit = { [weak self, weak v] _ in
                guard let self, let v, self.view === v else { return }
                v.removeFromSuperview()
                self.view = nil
                self.title = ""
                self.pid = 0
                self.onEnd()
            }
        } catch { v.write("셸을 시작하지 못했습니다: \(error)\r\n") }
        v.onTitleChange = { [weak self] in self?.title = $0; self?.onTitle() }
        v.onLink = { if let u = URL(string: $0), ["http", "https"].contains(u.scheme) { NSWorkspace.shared.open(u) } }
        box.clipsToBounds = true
        v.clipsToBounds = true
        box.addSubview(v)
        view = v
    }

    /// battle·Ghostty 에서 쓰는 글꼴. 없으면 시스템 것.
    private static var font: NSFont {
        guard let base = NSFont(name: "IntelOneMono-Regular", size: 13) else { return .monospacedSystemFont(ofSize: 13, weight: .regular) }
        let korean = NSFontDescriptor(fontAttributes: [.family: "D2Coding"])
        return NSFont(descriptor: base.fontDescriptor.addingAttributes([.cascadeList: [korean]]), size: 13) ?? base
    }

    /// 로그인 셸. tuk 을 어디서 켰든 그쪽 환경 변수(다른 세션의 표시, 토큰)가 섞이지 않게 `env -i` 로 시작한다.
    private static func command() -> [String] {
        let now = ProcessInfo.processInfo.environment
        let shell = getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_shell) } ?? "/bin/zsh"
        var keep = ["HOME": NSHomeDirectory(), "USER": NSUserName(), "LOGNAME": NSUserName(), "SHELL": shell,
                    "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "TERM": "xterm-256color", "COLORTERM": "truecolor",
                    "LANG": "\(Locale.current.language.languageCode?.identifier == "ko" ? "ko_KR" : "en_US").UTF-8", "TERM_PROGRAM": "tuk"]
        for name in ["TMPDIR", "SSH_AUTH_SOCK"] { keep[name] = now[name] }
        // 시험: 사용자의 셸 설정과 기록을 건드리지 않는다.
        let program = now["TUK_SHELL"] == "plain" ? ["/bin/zsh", "-f"] : [shell, "-l"]
        // 이 macOS 에서는 yeoul 이 넘겨준 터미널이 셸의 제어 터미널이 되지 않아 ⌃C 가 듣지 않는다. 세션의 첫 프로세스가 스스로 다시 열면 된다.
        let own = "t=$(/usr/bin/tty) && exec 0<>\"$t\" 1>&0 2>&0; exec \"$@\""
        return ["/bin/sh", "-c", own, "sh", "/usr/bin/env", "-i"] + keep.map { "\($0)=\($1)" } + program
    }
}
