import Foundation

public enum HoldingRankMode: String, CaseIterable, Identifiable {
    case composite = "综合强弱"
    case todayPct = "今日涨跌幅"
    case pnlContrib = "盈亏贡献"
    case healthScore = "健康评分"
    case highestRisk = "风险最高"

    public var id: String { rawValue }
}

public enum HoldingAIDiagnosisTag: String, Codable, Equatable {
    case hold = "继续持有"
    case cautiousHold = "谨慎持有"
    case considerTP = "考虑止盈"
    case stopLossRisk = "止损风险"
    case trendWeak = "趋势转弱"
    case watch = "建议观察"
}

public struct HoldingHealthScore: Equatable {
    public let totalScore: Double       // 0~100（不代表正式选股分，不代表上涨概率）
    public let trendScore: Double       // 0~25
    public let volumePriceScore: Double // 0~20
    public let sectorScore: Double      // 0~20
    public let capitalScore: Double     // 0~15
    public let riskScore: Double        // 0~20
    public let deductReasons: [String]
    public let supportLevel: Double
    public let resistanceLevel: Double
}

public struct HoldingDiagnosisRecord: Identifiable, Equatable {
    public let id: Int64
    public let holdingId: Int64
    public let code: String
    public let name: String
    public let tag: HoldingAIDiagnosisTag
    public let healthScore: Double
    public let reason: String
    public let riskFactors: String
    public let refPrice: Double
    public let modelName: String
    public let analyzedAt: String
    public let accountType: String

    public init(
        id: Int64, holdingId: Int64, code: String, name: String,
        tag: HoldingAIDiagnosisTag, healthScore: Double, reason: String,
        riskFactors: String, refPrice: Double, modelName: String,
        analyzedAt: String, accountType: String = "paper"
    ) {
        self.id = id
        self.holdingId = holdingId
        self.code = code
        self.name = name
        self.tag = tag
        self.healthScore = healthScore
        self.reason = reason
        self.riskFactors = riskFactors
        self.refPrice = refPrice
        self.modelName = modelName
        self.analyzedAt = analyzedAt
        self.accountType = accountType
    }
}

public struct HoldingAccountOverview: Equatable {
    public let accountType: String
    public let hasCapitalConfigured: Bool
    public let totalAssets: Double
    public let marketValue: Double
    public let availableCash: Double
    public let frozenCash: Double
    public let todayPnl: Double
    public let totalFloatingPnl: Double
    public let realizedPnl: Double
    public let totalReturnPct: Double
    public let positionRatioPct: Double
    public let winningCount: Int
    public let losingCount: Int
    public let totalRiskAmount: Double
    public let maxSingleRiskAmount: Double
    public let dataSource: String
    public let updatedAt: String
    public let dataStatus: String
}

public struct UnifiedHoldingItem: Identifiable, Equatable {
    public var id: String { "\(sourceKind)_\(code)_\(holdingId)" }
    public let holdingId: Int64
    public let sourceKind: String       // "paper" | "live"
    public let code: String
    public let name: String
    public let qty: Int
    public let availQty: Int
    public let frozenQty: Int
    public let costPrice: Double
    public let fees: Double
    public let currentPrice: Double
    public let prevClose: Double
    public let pctChg: Double
    public let floatingPnl: Double
    public let floatingPnlPct: Double
    public let todayPnl: Double
    public let todayPnlPct: Double
    public let stopLoss: Double
    public let takeProfit1: Double
    public let takeProfit2: Double
    public let stopLossDistPct: Double
    public let takeProfitDistPct: Double
    public let buyDate: String
    public let buyTime: String
    public let holdDays: Int
    public let buyReason: String
    public let currentReason: String
    public let estimatedRiskAmount: Double
    public let health: HoldingHealthScore
    public let diagnosisTag: HoldingAIDiagnosisTag
    public let diagnosisReason: String
    public let riskWarnings: [String]
    public let nextDayPlan: String
    public let dataSource: String
    public let updatedAt: String
    public let dataStatus: String
    public let isDataNormal: Bool
    public let isSuspended: Bool
}

public struct ProfitContributor: Identifiable, Equatable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let pnl: Double
}

