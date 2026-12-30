import Foundation

/// 한글을 두벌식 자판에서 누른 키로 바꾼다. 양쪽을 모두 키로 바꿔 비교하면
/// 조합 중인 글자("클" → "크롬"), 한/영을 잘못 둔 입력("초개ㅡㄷ" → "chrome")이 같은 규칙으로 맞는다.
public enum Keys {
    static let cho = "r r s e e f a q q t t d w w c z x v g".split(separator: " ").map(String.init)
    static let jung = "k o i o j p u p h hk ho hl y n nj np nl b m ml l".split(separator: " ").map(String.init)
    static let jong = [""] + "r r rt s sw sg e f fr fa fq ft fx fv fg a q qt t t d w c z x v g"
        .split(separator: " ").map(String.init)
    static let consonants = "r r rt s sw sg e e f fr fa fq ft fx fv fg a q q qt t t d w w c z x v g"
        .split(separator: " ").map(String.init)

    public static func of(_ s: String) -> String {
        var out = ""
        for u in s.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars {
            let v = Int(u.value)
            switch v {
            case 0xAC00...0xD7A3:
                let i = v - 0xAC00
                out += cho[i / 588] + jung[i % 588 / 28] + jong[i % 28]
            case 0x3131...0x314E: out += consonants[v - 0x3131]
            case 0x314F...0x3163: out += jung[v - 0x314F]
            default: out.unicodeScalars.append(u)
            }
        }
        return out
    }

    /// 한글 음절의 초성만 키로.
    static func initials(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping.unicodeScalars.compactMap {
            let v = Int($0.value)
            return (0xAC00...0xD7A3).contains(v) ? cho[(v - 0xAC00) / 588] : nil
        }.joined()
    }

    static func isConsonantsOnly(_ s: String) -> Bool {
        !s.isEmpty && s.unicodeScalars.allSatisfy { (0x3131...0x314E).contains(Int($0.value)) }
    }
}

public struct Query {
    let keys: String
    let consonantsOnly: Bool
    public init(_ raw: String) {
        let s = raw.precomposedStringWithCanonicalMapping.filter { !$0.isWhitespace }
        keys = Keys.of(s)
        consonantsOnly = Keys.isConsonantsOnly(s)
    }
    public var isEmpty: Bool { keys.isEmpty }
    public var id: String { keys }
}

/// 이름 하나를 미리 풀어 둔 것.
public struct Term {
    let joined: String
    let words: [String]
    let wordInitials: String
    let choseong: String

    public init(_ name: String) {
        // "QuickTime" → "Quick Time"
        var spaced = ""
        var previousLower = false
        for c in name {
            if c.isUppercase && previousLower { spaced.append(" ") }
            spaced.append(c)
            previousLower = c.isLowercase
        }
        words = spaced.split { !$0.isLetter && !$0.isNumber }.map { Keys.of(String($0)) }
        joined = words.joined()
        wordInitials = words.compactMap { $0.first.map(String.init) }.joined()
        choseong = Keys.initials(name)
    }

    /// 0 이면 맞지 않음.
    public func score(_ q: Query) -> Int {
        let k = q.keys
        if k.isEmpty { return 0 }
        if joined == k { return 1000 }
        if joined.hasPrefix(k) { return 900 }
        if words.contains(where: { $0.hasPrefix(k) }) { return 800 }
        if q.consonantsOnly && choseong.hasPrefix(k) { return 780 }
        if k.count >= 2 && wordInitials.hasPrefix(k) { return 750 }
        if q.consonantsOnly && choseong.contains(k) { return 650 }
        if k.count >= (q.consonantsOnly ? 3 : 2) && joined.contains(k) { return 600 }
        // 오타: 넷부터는 한 번, 여덟부터는 두 번까지 봐준다. 치는 중이므로 이름의 앞부분과 견준다.
        if k.count >= 4 && !q.consonantsOnly {
            let slips = k.count >= 8 ? 2 : 1
            if ([joined] + words).contains(where: { Self.slip(k, $0, most: slips) }) { return 400 }
        }
        if k.count >= 3 && isSubsequence(k, of: joined) { return 300 }
        return 0
    }

    /// `b` 의 어떤 앞부분이든 `a` 에서 `most` 번 안에 고쳐지는가. 빠뜨림, 더 침, 잘못 침, 이웃한 둘의 순서 바뀜을 한 번으로 센다.
    static func slip(_ a: String, _ b: String, most: Int) -> Bool {
        let a = Array(a.unicodeScalars), b = Array(b.unicodeScalars.prefix(a.count + most))
        guard b.count + most >= a.count, !b.isEmpty else { return false }
        var before: [Int] = [], last = Array(0...b.count)
        for i in 1...a.count {
            var row = [i] + [Int](repeating: 0, count: b.count)
            for j in 1...b.count {
                row[j] = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { row[j] = min(row[j], before[j - 2] + 1) }
            }
            if row.min()! > most { return false }
            (before, last) = (last, row)
        }
        return last.min()! <= most
    }

    private func isSubsequence(_ a: String, of b: String) -> Bool {
        var i = a.startIndex
        for c in b where c == a[i] {
            i = a.index(after: i)
            if i == a.endIndex { return true }
        }
        return false
    }
}
