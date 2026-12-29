import Foundation

/// battle 세션 하나. `battle ls --json` 의 한 줄에서 필요한 것만 읽는다.
public struct Session: Equatable {
    public let id: Int
    public let name: String
    public let folder: String
    public let message: String
    public let state: String

    /// 사람을 기다리는 것부터.
    public var order: Int { state == "blocked" ? 0 : state == "done" ? 1 : 2 }
    public var stateText: String {
        ["blocked": "묻는 중", "done": "끝남", "working": "작업 중", "idle": "쉬는 중"][state] ?? state
    }
    public var link: URL { URL(string: "battle://session/\(id)")! }

    public static func parse(_ data: Data) -> [Session] {
        struct Line: Decodable {
            struct Status: Decodable { let state: String?; let message: String?; let blocked_kind: String? }
            struct Exit: Decodable { init(from decoder: Decoder) {} }   // 모양은 상관없고 있는지만 본다
            let id: String; let label: String?; let cwd: String?; let exit: Exit?; let status: Status?
        }
        return data.split(separator: UInt8(ascii: "\n")).compactMap { raw -> Session? in
            guard let l = try? JSONDecoder().decode(Line.self, from: Data(raw)), l.exit == nil, let id = Int(l.id) else { return nil }
            let folder = ((l.cwd ?? "") as NSString).lastPathComponent
            return Session(id: id, name: l.label.flatMap { $0.isEmpty ? nil : $0 } ?? folder, folder: folder,
                           message: l.status?.message ?? "",
                           state: l.status?.blocked_kind != nil ? "blocked" : l.status?.state ?? "")
        }.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }
}
