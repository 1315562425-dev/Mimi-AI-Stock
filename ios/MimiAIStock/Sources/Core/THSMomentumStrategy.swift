import Foundation

public struct THSIndicatorInput: Codable, Equatable {
    public let mainInflowPct: Double?    // 同花顺主力增仓占比（%）
    public let ddeNetVolPct: Double?     // 同花顺DDE大单净量（%）
    public let source: String

    public init(mainInflowPct: Double?, ddeNetVolPct: Double?, source: String) {
        self.mainInflowPct = mainInflowPct
        self.ddeNetVolPct = ddeNetVolPct
        self.source = source
    }
}

public struct THSMomentumCandidate: Codable, Equatable, Identifiable {
    public var id: String { code }
    public let tradeDate: String
    public let code: String
    public let name: String
    public let price: Double
    public let pctChg: Double
    public let floatMvYi: Double?
    public let mainInflowPct: Double?
    public let ddeNetVolPct: Double?
    public let amount: Double
    public let turnover: Double?
    public let volRatio: Double?
    public let sector: String
    public let thsDataAvailable: Bool
    public let unavailableReason: String
    public let passedAllTHSConditions: Bool
    public let passedSecondary: Bool
    public let secondaryNote: String
    public let isDualHit: Bool
    public let dataSource: String
}

public struct THSMomentumScanResult: Equatable {
    public let tradeDate: String
    public let totalScanned: Int
    public let basicMatchedCount: Int
    public let fullMatchedCount: Int
    public let thsFeedAvailable: Bool
    public let thsFeedNote: String
    public let items: [THSMomentumCandidate]
}

/// 同花顺主力异动策略引擎（严格执行 7 项原始条件 + 二次筛选，未接入同花顺专有指标时严禁伪造）
public enum THSMomentumStrategyEngine {

    public static func scan(
        tradeDate: String,
        quotes: [SpotQuote],
        thsIndicatorsByCode: [String: THSIndicatorInput] = [:],
        sectorByCode: [String: String] = [:],
        hotRankMap: [String: Int] = [:],
        lowLurkCodes: Set<String> = [],
        dataSource: String
    ) -> THSMomentumScanResult {
        var results: [THSMomentumCandidate] = []
        var basicCount = 0
        var fullCount = 0
        let hasAnyTHSFeed = !thsIndicatorsByCode.isEmpty

        for q in quotes {
            let code = MarketRules.normalizeCode(q.code)
            let board = MarketRules.boardOf(code: code)
            // 5. 非创业板；6. 非科创板；7. 非 ST/*ST
            guard board != .chiNext, board != .star, !MarketRules.isST(name: q.name), !q.name.contains("退") else {
                continue
            }
            // 2. 今日涨幅 > 2%
            guard q.pctChg > 2.0, q.price > 0 else { continue }
            // 1. 流通市值 50亿～100亿元
            guard let fmv = q.floatMv else { continue }
            let fmvYi = (fmv / 1e8 * 100.0).rounded() / 100.0
            guard fmvYi >= 50.0 && fmvYi <= 100.0 else { continue }

            basicCount += 1
            let ths = thsIndicatorsByCode[code]
            let inflow = ths?.mainInflowPct
            let dde = ths?.ddeNetVolPct
            let thsAvail = (inflow != nil && dde != nil)

            var passedAll = false
            var unavailReason = ""
            if let inflow, let dde {
                // 3. 同花顺主力增仓占比 > 8%；4. 同花顺DDE大单净量 > 0.4%
                passedAll = (inflow > 8.0 && dde > 0.4)
                if !passedAll {
                    unavailReason = String(format: "同花顺增仓 %.2f%%(需>8%%) / DDE %.2f%%(需>0.4%%) 未达标", inflow, dde)
                } else {
                    fullCount += 1
                }
            } else {
                unavailReason = "同花顺主力增仓占比与DDE大单净量数据源未接入，严禁使用其他平台指标冒充"
            }

            // 二次筛选：成交额、换手率、量比、板块强度
            let sec = sectorByCode[code] ?? ""
            let secRank = hotRankMap[sec]
            var secNotes: [String] = []
            var secOk = true
            if q.amount < 1.0e8 {
                secOk = false
                secNotes.append("成交额不足1亿")
            }
            if let vr = q.volumeRatio, vr < 1.1 {
                secOk = false
                secNotes.append("量比偏低(\(String(format: "%.2f", vr)))")
            }
            if let tr = q.turnover, tr > 25.0 {
                secOk = false
                secNotes.append("换手过高(\(String(format: "%.1f%%", tr)))防出货")
            }
            if let sr = secRank, sr <= 15 {
                secNotes.append("热点板块第\(sr)名")
            }
            if secNotes.isEmpty {
                secNotes.append(secOk ? "量价换手二次筛选通过" : "二次筛选待观察")
            }

            // 若已有真实 THS 指标，仅保留完全达标股；若未接入 THS 专有指标，保留通过基础条件的候选并明确标记“未接入”
            if thsAvail && !passedAll {
                continue
            }

            let isDual = lowLurkCodes.contains(code)
            results.append(THSMomentumCandidate(
                tradeDate: tradeDate,
                code: code,
                name: q.name,
                price: q.price,
                pctChg: q.pctChg,
                floatMvYi: fmvYi,
                mainInflowPct: inflow,
                ddeNetVolPct: dde,
                amount: q.amount,
                turnover: q.turnover,
                volRatio: q.volumeRatio,
                sector: sec.isEmpty ? "未映射" : sec,
                thsDataAvailable: thsAvail,
                unavailableReason: unavailReason,
                passedAllTHSConditions: passedAll,
                passedSecondary: secOk,
                secondaryNote: secNotes.joined(separator: "；"),
                isDualHit: isDual,
                dataSource: thsAvail ? (ths?.source ?? dataSource) : "\(dataSource)(缺THS专有指标)"
            ))
        }

        let sorted = results.sorted {
            if $0.passedAllTHSConditions != $1.passedAllTHSConditions {
                return $0.passedAllTHSConditions && !$1.passedAllTHSConditions
            }
            return $0.pctChg > $1.pctChg
        }

        let feedNote = hasAnyTHSFeed
            ? "已接入同花顺主力增仓与DDE净量，完全达标 \(fullCount) 只"
            : "同花顺主力增仓占比与DDE大单净量接口暂未接入；当前仅展示通过流通市值(50~100亿)、涨幅(>2%)、非创业/科创/ST基础初筛的 \(basicCount) 只候选用以对照，不得冒充已验证"

        return THSMomentumScanResult(
            tradeDate: tradeDate,
            totalScanned: quotes.count,
            basicMatchedCount: basicCount,
            fullMatchedCount: fullCount,
            thsFeedAvailable: hasAnyTHSFeed,
            thsFeedNote: feedNote,
            items: Array(sorted.prefix(30))
        )
    }

