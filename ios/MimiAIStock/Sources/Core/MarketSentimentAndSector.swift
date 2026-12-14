import Foundation

public enum MarketSentimentPhase: String, Codable, Equatable {
    case freezing = "冰点"
    case recovery = "修复"
    case active = "活跃"
    case climax = "高潮"
    case ebb = "退潮"
    case unknown = "数据不足"
}

public struct SentimentMetricMeta: Codable, Equatable {
    public let source: String
    public let statTime: String
    public let isValid: Bool
    public let note: String

    public init(source: String, statTime: String, isValid: Bool, note: String = "") {
        self.source = source
        self.statTime = statTime
        self.isValid = isValid
        self.note = note
    }
}

public struct MarketSentimentDetail: Codable, Equatable {
    public let upCount: Int?
    public let downCount: Int?
    public let flatCount: Int?
    public let limitUpCount: Int?
    public let limitDownCount: Int?
    public let consecutiveBoardCount: Int?
    public let maxConsecutiveHeight: Int?
    public let brokenBoardCount: Int?
    public let brokenBoardRatePct: Double?
    public let totalTurnoverYi: Double?
    public let turnoverChangePct: Double?
    public let limitUpDownRatio: Double?
    public let profitEffectPct: Double?
    public let lossEffectPct: Double?
    public let hotSectors: [String]
    public let recedingSectors: [String]
    public let phase: MarketSentimentPhase
    public let meta: SentimentMetricMeta
    public let boardFeedMeta: SentimentMetricMeta
}

public struct SectorHeatItem: Codable, Equatable, Identifiable {
    public var id: String { "\(kind)_\(name)" }
    public let kind: String               // "industry" | "concept"
    public let boardCode: String
    public let name: String
    public let pctChg: Double
    public let amountYi: Double
    public let upCount: Int
    public let downCount: Int
    public let limitUpCount: Int
    public let sustainedStrength: Double
    public let heatDelta: Double
    public let leaderCode: String
    public let leaderName: String
    public let isReceding: Bool
    public let dataSource: String
    public let updatedAt: String
}

