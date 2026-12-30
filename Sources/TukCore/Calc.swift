import Foundation

/// 입력이 셈이나 단위 변환이면 답을 낸다. 아니면 nil 이라 앱 찾기로 넘어간다. 네트워크가 필요한 환율은 하지 않는다.
public struct Answer: Equatable {
    public let shown: String    // 1,408.5 kg
    public let copied: String   // 1408.5
    public let note: String     // 무엇을 셈했는지

    public static func of(_ raw: String) -> Answer? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard s.count <= 200, s.contains(where: \.isNumber) else { return nil }
        if let u = convert(s) { return u }
        // 숫자 하나는 셈이 아니다. 부호로 시작하는 것도 마찬가지.
        guard s.dropFirst().contains(where: { "+-*/×÷^%xX".contains($0) }) else { return nil }
        var p = Parser(s)
        guard let v = p.sum(), p.isDone, v.isFinite else { return nil }
        return Answer(shown: text(v, grouped: true), copied: text(v), note: s)
    }

    static func text(_ v: Double, grouped: Bool = false, digits: Int = 12) -> String {
        if v != 0, abs(v) >= 1e15 || abs(v) < 1e-6 { return String(format: "%.6g", v) }
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = grouped
        f.usesSignificantDigits = true
        f.maximumSignificantDigits = max(digits, String(Int(abs(v))).count)   // 정수 자리는 깎지 않는다
        let s = f.string(from: v as NSNumber) ?? "\(v)"
        return s == "-0" ? "0" : s
    }

    // MARK: 셈

    private struct Parser {
        private let c: [Character]
        private var i = 0, depth = 0
        init(_ s: String) { c = s.filter { !$0.isWhitespace && $0 != "," }.map { $0 } }
        var isDone: Bool { i == c.count }
        private mutating func take(_ set: String) -> Character? {
            guard i < c.count, set.contains(c[i]) else { return nil }
            i += 1
            return c[i - 1]
        }
        mutating func sum() -> Double? {
            guard var v = product() else { return nil }
            while let o = take("+-") {
                let from = i
                guard let w = product() else { return nil }
                // 계산기처럼 1000+10% 는 1100.
                let part = c[i - 1] == "%" && c[from..<i - 1].allSatisfy({ $0.isNumber || $0 == "." }) ? v * w : w
                v = o == "+" ? v + part : v - part
            }
            return v
        }
        private mutating func product() -> Double? {
            guard var v = signed() else { return nil }
            while let o = take("*/×÷xX") {
                guard let w = signed() else { return nil }
                v = o == "/" || o == "÷" ? v / w : v * w
            }
            return v
        }
        private mutating func signed() -> Double? {
            guard depth < 60 else { return nil }
            depth += 1
            defer { depth -= 1 }
            if take("-") != nil { return signed().map { -$0 } }
            guard let v = atom() else { return nil }
            return take("^") != nil ? signed().map { pow(v, $0) } : v
        }
        private mutating func atom() -> Double? {
            var v: Double?
            if take("(") != nil {
                guard depth < 60 else { return nil }
                depth += 1
                defer { depth -= 1 }
                v = sum()
                guard take(")") != nil || isDone else { return nil }   // 치는 중이면 닫는 괄호가 아직 없다
            } else {
                let from = i
                while i < c.count, c[i].isASCII, c[i].isNumber || c[i] == "." { i += 1 }
                v = Double(String(c[from..<i]))
            }
            while v != nil, take("%") != nil { v = v! / 100 }
            return v
        }
    }

    // MARK: 단위

    private static let units: [(names: [String], kind: String, size: Double, other: String)] = [
        (["mm", "밀리"], "길이", 0.001, "in"), (["cm", "센티"], "길이", 0.01, "in"), (["m", "미터"], "길이", 1, "ft"), (["km", "킬로미터"], "길이", 1000, "mi"),
        (["in", "inch", "인치"], "길이", 0.0254, "cm"), (["ft", "피트"], "길이", 0.3048, "m"), (["yd", "야드"], "길이", 0.9144, "m"), (["mi", "mile", "마일"], "길이", 1609.344, "km"),
        (["g", "그램"], "무게", 0.001, "oz"), (["kg", "킬로"], "무게", 1, "lb"), (["oz", "온스"], "무게", 0.028349523125, "g"), (["lb", "lbs", "파운드"], "무게", 0.45359237, "kg"),
        (["근"], "무게", 0.6, "kg"), (["돈"], "무게", 0.00375, "g"),
        (["평"], "넓이", 400.0 / 121, "㎡"), (["㎡", "m2", "제곱미터"], "넓이", 1, "평"),
        (["kb"], "자료", 1e3, "mb"), (["mb"], "자료", 1e6, "mib"), (["gb"], "자료", 1e9, "gib"), (["tb"], "자료", 1e12, "tib"),
        (["mib"], "자료", 1_048_576, "mb"), (["gib"], "자료", 1_073_741_824, "gb"), (["tib"], "자료", 1_099_511_627_776, "tb"),
        (["초", "sec"], "시간", 1, "분"), (["분", "min"], "시간", 60, "시간"), (["시간", "hour"], "시간", 3600, "분"), (["일", "day"], "시간", 86400, "시간"),
        (["c", "°c", "섭씨"], "온도", 1, "f"), (["f", "°f", "화씨"], "온도", 1, "c"),
    ]
    private static func unit(_ s: String) -> Int? { units.firstIndex { $0.names.contains(s) } }

    /// "72kg", "72kg lb", "10 km to mi", "34평 ㎡"
    private static func convert(_ s: String) -> Answer? {
        let low = s.lowercased().replacingOccurrences(of: ",", with: "")
        let head = low.prefix { $0.isASCII && ($0.isNumber || ".-".contains($0)) }
        guard let v = Double(head), v.isFinite else { return nil }
        var words = low.dropFirst(head.count).replacingOccurrences(of: "→", with: " ").split(separator: " ").map(String.init)
        if words.count == 3, ["to", "in", "="].contains(words[1]) { words.remove(at: 1) }
        guard (1...2).contains(words.count), let a = unit(words[0]), let b = unit(words.count == 2 ? words[1] : units[a].other), a != b, units[a].kind == units[b].kind else { return nil }
        let out: Double
        if units[a].kind == "온도" { out = units[a].names[0] == "c" ? v * 9 / 5 + 32 : (v - 32) * 5 / 9 }
        else { out = v * units[a].size / units[b].size }
        func label(_ n: String) -> String { ["c": "°C", "f": "°F", "kb": "KB", "mb": "MB", "gb": "GB", "tb": "TB", "mib": "MiB", "gib": "GiB", "tib": "TiB"][n] ?? n }
        return Answer(shown: "\(text(out, grouped: true, digits: 6)) \(label(units[b].names[0]))", copied: text(out, digits: 6), note: "\(text(v, grouped: true)) \(label(units[a].names[0]))")
    }
}

/// 복사한 글이 색이나 링크 하나뿐이면 그것으로 보여 준다.
public enum Glance: Equatable {
    case color(Int), link(String), words
    public init(_ text: String) {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self = .words
        guard s.count <= 2000, !s.contains(where: \.isWhitespace) else { return }
        if s.hasPrefix("#") {
            var hex = String(s.dropFirst())
            guard hex.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return }
            if hex.count == 3 || hex.count == 4 { hex = hex.map { "\($0)\($0)" }.joined() }
            if hex.count == 6 || hex.count == 8, let v = Int(hex.prefix(6), radix: 16) { self = .color(v) }
        } else if let u = URL(string: s), ["http", "https"].contains(u.scheme?.lowercased()), let host = u.host(), !host.isEmpty {
            self = .link(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
        }
    }
}