public struct HoldingTradeReviewSummary: Equatable {
    public let realizedPnl: Double
    public let unrealizedPnl: Double
    public let winCount: Int
    public let lossCount: Int
    public let topContributors: [ProfitContributor]
    public let horizon1dAvgPct: Double
    public let horizon3dAvgPct: Double
    public let horizon5dAvgPct: Double
}

/// 第二轮「我的持仓」智能持仓管理中心服务（严格保护正式选股算法，不伪造实时行情）
public final class HoldingCenterService {
    private let db: MimiDatabase

    public init(db: MimiDatabase) {
        self.db = db
    }

    public func buildOverview(
        accountType: String = "paper",
        paperSummary: PaperAccountSummary?,
        liveInitialCapital: Double? = nil,
        liveAvailableCash: Double? = nil,
        liveRealizedPnl: Double = 0.0,
        todayPnlOverride: Double? = nil,
        items: [UnifiedHoldingItem],
        dataSource: String,
        updatedAt: String,
        dataStatus: String
    ) -> HoldingAccountOverview {
        let mv = items.reduce(0.0) { $0 + $1.currentPrice * Double($1.qty) }
        let floatPnl = items.reduce(0.0) { $0 + $1.floatingPnl }
        let todayPnl = todayPnlOverride ?? items.reduce(0.0) { $0 + $1.todayPnl }
        let winCnt = items.filter { $0.floatingPnl > 0 }.count
        let lossCnt = items.filter { $0.floatingPnl < 0 }.count
        let totalRisk = MarketRules.roundPrice(items.reduce(0.0) { $0 + $1.estimatedRiskAmount })
        let maxSingleRisk = items.map(\.estimatedRiskAmount).max() ?? 0.0

        if accountType == "live" {
            let hasCap = (liveInitialCapital ?? 0) > 0 || liveAvailableCash != nil
            let cash = liveAvailableCash ?? 0.0
            let initCap = liveInitialCapital ?? 0.0
            let totalAssets = hasCap ? MarketRules.roundPrice(cash + mv) : MarketRules.roundPrice(mv)
            let totalRet = (initCap > 0 && hasCap) ? ((totalAssets - initCap) / initCap * 10000.0).rounded() / 100.0 : 0.0
            let posRatio = (totalAssets > 0 && hasCap) ? ((mv / totalAssets * 10000.0).rounded() / 100.0) : 0.0
            return HoldingAccountOverview(
                accountType: "live",
                hasCapitalConfigured: hasCap,
                totalAssets: totalAssets,
                marketValue: MarketRules.roundPrice(mv),
                availableCash: MarketRules.roundPrice(cash),
                frozenCash: 0.0,
                todayPnl: MarketRules.roundPrice(todayPnl),
                totalFloatingPnl: MarketRules.roundPrice(floatPnl),
                realizedPnl: MarketRules.roundPrice(liveRealizedPnl),
                totalReturnPct: totalRet,
                positionRatioPct: posRatio,
                winningCount: winCnt,
                losingCount: lossCnt,
                totalRiskAmount: totalRisk,
                maxSingleRiskAmount: maxSingleRisk,
                dataSource: dataSource,
                updatedAt: updatedAt,
                dataStatus: dataStatus
            )
        }

        let cash = paperSummary?.cash ?? 10000.0
        let frozen = paperSummary?.frozen ?? 0.0
        let initCap = paperSummary?.initialCapital ?? 10000.0
        let realized = paperSummary?.realizedPnl ?? 0.0

        let totalAssets = MarketRules.roundPrice(cash + frozen + mv)
        let totalRet = initCap > 0 ? ((totalAssets - initCap) / initCap * 10000.0).rounded() / 100.0 : 0.0
        let posRatio = totalAssets > 0 ? ((mv / totalAssets * 10000.0).rounded() / 100.0) : 0.0

        return HoldingAccountOverview(
            accountType: "paper",
            hasCapitalConfigured: true,
            totalAssets: totalAssets,
            marketValue: MarketRules.roundPrice(mv),
            availableCash: MarketRules.roundPrice(cash),
            frozenCash: MarketRules.roundPrice(frozen),
            todayPnl: MarketRules.roundPrice(todayPnl),
            totalFloatingPnl: MarketRules.roundPrice(floatPnl),
            realizedPnl: MarketRules.roundPrice(realized),
            totalReturnPct: totalRet,
            positionRatioPct: posRatio,
            winningCount: winCnt,
            losingCount: lossCnt,
            totalRiskAmount: totalRisk,
            maxSingleRiskAmount: maxSingleRisk,
            dataSource: dataSource,
            updatedAt: updatedAt,
            dataStatus: dataStatus
        )
    }