public enum MarketSentimentEngine {
    public static func compute(
        quotes: [SpotQuote],
        prevTotalTurnoverYi: Double?,
        industrySectors: [ScoredSector],
        conceptSectors: [ScoredSector],
        source: String,
        statTime: String,
        consecutiveBoardCount: Int? = nil,
        maxConsecutiveHeight: Int? = nil,
        brokenBoardCount: Int? = nil
    ) -> MarketSentimentDetail {
        let validQuotes = quotes.filter { $0.price > 0 }
        guard !validQuotes.isEmpty else {
            let emptyMeta = SentimentMetricMeta(source: source.isEmpty ? "未接入" : source, statTime: statTime, isValid: false, note: "全市场行情未加载，缺失数据不填充假值")
            return MarketSentimentDetail(
                upCount: nil, downCount: nil, flatCount: nil,
                limitUpCount: nil, limitDownCount: nil,
                consecutiveBoardCount: nil, maxConsecutiveHeight: nil,
                brokenBoardCount: nil, brokenBoardRatePct: nil,
                totalTurnoverYi: nil, turnoverChangePct: nil,
                limitUpDownRatio: nil, profitEffectPct: nil, lossEffectPct: nil,
                hotSectors: industrySectors.prefix(3).map { $0.name },
                recedingSectors: industrySectors.filter { $0.pctChg <= -1.5 }.prefix(3).map { $0.name },
                phase: .unknown,
                meta: emptyMeta,
                boardFeedMeta: SentimentMetricMeta(source: "未接入", statTime: statTime, isValid: false, note: "连板/炸板数据未接入")
            )
        }

        var up = 0, down = 0, flat = 0
        var limUp = 0, limDown = 0
        var profitCnt = 0, lossCnt = 0
        var totalAmt: Double = 0

        for q in validQuotes {
            totalAmt += max(0, q.amount)
            if q.pctChg > 0.01 { up += 1 }
            else if q.pctChg < -0.01 { down += 1 }
            else { flat += 1 }

            let lim = MarketRules.limitPct(code: q.code, name: q.name)
            if q.pctChg >= lim - 0.3 { limUp += 1 }
            else if q.pctChg <= -(lim - 0.3) { limDown += 1 }

            if q.pctChg >= 3.0 { profitCnt += 1 }
            if q.pctChg <= -3.0 { lossCnt += 1 }
        }

        let totalYi = (totalAmt / 1e8 * 100.0).rounded() / 100.0
        let chgPct: Double? = prevTotalTurnoverYi.flatMap { prev in
            guard prev > 0 else { return nil }
            return ((totalYi / prev - 1.0) * 10000.0).rounded() / 100.0
        }
        let ratio: Double? = limDown > 0
            ? ((Double(limUp) / Double(limDown)) * 100.0).rounded() / 100.0
            : (limUp > 0 ? Double(limUp) : nil)
        let n = Double(validQuotes.count)
        let profitPct = ((Double(profitCnt) / n) * 10000.0).rounded() / 100.0
        let lossPct = ((Double(lossCnt) / n) * 10000.0).rounded() / 100.0

        let brokenRate: Double? = brokenBoardCount.flatMap { brk in
            let denom = limUp + brk
            guard denom > 0 else { return nil }
            return ((Double(brk) / Double(denom)) * 10000.0).rounded() / 100.0
        }

        let upRatio = Double(up) / n
        let phase: MarketSentimentPhase
        if upRatio >= 0.72 && limUp >= 80 {
            phase = .climax
        } else if upRatio >= 0.55 && limUp >= 45 {
            phase = .active
        } else if upRatio >= 0.42 && limDown <= 15 {
            phase = .recovery
        } else if upRatio <= 0.25 && limDown >= 25 {
            phase = .freezing
        } else {
            phase = .ebb
        }

        let hot = (industrySectors.prefix(3).map { $0.name } + conceptSectors.prefix(2).map { $0.name })
        let receding = (industrySectors + conceptSectors)
            .filter { $0.pctChg <= -1.5 }
            .sorted { $0.pctChg < $1.pctChg }
            .prefix(4)
            .map { $0.name }

        let hasBoardFeed = consecutiveBoardCount != nil || brokenBoardCount != nil
        return MarketSentimentDetail(
            upCount: up,
            downCount: down,
            flatCount: flat,
            limitUpCount: limUp,
            limitDownCount: limDown,
            consecutiveBoardCount: consecutiveBoardCount,
            maxConsecutiveHeight: maxConsecutiveHeight,
            brokenBoardCount: brokenBoardCount,
            brokenBoardRatePct: brokenRate,
            totalTurnoverYi: totalYi,
            turnoverChangePct: chgPct,
            limitUpDownRatio: ratio,
            profitEffectPct: profitPct,
            lossEffectPct: lossPct,
            hotSectors: hot,
            recedingSectors: receding,
            phase: phase,
            meta: SentimentMetricMeta(source: source, statTime: statTime, isValid: true, note: "基于 \(validQuotes.count) 只实时/收盘全市场快照"),
            boardFeedMeta: SentimentMetricMeta(
                source: hasBoardFeed ? source : "未接入",
                statTime: statTime,
                isValid: hasBoardFeed,
                note: hasBoardFeed ? "已接入连板/炸板统计" : "连板与炸板明细需专用打板数据源（当前未接入，不编造）"
            )
        )
    }

    public static func buildSectorHeat(
        kind: String,
        sectors: [ScoredSector],
        quotes: [SpotQuote],
        source: String,
        updatedAt: String,
        previousHeatMap: [String: Double] = [:]
    ) -> [SectorHeatItem] {
        sectors.map { s in
            let amtYi = ((s.netInflow ?? 0) / 1e8 * 100.0).rounded() / 100.0
            let prev = previousHeatMap[s.name]
            let delta = prev.map { ((s.strength - $0) * 10.0).rounded() / 10.0 } ?? 0.0
            let isReceding = s.pctChg <= -1.5 || delta <= -10.0
            return SectorHeatItem(
                kind: kind,
                boardCode: "",
                name: s.name,
                pctChg: (s.pctChg * 100.0).rounded() / 100.0,
                amountYi: amtYi,
                upCount: s.upCount ?? 0,
                downCount: s.downCount ?? 0,
                limitUpCount: 0,
                sustainedStrength: (s.strength * 10.0).rounded() / 10.0,
                heatDelta: delta,
                leaderCode: "",
                leaderName: s.leader,
                isReceding: isReceding,
                dataSource: source,
                updatedAt: updatedAt
            )
        }
    }
}
