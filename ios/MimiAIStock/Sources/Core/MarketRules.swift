import Foundation

/// A股板块类型
public enum AShareBoard: String, Codable, Equatable {
    case main     // 主板 (±10%, ST ±5%)
    case chinext  // 创业板 300/301/302 (±20%)
    case star     // 科创板 688/689 (±20%)
    case bj       // 北交所 8/4/92 (±30%)
}

/// 市场交易时段状态
public enum MarketPhase: String, Codable, Equatable {
    case preOpen = "pre_open"
    case auction = "auction"
    case trading = "trading"
    case lunch = "lunch"
    case afterClose = "after_close"
    case closedWeekend = "closed_weekend"
    case closedHoliday = "closed_holiday"
}

public struct MarketStatusResult: Equatable {
    public let phase: MarketPhase
    public let label: String
    public let canMonitorLive: Bool
    public let canTradeLive: Bool
}

/// A股基础交易规则（严格对应 core/market_rules.py）
public enum MarketRules {
    public static let lotSize: Int = 100

    /// 股票代码统一补齐6位前导零
    public static func normalizeCode(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        for prefix in ["SH", "SZ", "BJ"] where s.hasPrefix(prefix) {
            s = String(s.dropFirst(2))
            break
        }
        if s.hasPrefix(".") { s = String(s.dropFirst()) }
        if let dotIdx = s.firstIndex(of: ".") {
            s = String(s[..<dotIdx])
        }
        if s.isEmpty { return "" }
        if s.count >= 6 { return s }
        return String(repeating: "0", count: 6 - s.count) + s
    }

    public static func boardOf(code rawCode: String) -> AShareBoard {
        let code = normalizeCode(rawCode)
        if code.hasPrefix("300") || code.hasPrefix("301") || code.hasPrefix("302") {
            return .chinext
        }
        if code.hasPrefix("688") || code.hasPrefix("689") {
            return .star
        }
        if code.hasPrefix("8") || code.hasPrefix("4") || code.hasPrefix("92") {
            return .bj
        }
        return .main
    }

    public static func marketPrefix(code rawCode: String) -> String {
        let code = normalizeCode(rawCode)
        if (code.hasPrefix("6") || code.hasPrefix("9")) && !code.hasPrefix("92") {
            return "sh"
        }
        if code.hasPrefix("8") || code.hasPrefix("4") || code.hasPrefix("92") {
            return "bj"
        }
        return "sz"
    }

    public static func isST(name: String?) -> Bool {
        guard let name, !name.isEmpty else { return false }
        let upper = name.uppercased()
        return upper.contains("ST") || name.contains("退")
    }

    public static func limitPct(code: String, name: String? = nil) -> Double {
        switch boardOf(code: code) {
        case .chinext, .star:
            return 0.20
        case .bj:
            return 0.30
        case .main:
            return isST(name: name) ? 0.05 : 0.10
        }
    }

    /// 四舍五入到分（严格对应 Python Decimal(str(p)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)）
    public static func roundPrice(_ price: Double) -> Double {
        guard price.isFinite else { return 0.0 }
        guard var dec = Decimal(string: String(price)) else {
            return (price * 100.0).rounded(.toNearestOrAwayFromZero) / 100.0
        }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &dec, 2, .plain)
        return NSDecimalNumber(decimal: rounded).doubleValue
    }

    public static func limitUpPrice(prevClose: Double, code: String, name: String? = nil) -> Double {
        roundPrice(prevClose * (1.0 + limitPct(code: code, name: name)))
    }

    public static func limitDownPrice(prevClose: Double, code: String, name: String? = nil) -> Double {
        roundPrice(prevClose * (1.0 - limitPct(code: code, name: name)))
    }

    public static func isLimitUp(price: Double, prevClose: Double, code: String, name: String? = nil) -> Bool {
        guard prevClose > 0 else { return false }
        return price >= limitUpPrice(prevClose: prevClose, code: code, name: name) - 1e-9
    }

    public static func isLimitDown(price: Double, prevClose: Double, code: String, name: String? = nil) -> Bool {
        guard prevClose > 0 else { return false }
        return price <= limitDownPrice(prevClose: prevClose, code: code, name: name) + 1e-9
    }

    /// 向下取整到 100 股整数倍
    public static func floorLot(_ shares: Double) -> Int {
        guard shares > 0, shares.isFinite else { return 0 }
        return Int(floor(shares / Double(lotSize))) * lotSize
    }

    /// T+1 可卖数量判断（当日买入不可卖）
    public static func sellableQuantity(totalQty: Int, buyDate: String, currentDate: String) -> Int {
        guard totalQty > 0 else { return 0 }
        return buyDate < currentDate ? totalQty : 0
    }

    /// 停牌与涨跌停可成交性判断
    public static func canBuy(price: Double, prevClose: Double, volume: Double, code: String, name: String? = nil) -> Bool {
        guard price > 0, volume > 0 else { return false }
        return !isLimitUp(price: price, prevClose: prevClose, code: code, name: name)
    }

    public static func canSell(price: Double, prevClose: Double, volume: Double, availQty: Int, code: String, name: String? = nil) -> Bool {
        guard price > 0, volume > 0, availQty > 0 else { return false }
        return !isLimitDown(price: price, prevClose: prevClose, code: code, name: name)
    }

    /// 交易日与时段判断（北京时间）
    public static func marketStatus(date: Date = Date(), isTradingDay: Bool = true, timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current) -> MarketStatusResult {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.weekday, .hour, .minute], from: date)
        let weekday = comps.weekday ?? 1 // 1=Sun, 7=Sat
        if weekday == 1 || weekday == 7 {
            return MarketStatusResult(phase: .closedWeekend, label: "休市中（周末）", canMonitorLive: false, canTradeLive: false)
        }
        if !isTradingDay {
            return MarketStatusResult(phase: .closedHoliday, label: "休市中（法定节假日）", canMonitorLive: false, canTradeLive: false)
        }
        let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if minutes < 9 * 60 + 15 {
            return MarketStatusResult(phase: .preOpen, label: "非交易时段（盘前）", canMonitorLive: false, canTradeLive: false)
        }
        if minutes <= 9 * 60 + 25 {
            return MarketStatusResult(phase: .auction, label: "集合竞价", canMonitorLive: true, canTradeLive: false)
        }
        if minutes < 9 * 60 + 30 {
            return MarketStatusResult(phase: .preOpen, label: "非交易时段（待开盘）", canMonitorLive: false, canTradeLive: false)
        }
        if (minutes <= 11 * 60 + 30) || (minutes >= 13 * 60 && minutes <= 15 * 60) {
            return MarketStatusResult(phase: .trading, label: "盘中监控中", canMonitorLive: true, canTradeLive: true)
        }
        if minutes < 13 * 60 {
            return MarketStatusResult(phase: .lunch, label: "午间休市", canMonitorLive: false, canTradeLive: false)
        }
        return MarketStatusResult(phase: .afterClose, label: "已收盘", canMonitorLive: false, canTradeLive: false)
    }
}