    public func evaluateUnifiedPosition(
        holdingId: Int64,
        sourceKind: String,
        code: String,
        name: String,
        qty: Int,
        availQty: Int,
        frozenQty: Int,
        costPrice: Double,
        fees: Double = 0.0,
        stopLoss: Double,
        takeProfit1: Double,
        takeProfit2: Double,
        buyDate: String,
        buyTime: String = "09:30:00",
        buyReason: String,
        quote: SpotQuote?,
        bars: [DailyBar],
        sectorRank: Int?,
        currentDate: String,
        dataSource: String,
        updatedAt: String,
        dataStatus: String
    ) -> UnifiedHoldingItem {
        let validQuote = (quote != nil && (quote?.price ?? 0) > 0)
        let isSusp = validQuote && ((quote?.volume ?? 1) <= 0)
        let curPrice = validQuote ? quote!.price : costPrice
        let prevClose = (validQuote && (quote?.prevClose ?? 0) > 0) ? quote!.prevClose : curPrice
        let pctChg = validQuote ? quote!.pctChg : 0.0

        let floating = validQuote ? MarketRules.roundPrice((curPrice - costPrice) * Double(qty)) : 0.0
        let floatingPct = (validQuote && costPrice > 0) ? ((curPrice - costPrice) / costPrice * 10000.0).rounded() / 100.0 : 0.0
        let todayPnl = validQuote ? MarketRules.roundPrice((curPrice - prevClose) * Double(qty)) : 0.0
        let todayPct = (validQuote && prevClose > 0) ? ((curPrice - prevClose) / prevClose * 10000.0).rounded() / 100.0 : 0.0

        let slDist = (validQuote && curPrice > 0) ? ((curPrice - stopLoss) / curPrice * 10000.0).rounded() / 100.0 : 0.0
        let tpDist = (validQuote && curPrice > 0) ? ((takeProfit1 - curPrice) / curPrice * 10000.0).rounded() / 100.0 : 0.0
        let days = max(0, daysBetween(from: buyDate, to: currentDate))
        let estRisk = MarketRules.roundPrice(max(0.0, curPrice - stopLoss) * Double(qty))

        let health = computeHealthScore(
            curPrice: curPrice,
            stopLoss: stopLoss,
            holdDays: days,
            quote: quote,
            bars: bars,
            sectorRank: sectorRank,
            isDataNormal: validQuote && !isSusp
        )

        // 风险预警集合
        var warnings: [String] = []
        if !validQuote {
            warnings.append("行情异常/缺失（\(dataStatus)），暂停自动判断")
        } else if isSusp {
            warnings.append("股票停牌中")
        } else {
            if curPrice <= stopLoss { warnings.append("已触发止损价 \(String(format: "%.2f", stopLoss))") }
            else if curPrice <= stopLoss * 1.02 { warnings.append("接近止损价（距离 < 2%）") }
            if curPrice >= takeProfit1 { warnings.append("已达第一止盈位 \(String(format: "%.2f", takeProfit1))") }
            else if curPrice >= takeProfit1 * 0.985 { warnings.append("接近止盈位（距离 < 1.5%）") }
            if health.supportLevel > 0 && curPrice < health.supportLevel { warnings.append("跌破近期支撑位 \(String(format: "%.2f", health.supportLevel))") }
            if let sr = sectorRank, sr > 20 { warnings.append("所属板块热度转弱（第 \(sr) 名）") }
            if days > 5 { warnings.append("已超过 1~5 日短线计划周期（\(days)天）") }
        }

        let (tag, diagReason, nextPlan) = determineDiagnosis(
            curPrice: curPrice, stopLoss: stopLoss, tp1: takeProfit1, tp2: takeProfit2,
            floatingPct: floatingPct, holdDays: days, availQty: availQty,
            health: health, validQuote: validQuote, isSuspended: isSusp
        )

        let curReason = health.trendScore >= 18
            ? "短中期均线维持强势，持仓逻辑仍有效"
            : (health.deductReasons.first ?? "观察量价与支撑位表现")

        return UnifiedHoldingItem(
            holdingId: holdingId, sourceKind: sourceKind,
            code: code, name: name, qty: qty, availQty: availQty, frozenQty: frozenQty,
            costPrice: costPrice, fees: fees, currentPrice: curPrice, prevClose: prevClose, pctChg: pctChg,
            floatingPnl: floating, floatingPnlPct: floatingPct, todayPnl: todayPnl, todayPnlPct: todayPct,
            stopLoss: stopLoss, takeProfit1: takeProfit1, takeProfit2: takeProfit2,
            stopLossDistPct: slDist, takeProfitDistPct: tpDist,
            buyDate: buyDate, buyTime: buyTime, holdDays: days,
            buyReason: buyReason.isEmpty ? "短线量化/手动建仓" : buyReason,
            currentReason: curReason,
            estimatedRiskAmount: estRisk,
            health: health,
            diagnosisTag: tag,
            diagnosisReason: diagReason,
            riskWarnings: warnings,
            nextDayPlan: nextPlan,
            dataSource: dataSource,
            updatedAt: updatedAt,
            dataStatus: isSusp ? "停牌" : dataStatus,
            isDataNormal: validQuote && !isSusp,
            isSuspended: isSusp
        )
    }