    public static func saveSnapshots(db: MimiDatabase, result: THSMomentumScanResult, lurkItemsByCode: [String: LowLurkItem] = [:]) {
        let now = MimiDatabase.nowString()
        try? db.transaction { exec in
            for item in result.items {
                try exec(
                    """
                    INSERT OR REPLACE INTO ths_momentum_snapshots(
                        trade_date, code, name, price, pct_chg, float_mv_yi, main_inflow_pct, dde_net_vol_pct,
                        amount, turnover, vol_ratio, sector, ths_data_available, unavailable_reason,
                        passed_secondary, secondary_note, is_dual_hit, data_source, created_at
                    ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                    """,
                    [
                        .text(item.tradeDate), .text(item.code), .text(item.name),
                        .double(item.price), .double(item.pctChg),
                        item.floatMvYi.map { .double($0) } ?? .null,
                        item.mainInflowPct.map { .double($0) } ?? .null,
                        item.ddeNetVolPct.map { .double($0) } ?? .null,
                        .double(item.amount),
                        item.turnover.map { .double($0) } ?? .null,
                        item.volRatio.map { .double($0) } ?? .null,
                        .text(item.sector), .int(item.thsDataAvailable ? 1 : 0),
                        .text(item.unavailableReason), .int(item.passedSecondary ? 1 : 0),
                        .text(item.secondaryNote), .int(item.isDualHit ? 1 : 0),
                        .text(item.dataSource), .text(now)
                    ]
                )
                if item.isDualHit, let lk = lurkItemsByCode[item.code] {
                    try exec(
                        """
                        INSERT OR REPLACE INTO dual_strategy_hits(
                            code, name, hit_date, lurk_first_date, lurk_score, ths_date, ths_pct_chg, note, created_at
                        ) VALUES(?,?,?,?,?,?,?,?,?)
                        """,
                        [
                            .text(item.code), .text(item.name), .text(item.tradeDate),
                            .text(lk.firstFoundDate), .double(lk.lurkScore),
                            .text(item.tradeDate), .double(item.pctChg),
                            .text("低位潜伏(首次\(lk.firstFoundDate)/\(String(format: "%.1f", lk.lurkScore))分) + 同花顺异动"),
                            .text(now)
                        ]
                    )
                }
            }
        }
    }
}
