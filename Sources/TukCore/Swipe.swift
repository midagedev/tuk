/// 손으로 돌리는 목록. 자리는 손가락을 그대로 따라가고, 고른 줄은 그 자리에서 가장 가까운 줄이다.
public struct Wheel {
    /// 한 줄을 넘기는 데 드는 손가락의 길이(점).
    public static let pitch = 30.0
    /// 경계에서 손이 떨려도 두 줄을 오가지 않게, 이만큼 더 가야 바뀐다. (줄)
    static let grip = 0.08
    /// 끝을 지나 끌 수 있는 길이. (줄)
    static let slack = 3.0

    public enum Felt { case row, end }
    public private(set) var at: Double
    public private(set) var row: Int
    private var ended = false

    public init(at: Double, row: Int) { (self.at, self.row) = (at, row) }

    /// 보이는 자리. 끝을 지나면 고무줄처럼 덜 따라온다.
    public func shown(of count: Int) -> Double {
        let last = Double(max(0, count - 1)), over = at < 0 ? at : at > last ? at - last : 0
        return min(max(at, 0), last) + 0.42 * over / (1 + abs(over))
    }

    /// `points` 만큼 굴린다. 줄이 바뀌었거나 막 끝에 닿았으면 알려 준다. 관성(coasting)은 끝에서 멎는다.
    public mutating func turn(_ points: Double, of count: Int, coasting: Bool = false) -> Felt? {
        guard count > 0 else { return nil }
        let last = Double(count - 1), slack = coasting ? 0 : Self.slack
        at = min(max(at + points / Self.pitch, -slack), last + slack)
        let over = at < -0.3 || at > last + 0.3
        defer { ended = over || ended && (at < 0 || at > last) }
        if abs(at - Double(row)) > 0.5 + Self.grip {
            let new = min(max(Int(at.rounded()), 0), count - 1)
            if new != row { row = new; return .row }
        }
        return over && !ended ? .end : nil
    }
    public func isAtEnd(of count: Int) -> Bool { at <= 0 || at >= Double(count - 1) }
}

/// 한 번의 쓸기가 가로인지 세로인지. 정해지면 손을 뗄 때까지 바뀌지 않아, 비스듬히 쓸어도 목록과 탭이 함께 움직이지 않는다.
public struct Swipe {
    public enum Axis { case row, tab }
    public static let step = 90.0   // 탭 하나를 넘기는 길이(점)
    static let sure = 5.0
    public private(set) var axis: Axis?
    /// 가로로 쓴 길이. 손가락이 왼쪽으로 가면 양수.
    public private(set) var across = 0.0
    private var down = 0.0

    public init() {}

    /// 세로로 굴릴 만큼을 돌려준다. 정해지기 전에 움직인 것도 잃지 않는다.
    public mutating func move(dx: Double, dy: Double) -> Double {
        switch axis {
        case .row: return -dy
        case .tab: across -= dx; return 0
        case nil:
            across -= dx
            down -= dy
            guard max(abs(across), abs(down)) >= Self.sure else { return 0 }
            // 조금 비스듬한 것은 세로로 본다. 목록을 훨씬 자주 굴린다.
            axis = abs(across) > abs(down) * 1.4 ? .tab : .row
            return axis == .row ? down : 0
        }
    }
}

/// 울림의 간격. 더 잦으면 하나하나가 아니라 떨림으로 느껴진다. (battle 에서 손으로 맞춘 값)
public struct Pulse {
    static let apart = 0.06, most = 12
    private var past: [Double] = []
    public init() {}
    /// 드문 것(strong)은 앞의 것과 가까워도 울린다.
    public mutating func allows(_ now: Double, strong: Bool = false) -> Bool {
        past.removeAll { now - $0 >= 1 }
        if past.count >= Self.most || !strong && past.last.map({ now - $0 < Self.apart }) == true { return false }
        past.append(now)
        return true
    }
}