    public func computeHealthScore(
        curPrice: Double,
        stopLoss: Double,
        holdDays: Int,
        quote: SpotQuote?,
        bars: [DailyBar],
        sectorRank: Int?,
        isDataNormal: Bool
    ) -> HoldingHealthScore {
        var deducts: [String] = []
        let inds = TechnicalIndicators.compute(bars: bars)
        let last = inds.last

        // 1. 趋势 (0~25)
        var trend = 10.0
        if let l = last, let ma5 = l.ma5, let ma10 = l.ma10, let ma20 = l.ma20 {
            if curPrice > ma5 && ma5 > ma10 && ma10 > ma20 {
                trend = 25.0
            } else if curPrice > ma20 {
                trend = 17.0
            } else {
                trend = 6.0
                deducts.append("跌破20日均线(-19)")
            }
        }

        // 2. 量价 (0~20)
        var volAmt = 10.0
        if let vr = quote?.volumeRatio ?? last?.volRatio5 {
            if vr >= 1.2 && (quote?.pctChg ?? 0) >= 0 { volAmt = 18.0 }
            else if vr >= 1.5 && (quote?.pctChg ?? 0) < -2.0 {
                volAmt = 6.0
                deducts.append("放量下跌(-14)")
            } else { volAmt = 12.0 }
        }

        // 3. 板块 (0~20)
        let sectorPts: Double
        if let r = sectorRank {
            if r <= 5 { sectorPts = 20.0 }
            else if r <= 15 { sectorPts = 14.0 }
            else {
                sectorPts = 7.0
                deducts.append("板块热度偏弱(-13)")
            }
        } else {
            sectorPts = 10.0
        }

        // 4. 资金 (0~15)
        var capPts = 8.0
        if let amt = quote?.amount {
            if amt >= 5e8 { capPts = 15.0 }
            else if amt >= 1.5e8 { capPts = 11.0 }
            else {
                capPts = 5.0
                deducts.append("成交额偏低(-10)")
            }
        }

        // 5. 风险 (0~20)
        var riskPts = 20.0
        if !isDataNormal {
            riskPts -= 12.0
            deducts.append("行情异常/停牌(-12)")
        }
        if curPrice <= stopLoss {
            riskPts -= 18.0
            deducts.append("跌破止损线(-18)")
        } else if curPrice <= stopLoss * 1.02 {
            riskPts -= 10.0
            deducts.append("接近止损线(-10)")
        }
        if holdDays > 5 {
            riskPts -= 6.0
            deducts.append("超短线持有周期(-6)")
        }
        riskPts = max(0.0, riskPts)

        let recentLows = bars.suffix(10).map(\.low).filter { $0 > 0 }
        let recentHighs = bars.suffix(10).map(\.high).filter { $0 > 0 }
        let support = MarketRules.roundPrice(recentLows.min() ?? stopLoss)
        let resistance = MarketRules.roundPrice(recentHighs.max() ?? curPrice * 1.08)

        let total = max(0.0, min(100.0, trend + volAmt + sectorPts + capPts + riskPts))
        return HoldingHealthScore(
            totalScore: (total * 10.0).rounded() / 10.0,
            trendScore: trend, volumePriceScore: volAmt, sectorScore: sectorPts,
            capitalScore: capPts, riskScore: riskPts,
            deductReasons: deducts,
            supportLevel: support,
            resistanceLevel: resistance
        )
    }

