/// 앱 하나의 순서를 정하는 데 쓰는 값.
public struct Rank {
    public var match: Int          // Term.score
    public var running: Bool
    public var current: Bool       // 지금 보고 있는 앱. 전환할 필요가 없으니 떠 있는 앱 중 맨 뒤.
    public var used: Double        // 마지막으로 쓴 시각
    public var picked: Bool        // 같은 입력으로 고른 적이 있음

    public init(match: Int, running: Bool, current: Bool, used: Double, picked: Bool) {
        self.match = match; self.running = running; self.current = current; self.used = used; self.picked = picked
    }

    /// 입력이 없을 때: 떠 있는 앱 → 꺼져 있는 앱, 각각 최근에 쓴 순.
    public static func idle(_ a: Rank, _ b: Rank) -> Bool {
        if a.running != b.running { return a.running }
        if a.current != b.current { return b.current }
        return a.used > b.used
    }

    /// 입력이 있을 때: 이름이 웬만큼 맞으면 떠 있는 앱이 먼저.
    public static func typed(_ a: Rank, _ b: Rank) -> Bool {
        a.tier != b.tier ? a.tier > b.tier : idle(a, b)
    }

    private var tier: Int {
        // 단어 앞부분·초성처럼 분명히 맞은 것끼리는 점수 차이보다 떠 있는지가 중요하다.
        (match >= 750 ? 750 : match) + (picked ? 100 : 0) + (running && match >= 600 ? 200 : 0)
    }
}