    private func determineDiagnosis(
        curPrice: Double, stopLoss: Double, tp1: Double, tp2: Double,
        floatingPct: Double, holdDays: Int, availQty: Int,
        health: HoldingHealthScore, validQuote: Bool, isSuspended: Bool
    ) -> (HoldingAIDiagnosisTag, String, String) {
        guard validQuote && !isSuspended else {
            return (.watch, "行情异常或停牌中，等待最新有效行情恢复后重新评估。", "关注复牌/行情恢复情况")
        }
        if curPrice <= stopLoss * 1.015 {
            return (.stopLossRisk, String(format: "现价 %.2f 接近或跌破止损 %.2f，风控优先。", curPrice, stopLoss),
                    availQty > 0 ? "跌破止损立即手动模拟卖出离场" : "受 T+1 限制明日开盘严守止损")
        }
        if curPrice >= tp1 {
            return (.considerTP, String(format: "现价 %.2f 已达第一止盈 %.2f（浮盈 %+.2f%%）。", curPrice, tp1, floatingPct),
                    "可分批锁定利润，余仓止损上移至成本附近")
        }
        if health.trendScore <= 8.0 {
            return (.trendWeak, "股价跌破主要均线支撑，短线趋势转弱。", "若反抽无力建议逢高减仓")
        }
        if holdDays >= 5 && floatingPct <= 1.0 {
            return (.cautiousHold, "已持有 \(holdDays) 天未见明显突破，注意时间成本。", "次日若不放量突破可考虑换股")
        }
        if health.totalScore >= 70.0 {
            return (.hold, String(format: "持仓健康分 %.0f，趋势与量价结构良好。", health.totalScore),
                    String(format: "以 %.2f 为防守线，目标 %.2f", stopLoss, tp1))
        }
        return (.cautiousHold, "当前震荡整理中，严格按止损止盈位跟踪。", "关注支撑位 \(String(format: "%.2f", health.supportLevel)) 得失")
    }

    public func rank(items: [UnifiedHoldingItem], by mode: HoldingRankMode) -> [UnifiedHoldingItem] {
        switch mode {
        case .composite:
            return items.sorted { ($0.health.totalScore + $0.floatingPnlPct) > ($1.health.totalScore + $1.floatingPnlPct) }
        case .todayPct:
            return items.sorted { $0.todayPnlPct > $1.todayPnlPct }
        case .pnlContrib:
            return items.sorted { $0.floatingPnl > $1.floatingPnl }
        case .healthScore:
            return items.sorted { $0.health.totalScore > $1.health.totalScore }
        case .highestRisk:
            return items.sorted { ($0.riskWarnings.count, $0.estimatedRiskAmount) > ($1.riskWarnings.count, $1.estimatedRiskAmount) }
        }
    }

    public func buildTradeReview(paperTrades: [PaperTradeRecord], items: [UnifiedHoldingItem], signals: [SignalHistoryRecord]) -> HoldingTradeReviewSummary {
        let closed = paperTrades.filter { $0.status == "closed" }
        let realized = closed.compactMap(\.pnl).reduce(0.0, +)
        let unrealized = items.reduce(0.0) { $0 + $1.floatingPnl }
        let wins = closed.filter { ($0.pnl ?? 0) > 0 }.count
        let losses = closed.filter { ($0.pnl ?? 0) <= 0 }.count

        var contribMap: [String: (name: String, pnl: Double)] = [:]
        for tr in closed {
            let cur = contribMap[tr.code] ?? (tr.name, 0.0)
            contribMap[tr.code] = (tr.name, cur.pnl + (tr.pnl ?? 0.0))
        }
        for it in items {
            let cur = contribMap[it.code] ?? (it.name, 0.0)
            contribMap[it.code] = (it.name, cur.pnl + it.floatingPnl)
        }
        let top = contribMap.map { ProfitContributor(code: $0.key, name: $0.value.name, pnl: MarketRules.roundPrice($0.value.pnl)) }
            .sorted { $0.pnl > $1.pnl }

        let r1 = signals.compactMap(\.ret1d)
        let r3 = signals.compactMap(\.ret3d)
        let r5 = signals.compactMap(\.ret5d)
        return HoldingTradeReviewSummary(
            realizedPnl: MarketRules.roundPrice(realized),
            unrealizedPnl: MarketRules.roundPrice(unrealized),
            winCount: wins, lossCount: losses,
            topContributors: Array(top.prefix(5)),
            horizon1dAvgPct: r1.isEmpty ? 0.0 : ((r1.reduce(0, +) / Double(r1.count) * 100.0).rounded() / 100.0),
            horizon3dAvgPct: r3.isEmpty ? 0.0 : ((r3.reduce(0, +) / Double(r3.count) * 100.0).rounded() / 100.0),
            horizon5dAvgPct: r5.isEmpty ? 0.0 : ((r5.reduce(0, +) / Double(r5.count) * 100.0).rounded() / 100.0)
        )
    }

    public func saveDiagnosisRecord(_ rec: HoldingDiagnosisRecord) {
        try? db.execute(
            "INSERT INTO holding_diagnosis_history(holding_id,code,name,diagnosis_tag,health_score,reason,risk_factors,ref_price,model_name,analyzed_at,account_type) VALUES(?,?,?,?,?,?,?,?,?,?,?)",
            params: [
                .int(rec.holdingId), .text(rec.code), .text(rec.name), .text(rec.tag.rawValue),
                .double(rec.healthScore), .text(rec.reason), .text(rec.riskFactors),
                .double(rec.refPrice), .text(rec.modelName), .text(rec.analyzedAt),
                .text(rec.accountType)
            ]
        )
    }

    public func listDiagnosisHistory(accountType: String? = nil, code: String? = nil, limit: Int = 30) -> [HoldingDiagnosisRecord] {
        let rows: [[String: Any]]
        if let at = accountType, let c = code {
            rows = (try? db.query("SELECT * FROM holding_diagnosis_history WHERE account_type=? AND code=? ORDER BY id DESC LIMIT ?", params: [.text(at), .text(c), .int(Int64(limit))])) ?? []
        } else if let at = accountType {
            rows = (try? db.query("SELECT * FROM holding_diagnosis_history WHERE account_type=? ORDER BY id DESC LIMIT ?", params: [.text(at), .int(Int64(limit))])) ?? []
        } else if let c = code {
            rows = (try? db.query("SELECT * FROM holding_diagnosis_history WHERE code=? ORDER BY id DESC LIMIT ?", params: [.text(c), .int(Int64(limit))])) ?? []
        } else {
            rows = (try? db.query("SELECT * FROM holding_diagnosis_history ORDER BY id DESC LIMIT ?", params: [.int(Int64(limit))])) ?? []
        }
        return rows.map { r in
            HoldingDiagnosisRecord(
                id: (r["id"] as? Int64) ?? 0,
                holdingId: (r["holding_id"] as? Int64) ?? 0,
                code: (r["code"] as? String) ?? "",
                name: (r["name"] as? String) ?? "",
                tag: HoldingAIDiagnosisTag(rawValue: (r["diagnosis_tag"] as? String) ?? "") ?? .watch,
                healthScore: (r["health_score"] as? Double) ?? 0.0,
                reason: (r["reason"] as? String) ?? "",
                riskFactors: (r["risk_factors"] as? String) ?? "",
                refPrice: (r["ref_price"] as? Double) ?? 0.0,
                modelName: (r["model_name"] as? String) ?? "",
                analyzedAt: (r["analyzed_at"] as? String) ?? "",
                accountType: (r["account_type"] as? String) ?? "paper"
            )
        }
    }

    private func daysBetween(from: String, to: String) -> Int {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        guard let d1 = f.date(from: String(from.prefix(10))),
              let d2 = f.date(from: String(to.prefix(10))) else {
            return 1
        }
        return Calendar.current.dateComponents([.day], from: d1, to: d2).day ?? 1
    }
}
