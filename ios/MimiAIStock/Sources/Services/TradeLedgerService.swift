import Foundation

public enum TradeAccountType: String, Codable, CaseIterable, Identifiable {
    case paper = "paper"
    case live = "live"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .paper: return "模拟账户"
        case .live: return "实盘账户"
        }
    }

    public var badgeDescription: String {
        switch self {
        case .paper: return "模拟账户（虚拟资金 · 独立隔离）"
        case .live: return "实盘账户（手动录入 · 仅本地记录，不代表券商撤单）"
        }
    }
}

public enum TradeSide: String, Codable, CaseIterable {
    case buy = "buy"
    case sell = "sell"

    public var displayName: String {
        switch self {
        case .buy: return "买入"
        case .sell: return "卖出"
        }
    }
}

public enum TradeLedgerError: Error, LocalizedError, Equatable {
    case invalidInput(String)
    case insufficientCash(String)
    case insufficientPosition(String)
    case tPlusOneViolation(String)
    case replayConsistencyFailed(String)
    case recordNotFound

    public var errorDescription: String? {
        switch self {
        case .invalidInput(let m),
             .insufficientCash(let m),
             .insufficientPosition(let m),
             .tPlusOneViolation(let m),
             .replayConsistencyFailed(let m):
            return m
        case .recordNotFound:
            return "未找到对应的成交记录"
        }
    }
}

public struct TradeReviewRecord: Identifiable, Codable, Equatable {
    public let id: Int64
    public let accountType: TradeAccountType
    public let linkedTradeId: Int64
    public let sourceTradeDeleted: Bool
    public let code: String
    public let name: String
    public let tradeDate: String
    public let buyReason: String
    public let sellReason: String
    public let aiOpinion: String
    public let actualTrend: String
    public let followedPlan: Bool
    public let violatedSL: Bool
    public let matchedStrategy: Bool
    public let disciplineNote: String
    public let lessonSummary: String
    public let isDeleted: Bool
    public let deletedAt: String
    public let createdAt: String
    public let updatedAt: String
}

public struct TradeLedgerRecord: Identifiable, Codable, Equatable {
    public let id: Int64
    public let accountType: TradeAccountType
    public let code: String
    public let name: String
    public let side: TradeSide
    public let tradeDate: String
    public let tradeTime: String
    public let price: Double
    public let qty: Int
    public let amount: Double
    public let commission: Double
    public let stampTax: Double
    public let otherFees: Double
    public let totalFees: Double
    public let realizedPnl: Double
    public let realizedPnlPct: Double
    public let reason: String
    public let notes: String
    public let linkedSignalId: String
    public let linkedSafeBuyId: String
    public let stopLoss: Double
    public let takeProfit: Double
    public let reviewAIOpinion: String
    public let reviewActualTrend: String
    public let reviewFollowedPlan: Bool
    public let reviewViolatedSL: Bool
    public let reviewMatchedStrategy: Bool
    public let reviewNotes: String
    public let isDeleted: Bool
    public let deletedAt: String
    public let createdAt: String
    public let updatedAt: String
}

public enum THSCostMethod: String, Codable, CaseIterable, Equatable {
    case movingAverage = "持仓成本(移动加权)"
    case diluted = "摊薄成本(含已实现盈亏)"
}

public struct THSCalculationProfile: Codable, Equatable {
    public var costMethod: THSCostMethod = .movingAverage
    public var feeConfig: FeeConfig = FeeConfig()
    public var note: String = "同花顺可配置口径（默认移动加权持仓成本 + 含卖出费用当日盈亏；需实盘对照测试验证）"

    public init(costMethod: THSCostMethod = .movingAverage, feeConfig: FeeConfig = FeeConfig()) {
        self.costMethod = costMethod
        self.feeConfig = feeConfig
    }
}

public struct LedgerPosition: Identifiable, Equatable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let qty: Int
    public let availQty: Int
    public let costPrice: Double
    public let dilutedCostPrice: Double
    public let buyAmount: Double
    public let sellAmount: Double
    public let lastPrice: Double
    public let marketValue: Double
    public let floatingPnl: Double
    public let floatingPnlPct: Double
    public let todayChangePct: Double
    public let weightPct: Double
    public let stopLoss: Double
    public let takeProfit: Double
    public let holdDays: Int
    public let buyDate: String
    public let buyReason: String
    public let riskHint: String

    public init(
        code: String, name: String, qty: Int, availQty: Int,
        costPrice: Double, dilutedCostPrice: Double? = nil,
        buyAmount: Double = 0, sellAmount: Double = 0,
        lastPrice: Double, marketValue: Double, floatingPnl: Double, floatingPnlPct: Double,
        todayChangePct: Double, weightPct: Double, stopLoss: Double, takeProfit: Double,
        holdDays: Int, buyDate: String, buyReason: String, riskHint: String
    ) {
        self.code = code
        self.name = name
        self.qty = qty
        self.availQty = availQty
        self.costPrice = costPrice
        self.dilutedCostPrice = dilutedCostPrice ?? costPrice
        self.buyAmount = buyAmount
        self.sellAmount = sellAmount
        self.lastPrice = lastPrice
        self.marketValue = marketValue
        self.floatingPnl = floatingPnl
        self.floatingPnlPct = floatingPnlPct
        self.todayChangePct = todayChangePct
        self.weightPct = weightPct
        self.stopLoss = stopLoss
        self.takeProfit = takeProfit
        self.holdDays = holdDays
        self.buyDate = buyDate
        self.buyReason = buyReason
        self.riskHint = riskHint
    }
}

public struct LedgerEquityPoint: Identifiable, Equatable {
    public var id: String { date }
    public let date: String
    public let totalAssets: Double
    public let dayPnl: Double
    public let cumReturnPct: Double
    public let drawdownPct: Double
}

public struct MonthlyReturnStat: Identifiable, Equatable {
    public var id: String { month }
    public let month: String
    public let realizedPnl: Double
    public let tradeCount: Int
    public let winCount: Int
}

public struct PerStockPnlStat: Identifiable, Equatable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let buyCount: Int
    public let sellCount: Int
    public let realizedPnl: Double
    public let winCount: Int
}

public struct LedgerQuoteInput: Equatable {
    public let price: Double
    public let prevClose: Double
    public let exDividendPrevClose: Double?
    public let pctChg: Double
    public let isSuspended: Bool
    public let isStale: Bool
    public let updatedAt: String

    public init(
        price: Double,
        prevClose: Double = 0.0,
        exDividendPrevClose: Double? = nil,
        pctChg: Double = 0.0,
        isSuspended: Bool = false,
        isStale: Bool = false,
        updatedAt: String = ""
    ) {
        self.price = price
        self.prevClose = prevClose
        self.exDividendPrevClose = exDividendPrevClose
        self.pctChg = pctChg
        self.isSuspended = isSuspended
        self.isStale = isStale
        self.updatedAt = updatedAt
    }
}

public struct StockTodayPnlDetail: Identifiable, Equatable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let carriedQty: Int
    public let todayBuyQty: Int
    public let todaySellQty: Int
    public let endingQty: Int
    public let refPrice: Double
    public let currentPrice: Double
    public let todayRealizedPnl: Double
    public let todayHoldingPnl: Double
    public let todayFees: Double
    public let todayTotalPnl: Double
    public let formulaNote: String
    public let isDataValid: Bool
}

public struct TodayPnlBreakdown: Equatable {
    public let todayPnlAmount: Double
    public let todayPnlPct: Double
    public let todayRealizedPnl: Double
    public let todayHoldingFloatingPnl: Double
    public let todayFees: Double
    public let referenceUpdateTime: String
    public let isDataValid: Bool
    public let statusNote: String
    public let perStockDetails: [StockTodayPnlDetail]
}

public struct LedgerAccountDashboard: Equatable {
    public let accountType: TradeAccountType
    public let initialCapital: Double
    public let totalAssets: Double
    public let availableCash: Double
    public let marketValue: Double
    public let cumulativePnl: Double
    public let todayPnl: Double
    public let todayPnlDetail: TodayPnlBreakdown?
    public let totalReturnPct: Double
    public let realizedPnl: Double
    public let unrealizedPnl: Double
    public let maxDrawdownPct: Double
    public let winRatePct: Double
    public let profitFactor: Double
    public let tradeCount: Int
    public let buyCount: Int
    public let sellCount: Int
    public let maxWinStreak: Int
    public let maxLossStreak: Int
    public let currentStreak: Int
    public let cashUtilizationPct: Double
    public let positionRatioPct: Double
}

public struct TradeStatisticsReport: Equatable {
    public let dailyCurve: [LedgerEquityPoint]
    public let monthlyReturns: [MonthlyReturnStat]
    public let perStockStats: [PerStockPnlStat]
    public let buyCount: Int
    public let sellCount: Int
    public let winTradeRatioPct: Double
    public let avgWinAmount: Double
    public let avgLossAmount: Double
    public let maxSingleWin: Double
    public let maxSingleLoss: Double
    public let avgHoldDays: Double
    public let profitFactor: Double
    public let maxDrawdownPct: Double
    public let maxWinStreak: Int
    public let maxLossStreak: Int
}

public struct AccountReplayOutcome: Equatable {
    public let dashboard: LedgerAccountDashboard
    public let positions: [LedgerPosition]
    public let records: [TradeLedgerRecord]
    public let deletedRecords: [TradeLedgerRecord]
    public let statistics: TradeStatisticsReport
}

public struct OpeningPositionRecord: Identifiable, Codable, Equatable {
    public let id: Int64
    public let accountType: TradeAccountType
    public let code: String
    public let name: String
    public let qty: Int
    public let costPrice: Double
    public let entryDate: String
    public let stopLoss: Double
    public let takeProfit: Double
    public let sourceNote: String
    public let isDeleted: Bool
    public let deletedAt: String
}

public struct PositionSyncStatus: Equatable {
    public let accountType: TradeAccountType
    public let validTradeCount: Int
    public let openingPositionCount: Int
    public let currentPositionCount: Int
    public let calculatedAt: String
    public let isConsistent: Bool
    public let anomalyNote: String
    public let needsRecalculation: Bool
}

public enum CopyConflictMode: String, CaseIterable, Identifiable {
    case overwrite = "覆盖同名股票"
    case append = "追加合并持仓"
    case onlyNew = "仅同步新增股票"
    public var id: String { rawValue }
}

public enum CopyCapitalMode: String, CaseIterable, Identifiable {
    case keepExisting = "保留现有模拟初始资金"
    case addMarketValue = "将复制持仓成本计入模拟初始资金"
    public var id: String { rawValue }
}

public struct CopyHoldingRequest: Identifiable, Equatable {
    public var id: String { code }
    public let code: String
    public let name: String
    public var qty: Int
    public var costPrice: Double
    public var entryDate: String
    public var stopLoss: Double
    public var takeProfit: Double

    public init(code: String, name: String, qty: Int, costPrice: Double, entryDate: String, stopLoss: Double = 0, takeProfit: Double = 0) {
        self.code = code
        self.name = name
        self.qty = qty
        self.costPrice = costPrice
        self.entryDate = entryDate
        self.stopLoss = stopLoss
        self.takeProfit = takeProfit
    }
}

public enum TrashItemKind: String, CaseIterable, Identifiable {
    case buyTrade = "买入成交"
    case sellTrade = "卖出成交"
    case review = "交易复盘"
    case openingPosition = "期初持仓"
    case liveHolding = "实盘持仓"

    public var id: String { rawValue }
}

public struct UnifiedTrashItem: Identifiable, Equatable {
    public let id: String
    public let rawId: Int64
    public let accountType: TradeAccountType
    public let kind: TrashItemKind
    public let code: String
    public let name: String
    public let summary: String
    public let deletedAt: String
}

// MARK: - Decimal 精度工具
fileprivate func d(_ val: Double) -> Decimal {
    Decimal(string: String(format: "%.6f", val)) ?? Decimal(val)
}

fileprivate func round2(_ val: Decimal) -> Decimal {
    var input = val
    var result = Decimal()
    NSDecimalRound(&result, &input, 2, .plain)
    return result
}

fileprivate func round4(_ val: Decimal) -> Decimal {
    var input = val
    var result = Decimal()
    NSDecimalRound(&result, &input, 4, .plain)
    return result
}

fileprivate func dbl(_ val: Decimal) -> Double {
    NSDecimalNumber(decimal: val).doubleValue
}

/// 实盘与模拟双账户高精度 Decimal 账本与重算引擎
public final class TradeLedgerService {
    public let db: MimiDatabase
    private static let migratedKey = "migrated_trade_ledger_v2_done"
    private static let paperCapKey = "ledger_v2_init_cap_paper"
    private static let liveCapKey = "ledger_v2_init_cap_live"

    public init(db: MimiDatabase) {
        self.db = db
        migrateLegacyActionsIfNeeded()
    }

    public static func calculateFees(side: TradeSide, amount: Decimal, feeConfig: FeeConfig = FeeConfig()) -> (commission: Decimal, stampTax: Decimal, other: Decimal, total: Decimal) {
        let rawComm = amount * d(feeConfig.commissionRate)
        let comm = round2(max(d(feeConfig.commissionMin), rawComm))
        let tax = side == .sell ? round2(amount * d(feeConfig.stampTaxRate)) : Decimal(0)
        let other = round2(amount * d(feeConfig.transferFeeRate))
        return (comm, tax, other, round2(comm + tax + other))
    }

    // MARK: - 初始资金读写（隔离实盘与模拟，不篡改历史成交）
    public func getInitialCapital(for accountType: TradeAccountType) -> Double {
        let key = accountType == .paper ? Self.paperCapKey : Self.liveCapKey
        if let raw = try? db.getKV(key), let val = Double(raw), val > 0 {
            return val
        }
        if accountType == .paper,
           let row = (try? db.query("SELECT initial_capital FROM account WHERE id=1"))?.first,
           let cap = row["initial_capital"] as? Double, cap > 0 {
            return cap
        }
        return accountType == .paper ? 10000.0 : 100000.0
    }

    public func updateInitialCapital(accountType: TradeAccountType, newCapital: Double) throws {
        guard newCapital > 0 else {
            throw TradeLedgerError.invalidInput("初始资金必须大于 0")
        }
        let key = accountType == .paper ? Self.paperCapKey : Self.liveCapKey
        try db.setKV(key, value: String(format: "%.2f", newCapital))
        if accountType == .paper {
            try? db.execute("UPDATE account SET initial_capital=?, updated_at=? WHERE id=1",
                            params: [.double(newCapital), .text(MimiDatabase.nowString())])
        }
    }

    // MARK: - 旧数据增量迁移（仅迁移未迁移过的 user_trade_actions）
    private func migrateLegacyActionsIfNeeded() {
        if (try? db.getKV(Self.migratedKey)) == "1" { return }
        let existingCount = (try? db.query("SELECT COUNT(*) AS cnt FROM trade_ledger_v2"))?.first?["cnt"] as? Int64 ?? 0
        if existingCount == 0 {
            let legacyRows = (try? db.query("SELECT * FROM user_trade_actions ORDER BY trade_date ASC, trade_time ASC, id ASC")) ?? []
            let now = MimiDatabase.nowString()
            try? db.transaction { exec in
                for r in legacyRows {
                    let acct = (r["account_type"] as? String) == "live" ? "live" : "paper"
                    let code = MarketRules.normalizeCode((r["code"] as? String) ?? "")
                    let name = (r["name"] as? String) ?? code
                    let sideRaw = ((r["action_type"] as? String) ?? (r["action"] as? String) ?? "buy").lowercased()
                    let side = sideRaw.contains("sell") || sideRaw.contains("卖") ? "sell" : "buy"
                    let price = (r["price"] as? Double) ?? 0.0
                    let qty = Int((r["qty"] as? Int64) ?? 0)
                    let fees = (r["fees"] as? Double) ?? 0.0
                    let td = (r["trade_date"] as? String) ?? now.prefix(10).description
                    let tt = (r["trade_time"] as? String) ?? "09:30:00"
                    let notes = (r["reason"] as? String) ?? (r["notes"] as? String) ?? ""
                    guard !code.isEmpty, price > 0, qty > 0 else { continue }
                    let amt = dbl(round2(d(price) * Decimal(qty)))
                    try exec(
                        """
                        INSERT INTO trade_ledger_v2(
                            account_type, code, name, side, trade_date, trade_time,
                            price, qty, amount, commission, stamp_tax, other_fees, total_fees,
                            reason, notes, is_deleted, deleted_at, created_at, updated_at
                        ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                        """,
                        [
                            .text(acct), .text(code), .text(name), .text(side),
                            .text(td), .text(tt), .double(price), .int(Int64(qty)),
                            .double(amt), .double(fees), .double(0), .double(0), .double(fees),
                            .text("历史迁移记录"), .text(notes), .int(0), .text(""), .text(now), .text(now)
                        ]
                    )
                }
            }
        }
        try? db.setKV(Self.migratedKey, value: "1")
    }

    // MARK: - 增删改查 + 历史回放校验
    @discardableResult
    public func addTrade(
        accountType: TradeAccountType,
        code: String,
        name: String,
        side: TradeSide,
        tradeDate: String,
        tradeTime: String = "09:30:00",
        price: Double,
        qty: Int,
        customFees: Double? = nil,
        reason: String = "",
        notes: String = "",
        linkedSignalId: String = "",
        linkedSafeBuyId: String = "",
        stopLoss: Double = 0,
        takeProfit: Double = 0,
        quotes: [String: (price: Double, pctChg: Double)] = [:],
        asOfDate: String? = nil
    ) throws -> (recordId: Int64, outcome: AccountReplayOutcome) {
        let normCode = MarketRules.normalizeCode(code)
        guard !normCode.isEmpty else { throw TradeLedgerError.invalidInput("股票代码不能为空") }
        guard price > 0 else { throw TradeLedgerError.invalidInput("成交价格必须大于 0") }
        guard qty >= 100 && qty % 100 == 0 else {
            throw TradeLedgerError.invalidInput("A股委托数量必须为 100 股整数倍")
        }

        let amtDec = round2(d(price) * Decimal(qty))
        let fees = Self.calculateFees(side: side, amount: amtDec)
        let totFees = customFees.map { round2(d($0)) } ?? fees.total
        let comm = customFees != nil ? totFees : fees.commission
        let tax = customFees != nil ? Decimal(0) : fees.stampTax
        let other = customFees != nil ? Decimal(0) : fees.other
        let now = MimiDatabase.nowString()

        let candidate = TradeLedgerRecord(
            id: Int64.max,
            accountType: accountType,
            code: normCode,
            name: name.isEmpty ? normCode : name,
            side: side,
            tradeDate: tradeDate,
            tradeTime: tradeTime,
            price: price,
            qty: qty,
            amount: dbl(amtDec),
            commission: dbl(comm),
            stampTax: dbl(tax),
            otherFees: dbl(other),
            totalFees: dbl(totFees),
            realizedPnl: 0,
            realizedPnlPct: 0,
            reason: reason,
            notes: notes,
            linkedSignalId: linkedSignalId,
            linkedSafeBuyId: linkedSafeBuyId,
            stopLoss: stopLoss,
            takeProfit: takeProfit,
            reviewAIOpinion: "",
            reviewActualTrend: "",
            reviewFollowedPlan: true,
            reviewViolatedSL: false,
            reviewMatchedStrategy: true,
            reviewNotes: "",
            isDeleted: false,
            deletedAt: "",
            createdAt: now,
            updatedAt: now
        )

        // 先试跑重放校验（资金、持仓、T+1）
        var active = fetchRecords(accountType: accountType, includeDeleted: false)
        active.append(candidate)
        let evalDate = asOfDate ?? todayString()
        _ = try simulateReplay(accountType: accountType, records: active, quotes: quotes, asOfDate: evalDate)

        var insertedId: Int64 = 0
        try db.transaction { exec in
            try exec(
                """
                INSERT INTO trade_ledger_v2(
                    account_type, code, name, side, trade_date, trade_time,
                    price, qty, amount, commission, stamp_tax, other_fees, total_fees,
                    reason, notes, linked_signal_id, linked_safebuy_id, stop_loss, take_profit,
                    is_deleted, deleted_at, created_at, updated_at
                ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                """,
                [
                    .text(accountType.rawValue), .text(normCode), .text(candidate.name), .text(side.rawValue),
                    .text(tradeDate), .text(tradeTime), .double(price), .int(Int64(qty)),
                    .double(candidate.amount), .double(candidate.commission), .double(candidate.stampTax),
                    .double(candidate.otherFees), .double(candidate.totalFees),
                    .text(reason), .text(notes), .text(linkedSignalId), .text(linkedSafeBuyId),
                    .double(stopLoss), .double(takeProfit),
                    .int(0), .text(""), .text(now), .text(now)
                ]
            )
        }
        if let lastRow = (try? db.query("SELECT id FROM trade_ledger_v2 ORDER BY id DESC LIMIT 1"))?.first,
           let lid = lastRow["id"] as? Int64 {
            insertedId = lid
        }
        let outcome = replayAccount(accountType: accountType, quotes: quotes, asOfDate: evalDate)
        return (insertedId, outcome)
    }

    public func updateTrade(
        _ updated: TradeLedgerRecord,
        quotes: [String: (price: Double, pctChg: Double)] = [:],
        asOfDate: String? = nil
    ) throws -> AccountReplayOutcome {
        guard updated.price > 0 else { throw TradeLedgerError.invalidInput("成交价格必须大于 0") }
        guard updated.qty >= 100 && updated.qty % 100 == 0 else {
            throw TradeLedgerError.invalidInput("A股数量必须为 100 股整数倍")
        }
        let amtDec = round2(d(updated.price) * Decimal(updated.qty))
        let fees = Self.calculateFees(side: updated.side, amount: amtDec)
        let totFees = updated.totalFees > 0 ? round2(d(updated.totalFees)) : fees.total

        var active = fetchRecords(accountType: updated.accountType, includeDeleted: false)
        guard let idx = active.firstIndex(where: { $0.id == updated.id }) else {
            throw TradeLedgerError.recordNotFound
        }
        active[idx] = updated
        let evalDate = asOfDate ?? todayString()
        _ = try simulateReplay(accountType: updated.accountType, records: active, quotes: quotes, asOfDate: evalDate)

        try db.execute(
            """
            UPDATE trade_ledger_v2 SET
                code=?, name=?, side=?, trade_date=?, trade_time=?,
                price=?, qty=?, amount=?, total_fees=?,
                reason=?, notes=?, stop_loss=?, take_profit=?,
                review_ai_opinion=?, review_actual_trend=?, review_followed_plan=?,
                review_violated_sl=?, review_matched_strategy=?, review_notes=?,
                updated_at=?
            WHERE id=? AND account_type=?
            """,
            params: [
                .text(MarketRules.normalizeCode(updated.code)), .text(updated.name), .text(updated.side.rawValue),
                .text(updated.tradeDate), .text(updated.tradeTime),
                .double(updated.price), .int(Int64(updated.qty)), .double(dbl(amtDec)), .double(dbl(totFees)),
                .text(updated.reason), .text(updated.notes), .double(updated.stopLoss), .double(updated.takeProfit),
                .text(updated.reviewAIOpinion), .text(updated.reviewActualTrend),
                .int(updated.reviewFollowedPlan ? 1 : 0),
                .int(updated.reviewViolatedSL ? 1 : 0),
                .int(updated.reviewMatchedStrategy ? 1 : 0),
                .text(updated.reviewNotes),
                .text(MimiDatabase.nowString()),
                .int(updated.id), .text(updated.accountType.rawValue)
            ]
        )
        return replayAccount(accountType: updated.accountType, quotes: quotes, asOfDate: evalDate)
    }

    /// 软删除成交记录（先校验剩余记录的重放合法性，防止持仓不足/现金异常）
    public func softDeleteTrade(
        id: Int64,
        accountType: TradeAccountType,
        quotes: [String: (price: Double, pctChg: Double)] = [:],
        asOfDate: String? = nil
    ) throws -> AccountReplayOutcome {
        let active = fetchRecords(accountType: accountType, includeDeleted: false)
        guard active.contains(where: { $0.id == id }) else {
            throw TradeLedgerError.recordNotFound
        }
        let remaining = active.filter { $0.id != id }
        let evalDate = asOfDate ?? todayString()
        _ = try simulateReplay(accountType: accountType, records: remaining, quotes: quotes, asOfDate: evalDate)

        let now = MimiDatabase.nowString()
        try db.execute(
            "UPDATE trade_ledger_v2 SET is_deleted=1, deleted_at=?, updated_at=? WHERE id=? AND account_type=?",
            params: [.text(now), .text(now), .int(id), .text(accountType.rawValue)]
        )
        // 关联复盘：保留复盘记录，但明确标记来源成交记录已删除
        try? db.execute(
            "UPDATE trade_reviews_v2 SET source_trade_deleted=1, updated_at=? WHERE linked_trade_id=? AND account_type=?",
            params: [.text(now), .int(id), .text(accountType.rawValue)]
        )
        return replayAccount(accountType: accountType, quotes: quotes, asOfDate: evalDate)
    }

    /// 撤销软删除并重算账户状态
    public func restoreTrade(
        id: Int64,
        accountType: TradeAccountType,
        quotes: [String: (price: Double, pctChg: Double)] = [:],
        asOfDate: String? = nil
    ) throws -> AccountReplayOutcome {
        let all = fetchRecords(accountType: accountType, includeDeleted: true)
        guard let target = all.first(where: { $0.id == id && $0.isDeleted }) else {
            throw TradeLedgerError.recordNotFound
        }
        var restored = fetchRecords(accountType: accountType, includeDeleted: false)
        restored.append(target)
        let evalDate = asOfDate ?? todayString()
        _ = try simulateReplay(accountType: accountType, records: restored, quotes: quotes, asOfDate: evalDate)

        let now = MimiDatabase.nowString()
        try db.execute(
            "UPDATE trade_ledger_v2 SET is_deleted=0, deleted_at='', updated_at=? WHERE id=? AND account_type=?",
            params: [.text(now), .int(id), .text(accountType.rawValue)]
        )
        try? db.execute(
            "UPDATE trade_reviews_v2 SET source_trade_deleted=0, updated_at=? WHERE linked_trade_id=? AND account_type=?",
            params: [.text(now), .int(id), .text(accountType.rawValue)]
        )
        return replayAccount(accountType: accountType, quotes: quotes, asOfDate: evalDate)
    }

    public func replayAccount(
        accountType: TradeAccountType,
        quotes: [String: (price: Double, pctChg: Double)] = [:],
        asOfDate: String? = nil
    ) -> AccountReplayOutcome {
        let active = fetchRecords(accountType: accountType, includeDeleted: false)
        let deleted = fetchRecords(accountType: accountType, includeDeleted: true).filter { $0.isDeleted }
        let evalDate = asOfDate ?? todayString()
        if let ok = try? simulateReplay(accountType: accountType, records: active, quotes: quotes, asOfDate: evalDate) {
            return AccountReplayOutcome(
                dashboard: ok.dashboard,
                positions: ok.positions,
                records: ok.records,
                deletedRecords: deleted,
                statistics: ok.statistics
            )
        }
        // 兜底空状态（仅在极端异常外部导入数据时触发）
        let initCap = getInitialCapital(for: accountType)
        let emptyDash = LedgerAccountDashboard(
            accountType: accountType, initialCapital: initCap, totalAssets: initCap,
            availableCash: initCap, marketValue: 0, cumulativePnl: 0, todayPnl: 0, todayPnlDetail: nil,
            totalReturnPct: 0, realizedPnl: 0, unrealizedPnl: 0, maxDrawdownPct: 0,
            winRatePct: 0, profitFactor: 0, tradeCount: active.count,
            buyCount: active.filter { $0.side == .buy }.count,
            sellCount: active.filter { $0.side == .sell }.count,
            maxWinStreak: 0, maxLossStreak: 0, currentStreak: 0,
            cashUtilizationPct: 0, positionRatioPct: 0
        )
        let emptyStats = TradeStatisticsReport(
            dailyCurve: [], monthlyReturns: [], perStockStats: [],
            buyCount: 0, sellCount: 0, winTradeRatioPct: 0, avgWinAmount: 0,
            avgLossAmount: 0, maxSingleWin: 0, maxSingleLoss: 0, avgHoldDays: 0,
            profitFactor: 0, maxDrawdownPct: 0, maxWinStreak: 0, maxLossStreak: 0
        )
        return AccountReplayOutcome(dashboard: emptyDash, positions: [], records: active, deletedRecords: deleted, statistics: emptyStats)
    }

    // MARK: - 核心时间序重放算法
    private struct LotPositionState {
        var code: String
        var name: String
        var qty: Int = 0
        var costTotal: Decimal = 0
        var totalBuyAmt: Decimal = 0
        var totalSellNet: Decimal = 0
        var buyLots: [(date: String, qty: Int)] = []
        var firstBuyDate: String = ""
        var stopLoss: Double = 0
        var takeProfit: Double = 0
        var buyReason: String = ""
        var lastPrice: Double = 0
    }

    /// 统一高精度账户今日盈亏计算（排除当日存/取资金干扰，正确处理昨日持仓、当日买入、部分/全部卖出、分红除权、停牌、缺失前收与过期行情）
    public func computeTodayPnlBreakdown(
        accountType: TradeAccountType,
        quoteInputs: [String: LedgerQuoteInput],
        asOfDate: String
    ) -> TodayPnlBreakdown {
        let openings = fetchOpeningPositions(accountType: accountType, includeDeleted: false)
        let records = fetchRecords(accountType: accountType, includeDeleted: false)
        return Self.computeTodayPnlBreakdownFromData(
            openings: openings,
            records: records,
            quoteInputs: quoteInputs,
            asOfDate: asOfDate
        )
    }

    public static func computeTodayPnlBreakdownFromData(
        openings: [OpeningPositionRecord],
        records: [TradeLedgerRecord],
        quoteInputs: [String: LedgerQuoteInput],
        asOfDate: String
    ) -> TodayPnlBreakdown {
        var carriedMap: [String: (name: String, qty: Int)] = [:]
        for op in openings where op.entryDate < asOfDate {
            let c = MarketRules.normalizeCode(op.code)
            var cur = carriedMap[c] ?? (op.name, 0)
            cur.qty += op.qty
            carriedMap[c] = cur
        }
        let sorted = records.sorted {
            if $0.tradeDate != $1.tradeDate { return $0.tradeDate < $1.tradeDate }
            if $0.tradeTime != $1.tradeTime { return $0.tradeTime < $1.tradeTime }
            return $0.id < $1.id
        }
        for r in sorted where r.tradeDate < asOfDate {
            let c = MarketRules.normalizeCode(r.code)
            var cur = carriedMap[c] ?? (r.name, 0)
            if r.side == .buy { cur.qty += r.qty } else { cur.qty = max(0, cur.qty - r.qty) }
            carriedMap[c] = cur
        }

        // 统计今日成交
        var todayBuys: [String: (name: String, qty: Int, amt: Decimal, fees: Decimal)] = [:]
        var todaySells: [String: (name: String, qty: Int, amt: Decimal, fees: Decimal)] = [:]
        for r in sorted where r.tradeDate == asOfDate {
            let c = MarketRules.normalizeCode(r.code)
            if r.side == .buy {
                var b = todayBuys[c] ?? (r.name, 0, Decimal(0), Decimal(0))
                b.qty += r.qty
                b.amt += round2(d(r.price) * Decimal(r.qty))
                b.fees += round2(d(r.totalFees))
                todayBuys[c] = b
            } else {
                var s = todaySells[c] ?? (r.name, 0, Decimal(0), Decimal(0))
                s.qty += r.qty
                s.amt += round2(d(r.price) * Decimal(r.qty))
                s.fees += round2(d(r.totalFees))
                todaySells[c] = s
            }
        }

        let allCodes = Set(carriedMap.keys.filter { (carriedMap[$0]?.qty ?? 0) > 0 })
            .union(todayBuys.keys)
            .union(todaySells.keys)
            .sorted()

        var totRealized = Decimal(0)
        var totHoldingFloat = Decimal(0)
        var totFees = Decimal(0)
        var totDenom = Decimal(0)
        var allValid = true
        var invalidNotes: [String] = []
        var latestUpd = ""
        var details: [StockTodayPnlDetail] = []

        for code in allCodes {
            let carriedQty = carriedMap[code]?.qty ?? 0
            let bInfo = todayBuys[code]
            let sInfo = todaySells[code]
            let bQty = bInfo?.qty ?? 0
            let sQty = sInfo?.qty ?? 0
            let bAmt = bInfo?.amt ?? Decimal(0)
            let sAmt = sInfo?.amt ?? Decimal(0)
            let fees = (bInfo?.fees ?? Decimal(0)) + (sInfo?.fees ?? Decimal(0))
            let endingQty = max(0, carriedQty + bQty - sQty)
            let name = carriedMap[code]?.name ?? bInfo?.name ?? sInfo?.name ?? code

            let q = quoteInputs[code]
            if let u = q?.updatedAt, !u.isEmpty, u > latestUpd { latestUpd = u }

            let curPrice = q?.price ?? 0.0
            let explicitRef = q?.exDividendPrevClose ?? q?.prevClose ?? 0.0
            let refPrice: Double
            if explicitRef > 0 {
                refPrice = explicitRef
            } else if let q, q.price > 0, q.pctChg != 0 {
                refPrice = q.price / (1.0 + q.pctChg / 100.0)
            } else {
                refPrice = 0.0
            }

            var stockValid = true
            var noteParts: [String] = []
            if q?.isStale == true {
                stockValid = false
                noteParts.append("行情已过期")
            }
            if q?.isSuspended == true {
                stockValid = false
                noteParts.append("停牌")
            }
            if carriedQty > 0 && refPrice <= 0 {
                stockValid = false
                noteParts.append("缺少前收盘价")
            }
            if endingQty > 0 && curPrice <= 0 {
                stockValid = false
                noteParts.append("缺少最新价")
            }

            if !stockValid {
                allValid = false
                invalidNotes.append("\(code)(\(noteParts.joined(separator: "/")))")
                details.append(StockTodayPnlDetail(
                    code: code, name: name, carriedQty: carriedQty,
                    todayBuyQty: bQty, todaySellQty: sQty, endingQty: endingQty,
                    refPrice: refPrice, currentPrice: curPrice,
                    todayRealizedPnl: 0, todayHoldingPnl: 0, todayFees: dbl(fees), todayTotalPnl: 0,
                    formulaNote: "数据不足/暂不可计算：\(noteParts.joined(separator: "、"))",
                    isDataValid: false
                ))
                continue
            }

            // 准确拆分：
            // 1) 今日卖出部分的实现价格盈亏（先卖出昨仓按 refPrice，超出昨仓的日内部分按今日买入均价）
            let soldFromCarried = min(carriedQty, sQty)
            let remainingCarried = carriedQty - soldFromCarried
            let realizedOnCarried = round2(sAmt - (Decimal(soldFromCarried) * d(refPrice)))
            // 简化精确总公式：总今日盈亏 = endingQty*curPrice - carriedQty*refPrice + sAmt - bAmt - fees
            let endVal = round2(Decimal(endingQty) * d(curPrice))
            let startVal = round2(Decimal(carriedQty) * d(refPrice))
            let totalStockPnl = round2(endVal - startVal + sAmt - bAmt - fees)

            // 拆分展示：持仓今日浮动盈亏 = remainingCarried*(curPrice - refPrice) + max(0, endingQty - remainingCarried)*(curPrice - todayBuyAvg)
            let carriedFloat = round2(Decimal(remainingCarried) * (d(curPrice) - d(refPrice)))
            let todayBoughtHeldQty = max(0, endingQty - remainingCarried)
            let todayBuyAvg = bQty > 0 ? (bAmt / Decimal(bQty)) : Decimal(0)
            let todayBoughtFloat = round2(Decimal(todayBoughtHeldQty) * (d(curPrice) - todayBuyAvg))
            let holdingFloat = round2(carriedFloat + todayBoughtFloat)
            let realizedPart = round2(totalStockPnl - holdingFloat + fees)
            let _ = realizedOnCarried

            totRealized += realizedPart
            totHoldingFloat += holdingFloat
            totFees += fees
            totDenom += (startVal + bAmt)

            let fNote = String(format: "昨持%d股(参考%.2f)+今买%d-今卖%d=终持%d股(现价%.2f) · 含费¥%.2f",
                               carriedQty, refPrice, bQty, sQty, endingQty, curPrice, dbl(fees))
            details.append(StockTodayPnlDetail(
                code: code, name: name, carriedQty: carriedQty,
                todayBuyQty: bQty, todaySellQty: sQty, endingQty: endingQty,
                refPrice: refPrice, currentPrice: curPrice,
                todayRealizedPnl: dbl(realizedPart),
                todayHoldingPnl: dbl(holdingFloat),
                todayFees: dbl(fees),
                todayTotalPnl: dbl(totalStockPnl),
                formulaNote: fNote,
                isDataValid: true
            ))
        }

        let totPnl = round2(totRealized + totHoldingFloat - totFees)
        let totPct = totDenom > 0 ? dbl(round2((totPnl / totDenom) * Decimal(100))) : 0.0
        let status = allCodes.isEmpty
            ? "今日无持仓与成交"
            : (allValid ? "数据有效" : "数据不足：\(invalidNotes.joined(separator: "、"))")

        return TodayPnlBreakdown(
            todayPnlAmount: dbl(totPnl),
            todayPnlPct: totPct,
            todayRealizedPnl: dbl(totRealized),
            todayHoldingFloatingPnl: dbl(totHoldingFloat),
            todayFees: dbl(totFees),
            referenceUpdateTime: latestUpd.isEmpty ? MimiDatabase.nowString() : latestUpd,
            isDataValid: allValid,
            statusNote: status,
            perStockDetails: details
        )
    }

    public func replayAccount(
        accountType: TradeAccountType,
        quoteInputs: [String: LedgerQuoteInput],
        asOfDate: String? = nil
    ) -> AccountReplayOutcome {
        let simple: [String: (price: Double, pctChg: Double)] = quoteInputs.mapValues { ($0.price, $0.pctChg) }
        let base = replayAccount(accountType: accountType, quotes: simple, asOfDate: asOfDate)
        let evalDate = asOfDate ?? todayString()
        let breakdown = computeTodayPnlBreakdown(accountType: accountType, quoteInputs: quoteInputs, asOfDate: evalDate)
        let d0 = base.dashboard
        let updatedDash = LedgerAccountDashboard(
            accountType: d0.accountType, initialCapital: d0.initialCapital,
            totalAssets: d0.totalAssets, availableCash: d0.availableCash,
            marketValue: d0.marketValue, cumulativePnl: d0.cumulativePnl,
            todayPnl: breakdown.todayPnlAmount, todayPnlDetail: breakdown,
            totalReturnPct: d0.totalReturnPct, realizedPnl: d0.realizedPnl,
            unrealizedPnl: d0.unrealizedPnl, maxDrawdownPct: d0.maxDrawdownPct,
            winRatePct: d0.winRatePct, profitFactor: d0.profitFactor,
            tradeCount: d0.tradeCount, buyCount: d0.buyCount, sellCount: d0.sellCount,
            maxWinStreak: d0.maxWinStreak, maxLossStreak: d0.maxLossStreak,
            currentStreak: d0.currentStreak, cashUtilizationPct: d0.cashUtilizationPct,
            positionRatioPct: d0.positionRatioPct
        )
        return AccountReplayOutcome(
            dashboard: updatedDash, positions: base.positions,
            records: base.records, deletedRecords: base.deletedRecords,
            statistics: base.statistics
        )
    }

    private func simulateReplay(
        accountType: TradeAccountType,
        records rawRecords: [TradeLedgerRecord],
        quotes: [String: (price: Double, pctChg: Double)],
        asOfDate: String
    ) throws -> AccountReplayOutcome {
        let sorted = rawRecords.sorted {
            if $0.tradeDate != $1.tradeDate { return $0.tradeDate < $1.tradeDate }
            if $0.tradeTime != $1.tradeTime { return $0.tradeTime < $1.tradeTime }
            return $0.id < $1.id
        }

        let initCapDec = d(getInitialCapital(for: accountType))
        var cashDec = initCapDec
        var posMap: [String: LotPositionState] = [:]
        var openingCostDec = Decimal(0)

        // 先加载期初库存（如从实盘复制的期初持仓或手动补录的期初库存，不伪装成当天真实成交）
        let openings = fetchOpeningPositions(accountType: accountType, includeDeleted: false)
        for op in openings {
            let normCode = MarketRules.normalizeCode(op.code)
            let costTot = round2(d(op.costPrice) * Decimal(op.qty))
            openingCostDec += costTot
            var st = posMap[normCode] ?? LotPositionState(code: normCode, name: op.name)
            if st.firstBuyDate.isEmpty || op.entryDate < st.firstBuyDate { st.firstBuyDate = op.entryDate }
            st.qty += op.qty
            st.costTotal = round2(st.costTotal + costTot)
            st.totalBuyAmt = round2(st.totalBuyAmt + costTot)
            st.buyLots.append((op.entryDate, op.qty))
            if op.stopLoss > 0 { st.stopLoss = op.stopLoss }
            if op.takeProfit > 0 { st.takeProfit = op.takeProfit }
            if st.buyReason.isEmpty { st.buyReason = op.sourceNote }
            st.lastPrice = op.costPrice
            posMap[normCode] = st
        }
        var realizedTotalDec = Decimal(0)
        var computedRecords: [TradeLedgerRecord] = []

        var sellPnls: [Decimal] = []
        var holdDaysList: [Int] = []
        var monthlyMap: [String: (pnl: Decimal, count: Int, wins: Int)] = [:]
        var perStockMap: [String: (name: String, buys: Int, sells: Int, pnl: Decimal, wins: Int)] = [:]
        var dailyTotalMap: [String: Decimal] = [:]

        for rec in sorted {
            let recCode = MarketRules.normalizeCode(rec.code)
            let priceDec = d(rec.price)
            let qtyDec = Decimal(rec.qty)
            let amtDec = round2(priceDec * qtyDec)
            let feesDec = round2(d(rec.totalFees))
            var ps = perStockMap[recCode] ?? (rec.name, 0, 0, Decimal(0), 0)

            if rec.side == .buy {
                let totalCost = amtDec + feesDec
                if cashDec < totalCost {
                    throw TradeLedgerError.insufficientCash(
                        String(format: "%@ 买入 %@ 需资金 ¥%.2f，当前可用现金仅 ¥%.2f", rec.tradeDate, recCode, dbl(totalCost), dbl(cashDec))
                    )
                }
                cashDec = round2(cashDec - totalCost)
                var st = posMap[recCode] ?? LotPositionState(code: recCode, name: rec.name)
                if st.firstBuyDate.isEmpty { st.firstBuyDate = rec.tradeDate }
                st.qty += rec.qty
                st.costTotal = round2(st.costTotal + totalCost)
                st.totalBuyAmt = round2(st.totalBuyAmt + totalCost)
                st.buyLots.append((rec.tradeDate, rec.qty))
                if rec.stopLoss > 0 { st.stopLoss = rec.stopLoss }
                if rec.takeProfit > 0 { st.takeProfit = rec.takeProfit }
                if !rec.reason.isEmpty { st.buyReason = rec.reason }
                st.lastPrice = rec.price
                posMap[recCode] = st

                ps.buys += 1
                perStockMap[recCode] = ps
                computedRecords.append(rec)
            } else {
                guard var st = posMap[recCode], st.qty >= rec.qty else {
                    let curQty = posMap[recCode]?.qty ?? 0
                    throw TradeLedgerError.insufficientPosition(
                        "\(rec.tradeDate) 卖出 \(recCode) \(rec.qty) 股失败：当时仅持有 \(curQty) 股"
                    )
                }
                // A 股 T+1 校验：买入日期必须严格早于卖出日期
                let t1Avail = st.buyLots.filter { $0.date < rec.tradeDate }.reduce(0) { $0 + $1.qty }
                if t1Avail < rec.qty {
                    throw TradeLedgerError.tPlusOneViolation(
                        "\(rec.tradeDate) 卖出 \(recCode) \(rec.qty) 股违反 T+1 规则：当日可卖仅 \(t1Avail) 股"
                    )
                }

                let avgUnitCost = st.qty > 0 ? (st.costTotal / Decimal(st.qty)) : Decimal(0)
                let soldCostBasis = round2(avgUnitCost * qtyDec)
                let netProceeds = round2(amtDec - feesDec)
                let pnlDec = round2(netProceeds - soldCostBasis)
                let pnlPct = soldCostBasis > 0 ? dbl(round2((pnlDec / soldCostBasis) * Decimal(100))) : 0.0

                cashDec = round2(cashDec + netProceeds)
                realizedTotalDec = round2(realizedTotalDec + pnlDec)

                // FIFO 扣减可卖批次
                var leftToDeduct = rec.qty
                for i in st.buyLots.indices where st.buyLots[i].date < rec.tradeDate && leftToDeduct > 0 {
                    let take = min(st.buyLots[i].qty, leftToDeduct)
                    st.buyLots[i].qty -= take
                    leftToDeduct -= take
                }
                st.buyLots.removeAll { $0.qty <= 0 }
                st.qty -= rec.qty
                st.costTotal = round2(max(Decimal(0), st.costTotal - soldCostBasis))
                st.totalSellNet = round2(st.totalSellNet + netProceeds)
                st.lastPrice = rec.price
                if st.qty == 0 {
                    let hd = daysBetween(st.firstBuyDate, rec.tradeDate)
                    holdDaysList.append(max(1, hd))
                    posMap.removeValue(forKey: recCode)
                } else {
                    posMap[recCode] = st
                }

                sellPnls.append(pnlDec)
                let monthKey = String(rec.tradeDate.prefix(7))
                var ms = monthlyMap[monthKey] ?? (Decimal(0), 0, 0)
                ms.pnl = round2(ms.pnl + pnlDec)
                ms.count += 1
                if pnlDec > 0 { ms.wins += 1 }
                monthlyMap[monthKey] = ms

                ps.sells += 1
                ps.pnl = round2(ps.pnl + pnlDec)
                if pnlDec > 0 { ps.wins += 1 }
                perStockMap[recCode] = ps

                let updatedRec = TradeLedgerRecord(
                    id: rec.id, accountType: rec.accountType, code: rec.code, name: rec.name,
                    side: rec.side, tradeDate: rec.tradeDate, tradeTime: rec.tradeTime,
                    price: rec.price, qty: rec.qty, amount: rec.amount,
                    commission: rec.commission, stampTax: rec.stampTax,
                    otherFees: rec.otherFees, totalFees: rec.totalFees,
                    realizedPnl: dbl(pnlDec), realizedPnlPct: pnlPct,
                    reason: rec.reason, notes: rec.notes,
                    linkedSignalId: rec.linkedSignalId, linkedSafeBuyId: rec.linkedSafeBuyId,
                    stopLoss: rec.stopLoss, takeProfit: rec.takeProfit,
                    reviewAIOpinion: rec.reviewAIOpinion, reviewActualTrend: rec.reviewActualTrend,
                    reviewFollowedPlan: rec.reviewFollowedPlan, reviewViolatedSL: rec.reviewViolatedSL,
                    reviewMatchedStrategy: rec.reviewMatchedStrategy, reviewNotes: rec.reviewNotes,
                    isDeleted: rec.isDeleted, deletedAt: rec.deletedAt,
                    createdAt: rec.createdAt, updatedAt: rec.updatedAt
                )
                computedRecords.append(updatedRec)
            }

            // 记录该交易日结束时的账户估算净值（现金 + 按当时最近价格计算的持仓市值）
            var mvAtDate = Decimal(0)
            for (_, p) in posMap {
                mvAtDate += round2(d(p.lastPrice) * Decimal(p.qty))
            }
            dailyTotalMap[rec.tradeDate] = round2(cashDec + mvAtDate)
        }

        // 计算当前持仓、总市值、未实现盈亏、今日盈亏
        var positions: [LedgerPosition] = []
        var totalMVDec = Decimal(0)
        var totalCostDec = Decimal(0)
        var todayPnlDec = Decimal(0)

        for (_, st) in posMap.sorted(by: { $0.key < $1.key }) {
            let qInfo = quotes[st.code]
            let curPrice = (qInfo?.price ?? 0) > 0 ? qInfo!.price : st.lastPrice
            let pctChg = qInfo?.pctChg ?? 0.0
            let mvDec = round2(d(curPrice) * Decimal(st.qty))
            totalMVDec += mvDec
            totalCostDec += st.costTotal
            if pctChg != 0 {
                let prevClose = curPrice / (1.0 + pctChg / 100.0)
                todayPnlDec += round2((d(curPrice) - d(prevClose)) * Decimal(st.qty))
            }
        }

        let totalAssetsDec = round2(cashDec + totalMVDec)
        for (_, st) in posMap.sorted(by: { $0.key < $1.key }) {
            let qInfo = quotes[st.code]
            let curPrice = (qInfo?.price ?? 0) > 0 ? qInfo!.price : st.lastPrice
            let pctChg = qInfo?.pctChg ?? 0.0
            let mvDec = round2(d(curPrice) * Decimal(st.qty))
            let floatDec = round2(mvDec - st.costTotal)
            let floatPct = st.costTotal > 0 ? dbl(round2((floatDec / st.costTotal) * Decimal(100))) : 0.0
            let costUnit = st.qty > 0 ? dbl(round4(st.costTotal / Decimal(st.qty))) : 0.0
            let dilutedUnit = st.qty > 0 ? dbl(round4((st.totalBuyAmt - st.totalSellNet) / Decimal(st.qty))) : 0.0
            let avail = st.buyLots.filter { $0.date < asOfDate }.reduce(0) { $0 + $1.qty }
            let weight = totalAssetsDec > 0 ? dbl(round2((mvDec / totalAssetsDec) * Decimal(100))) : 0.0
            let hd = max(0, daysBetween(st.firstBuyDate, asOfDate))
            let riskHint: String
            if st.stopLoss > 0 && curPrice <= st.stopLoss {
                riskHint = "已触及止损线，注意纪律执行"
            } else if avail == 0 {
                riskHint = "今日买入受 T+1 限制，明日方可卖出"
            } else if weight >= 45.0 {
                riskHint = "单一持仓占比偏高，注意集中度风险"
            } else {
                riskHint = "持仓结构正常"
            }
            positions.append(LedgerPosition(
                code: st.code, name: st.name, qty: st.qty, availQty: avail,
                costPrice: costUnit, dilutedCostPrice: dilutedUnit,
                buyAmount: dbl(st.totalBuyAmt), sellAmount: dbl(st.totalSellNet),
                lastPrice: curPrice, marketValue: dbl(mvDec),
                floatingPnl: dbl(floatDec), floatingPnlPct: floatPct,
                todayChangePct: pctChg, weightPct: weight,
                stopLoss: st.stopLoss, takeProfit: st.takeProfit,
                holdDays: hd, buyDate: st.firstBuyDate, buyReason: st.buyReason,
                riskHint: riskHint
            ))
        }

        dailyTotalMap[asOfDate] = totalAssetsDec

        // 统计曲线、最大回撤、连胜/连亏、胜率、盈亏比
        var dailyCurve: [LedgerEquityPoint] = []
        var peak = initCapDec
        var maxDD = Decimal(0)
        var prevTotal = initCapDec
        for date in dailyTotalMap.keys.sorted() {
            let tot = dailyTotalMap[date] ?? initCapDec
            if tot > peak { peak = tot }
            let dd = peak > 0 ? round2(((peak - tot) / peak) * Decimal(100)) : Decimal(0)
            if dd > maxDD { maxDD = dd }
            let cumRet = initCapDec > 0 ? round2(((tot - initCapDec) / initCapDec) * Decimal(100)) : Decimal(0)
            let dayPnl = round2(tot - prevTotal)
            prevTotal = tot
            dailyCurve.append(LedgerEquityPoint(
                date: date, totalAssets: dbl(tot), dayPnl: dbl(dayPnl),
                cumReturnPct: dbl(cumRet), drawdownPct: dbl(dd)
            ))
        }

        let wins = sellPnls.filter { $0 > 0 }
        let losses = sellPnls.filter { $0 <= 0 }
        let winSum = wins.reduce(Decimal(0), +)
        let lossSumAbs = abs(losses.reduce(Decimal(0), +))
        let winRate = sellPnls.isEmpty ? 0.0 : dbl(round2(Decimal(wins.count) * Decimal(100) / Decimal(sellPnls.count)))
        let pf: Double = lossSumAbs > 0 ? dbl(round2(winSum / lossSumAbs)) : (wins.isEmpty ? 0.0 : 9.9)
        let avgWin = wins.isEmpty ? 0.0 : dbl(round2(winSum / Decimal(wins.count)))
        let avgLoss = losses.isEmpty ? 0.0 : dbl(round2(lossSumAbs / Decimal(losses.count)))
        let maxWin = wins.map { dbl($0) }.max() ?? 0.0
        let maxLoss = losses.map { dbl($0) }.min() ?? 0.0
        let avgHold = holdDaysList.isEmpty ? 0.0 : (Double(holdDaysList.reduce(0, +)) / Double(holdDaysList.count) * 10.0).rounded() / 10.0

        var maxWinStreak = 0, maxLossStreak = 0, curWin = 0, curLoss = 0, lastStreak = 0
        for p in sellPnls {
            if p > 0 {
                curWin += 1; curLoss = 0
                if curWin > maxWinStreak { maxWinStreak = curWin }
                lastStreak = curWin
            } else {
                curLoss += 1; curWin = 0
                if curLoss > maxLossStreak { maxLossStreak = curLoss }
                lastStreak = -curLoss
            }
        }

        let unrealizedDec = round2(totalMVDec - totalCostDec)
        let baselineCapDec = round2(initCapDec + openingCostDec)
        let cumPnlDec = round2(totalAssetsDec - baselineCapDec)
        let totalRetPct = baselineCapDec > 0 ? dbl(round2((cumPnlDec / baselineCapDec) * Decimal(100))) : 0.0
        let posRatio = totalAssetsDec > 0 ? dbl(round2((totalMVDec / totalAssetsDec) * Decimal(100))) : 0.0
        let cashUtil = initCapDec > 0 ? dbl(round2((totalMVDec / initCapDec) * Decimal(100))) : 0.0

        let buyCnt = computedRecords.filter { $0.side == .buy }.count
        let sellCnt = computedRecords.filter { $0.side == .sell }.count

        let simpleInputs = Dictionary(uniqueKeysWithValues: quotes.map { k, v in
            (k, LedgerQuoteInput(price: v.price, pctChg: v.pctChg))
        })
        let breakdown = Self.computeTodayPnlBreakdownFromData(
            openings: openings, records: sorted, quoteInputs: simpleInputs, asOfDate: asOfDate
        )

        let dashboard = LedgerAccountDashboard(
            accountType: accountType,
            initialCapital: dbl(initCapDec),
            totalAssets: dbl(totalAssetsDec),
            availableCash: dbl(cashDec),
            marketValue: dbl(totalMVDec),
            cumulativePnl: dbl(cumPnlDec),
            todayPnl: breakdown.todayPnlAmount,
            todayPnlDetail: breakdown,
            totalReturnPct: totalRetPct,
            realizedPnl: dbl(realizedTotalDec),
            unrealizedPnl: dbl(unrealizedDec),
            maxDrawdownPct: dbl(maxDD),
            winRatePct: winRate,
            profitFactor: pf,
            tradeCount: computedRecords.count,
            buyCount: buyCnt,
            sellCount: sellCnt,
            maxWinStreak: maxWinStreak,
            maxLossStreak: maxLossStreak,
            currentStreak: lastStreak,
            cashUtilizationPct: cashUtil,
            positionRatioPct: posRatio
        )

        let monthlyList = monthlyMap.keys.sorted(by: >).map { m in
            let v = monthlyMap[m]!
            return MonthlyReturnStat(month: m, realizedPnl: dbl(v.pnl), tradeCount: v.count, winCount: v.wins)
        }
        let perStockList = perStockMap.map { k, v in
            PerStockPnlStat(code: k, name: v.name, buyCount: v.buys, sellCount: v.sells, realizedPnl: dbl(v.pnl), winCount: v.wins)
        }.sorted { $0.realizedPnl > $1.realizedPnl }

        let stats = TradeStatisticsReport(
            dailyCurve: dailyCurve,
            monthlyReturns: monthlyList,
            perStockStats: perStockList,
            buyCount: buyCnt,
            sellCount: sellCnt,
            winTradeRatioPct: winRate,
            avgWinAmount: avgWin,
            avgLossAmount: avgLoss,
            maxSingleWin: maxWin,
            maxSingleLoss: maxLoss,
            avgHoldDays: avgHold,
            profitFactor: pf,
            maxDrawdownPct: dbl(maxDD),
            maxWinStreak: maxWinStreak,
            maxLossStreak: maxLossStreak
        )

        return AccountReplayOutcome(
            dashboard: dashboard,
            positions: positions,
            records: computedRecords.reversed(), // 展示按最新倒序
            deletedRecords: [],
            statistics: stats
        )
    }

    public func fetchRecords(accountType: TradeAccountType, includeDeleted: Bool) -> [TradeLedgerRecord] {
        let sql = includeDeleted
            ? "SELECT * FROM trade_ledger_v2 WHERE account_type=? ORDER BY trade_date DESC, trade_time DESC, id DESC"
            : "SELECT * FROM trade_ledger_v2 WHERE account_type=? AND is_deleted=0 ORDER BY trade_date DESC, trade_time DESC, id DESC"
        let rows = (try? db.query(sql, params: [.text(accountType.rawValue)])) ?? []
        return rows.map { r in
            TradeLedgerRecord(
                id: (r["id"] as? Int64) ?? 0,
                accountType: TradeAccountType(rawValue: (r["account_type"] as? String) ?? "paper") ?? .paper,
                code: (r["code"] as? String) ?? "",
                name: (r["name"] as? String) ?? "",
                side: TradeSide(rawValue: (r["side"] as? String) ?? "buy") ?? .buy,
                tradeDate: (r["trade_date"] as? String) ?? "",
                tradeTime: (r["trade_time"] as? String) ?? "09:30:00",
                price: (r["price"] as? Double) ?? 0.0,
                qty: Int((r["qty"] as? Int64) ?? 0),
                amount: (r["amount"] as? Double) ?? 0.0,
                commission: (r["commission"] as? Double) ?? 0.0,
                stampTax: (r["stamp_tax"] as? Double) ?? 0.0,
                otherFees: (r["other_fees"] as? Double) ?? 0.0,
                totalFees: (r["total_fees"] as? Double) ?? 0.0,
                realizedPnl: (r["realized_pnl"] as? Double) ?? 0.0,
                realizedPnlPct: (r["realized_pnl_pct"] as? Double) ?? 0.0,
                reason: (r["reason"] as? String) ?? "",
                notes: (r["notes"] as? String) ?? "",
                linkedSignalId: (r["linked_signal_id"] as? String) ?? "",
                linkedSafeBuyId: (r["linked_safebuy_id"] as? String) ?? "",
                stopLoss: (r["stop_loss"] as? Double) ?? 0.0,
                takeProfit: (r["take_profit"] as? Double) ?? 0.0,
                reviewAIOpinion: (r["review_ai_opinion"] as? String) ?? "",
                reviewActualTrend: (r["review_actual_trend"] as? String) ?? "",
                reviewFollowedPlan: ((r["review_followed_plan"] as? Int64) ?? 1) == 1,
                reviewViolatedSL: ((r["review_violated_sl"] as? Int64) ?? 0) == 1,
                reviewMatchedStrategy: ((r["review_matched_strategy"] as? Int64) ?? 1) == 1,
                reviewNotes: (r["review_notes"] as? String) ?? "",
                isDeleted: ((r["is_deleted"] as? Int64) ?? 0) == 1,
                deletedAt: (r["deleted_at"] as? String) ?? "",
                createdAt: (r["created_at"] as? String) ?? "",
                updatedAt: (r["updated_at"] as? String) ?? ""
            )
        }
    }

    // MARK: - 独立交易复盘记录（删除复盘绝不影响成交、持仓、现金或盈亏）
    @discardableResult
    public func addReview(
        accountType: TradeAccountType,
        linkedTradeId: Int64 = 0,
        code: String,
        name: String,
        tradeDate: String,
        buyReason: String = "",
        sellReason: String = "",
        aiOpinion: String = "",
        actualTrend: String = "",
        followedPlan: Bool = true,
        violatedSL: Bool = false,
        matchedStrategy: Bool = true,
        disciplineNote: String = "",
        lessonSummary: String = ""
    ) throws -> Int64 {
        let normCode = MarketRules.normalizeCode(code)
        guard !normCode.isEmpty else { throw TradeLedgerError.invalidInput("股票代码不能为空") }
        let now = MimiDatabase.nowString()
        try db.execute(
            """
            INSERT INTO trade_reviews_v2(
                account_type, linked_trade_id, source_trade_deleted, code, name, trade_date,
                buy_reason, sell_reason, ai_opinion, actual_trend,
                followed_plan, violated_sl, matched_strategy,
                discipline_note, lesson_summary, is_deleted, deleted_at, created_at, updated_at
            ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """,
            params: [
                .text(accountType.rawValue), .int(linkedTradeId), .int(0),
                .text(normCode), .text(name.isEmpty ? normCode : name), .text(tradeDate),
                .text(buyReason), .text(sellReason), .text(aiOpinion), .text(actualTrend),
                .int(followedPlan ? 1 : 0), .int(violatedSL ? 1 : 0), .int(matchedStrategy ? 1 : 0),
                .text(disciplineNote), .text(lessonSummary), .int(0), .text(""), .text(now), .text(now)
            ]
        )
        let row = (try? db.query("SELECT id FROM trade_reviews_v2 ORDER BY id DESC LIMIT 1"))?.first
        return (row?["id"] as? Int64) ?? 0
    }

    public func fetchReviews(accountType: TradeAccountType, includeDeleted: Bool = false) -> [TradeReviewRecord] {
        let sql = includeDeleted
            ? "SELECT * FROM trade_reviews_v2 WHERE account_type=? ORDER BY trade_date DESC, id DESC"
            : "SELECT * FROM trade_reviews_v2 WHERE account_type=? AND is_deleted=0 ORDER BY trade_date DESC, id DESC"
        let rows = (try? db.query(sql, params: [.text(accountType.rawValue)])) ?? []
        return rows.map { r in
            TradeReviewRecord(
                id: (r["id"] as? Int64) ?? 0,
                accountType: TradeAccountType(rawValue: (r["account_type"] as? String) ?? "paper") ?? .paper,
                linkedTradeId: (r["linked_trade_id"] as? Int64) ?? 0,
                sourceTradeDeleted: ((r["source_trade_deleted"] as? Int64) ?? 0) == 1,
                code: (r["code"] as? String) ?? "",
                name: (r["name"] as? String) ?? "",
                tradeDate: (r["trade_date"] as? String) ?? "",
                buyReason: (r["buy_reason"] as? String) ?? "",
                sellReason: (r["sell_reason"] as? String) ?? "",
                aiOpinion: (r["ai_opinion"] as? String) ?? "",
                actualTrend: (r["actual_trend"] as? String) ?? "",
                followedPlan: ((r["followed_plan"] as? Int64) ?? 1) == 1,
                violatedSL: ((r["violated_sl"] as? Int64) ?? 0) == 1,
                matchedStrategy: ((r["matched_strategy"] as? Int64) ?? 1) == 1,
                disciplineNote: (r["discipline_note"] as? String) ?? "",
                lessonSummary: (r["lesson_summary"] as? String) ?? "",
                isDeleted: ((r["is_deleted"] as? Int64) ?? 0) == 1,
                deletedAt: (r["deleted_at"] as? String) ?? "",
                createdAt: (r["created_at"] as? String) ?? "",
                updatedAt: (r["updated_at"] as? String) ?? ""
            )
        }
    }

    public func softDeleteReview(id: Int64, accountType: TradeAccountType) throws {
        let rows = (try? db.query("SELECT id FROM trade_reviews_v2 WHERE id=? AND account_type=? AND is_deleted=0", params: [.int(id), .text(accountType.rawValue)])) ?? []
        guard !rows.isEmpty else { throw TradeLedgerError.recordNotFound }
        let now = MimiDatabase.nowString()
        try db.execute(
            "UPDATE trade_reviews_v2 SET is_deleted=1, deleted_at=?, updated_at=? WHERE id=? AND account_type=?",
            params: [.text(now), .text(now), .int(id), .text(accountType.rawValue)]
        )
    }

    public func restoreReview(id: Int64, accountType: TradeAccountType) throws {
        let rows = (try? db.query("SELECT id FROM trade_reviews_v2 WHERE id=? AND account_type=? AND is_deleted=1", params: [.int(id), .text(accountType.rawValue)])) ?? []
        guard !rows.isEmpty else { throw TradeLedgerError.recordNotFound }
        let now = MimiDatabase.nowString()
        try db.execute(
            "UPDATE trade_reviews_v2 SET is_deleted=0, deleted_at='', updated_at=? WHERE id=? AND account_type=?",
            params: [.text(now), .int(id), .text(accountType.rawValue)]
        )
    }

    private func todayString() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return f.string(from: Date())
    }

    private func daysBetween(_ d1: String, _ d2: String) -> Int {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        guard let a = f.date(from: d1), let b = f.date(from: d2) else { return 0 }
        return max(0, Int(b.timeIntervalSince(a) / 86400.0))
    }

    // MARK: - 期初持仓、实盘复制到模拟、持仓同步检查
    public func fetchOpeningPositions(accountType: TradeAccountType, includeDeleted: Bool = false) -> [OpeningPositionRecord] {
        let sql = includeDeleted
            ? "SELECT * FROM opening_positions_v2 WHERE account_type=? ORDER BY entry_date DESC, id DESC"
            : "SELECT * FROM opening_positions_v2 WHERE account_type=? AND is_deleted=0 ORDER BY entry_date DESC, id DESC"
        let rows = (try? db.query(sql, params: [.text(accountType.rawValue)])) ?? []
        return rows.map { r in
            OpeningPositionRecord(
                id: (r["id"] as? Int64) ?? 0,
                accountType: TradeAccountType(rawValue: (r["account_type"] as? String) ?? "paper") ?? .paper,
                code: (r["code"] as? String) ?? "",
                name: (r["name"] as? String) ?? "",
                qty: Int((r["qty"] as? Int64) ?? 0),
                costPrice: (r["cost_price"] as? Double) ?? 0.0,
                entryDate: (r["entry_date"] as? String) ?? "",
                stopLoss: (r["stop_loss"] as? Double) ?? 0.0,
                takeProfit: (r["take_profit"] as? Double) ?? 0.0,
                sourceNote: (r["source_note"] as? String) ?? "",
                isDeleted: ((r["is_deleted"] as? Int64) ?? 0) == 1,
                deletedAt: (r["deleted_at"] as? String) ?? ""
            )
        }
    }

    @discardableResult
    public func addOpeningPosition(
        accountType: TradeAccountType,
        code: String,
        name: String,
        qty: Int,
        costPrice: Double,
        entryDate: String,
        stopLoss: Double = 0,
        takeProfit: Double = 0,
        sourceNote: String = "手动补录期初持仓"
    ) throws -> Int64 {
        let normCode = MarketRules.normalizeCode(code)
        guard !normCode.isEmpty else { throw TradeLedgerError.invalidInput("股票代码不能为空") }
        guard qty >= 100 && qty % 100 == 0 else { throw TradeLedgerError.invalidInput("期初持仓数量必须为 100 股整数倍") }
        guard costPrice > 0 else { throw TradeLedgerError.invalidInput("成本价必须大于 0") }
        let now = MimiDatabase.nowString()
        try db.execute(
            """
            INSERT INTO opening_positions_v2(
                account_type, code, name, qty, cost_price, entry_date,
                stop_loss, take_profit, source_note, is_deleted, deleted_at, created_at, updated_at
            ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
            """,
            params: [
                .text(accountType.rawValue), .text(normCode), .text(name.isEmpty ? normCode : name),
                .int(Int64(qty)), .double(costPrice), .text(entryDate),
                .double(stopLoss), .double(takeProfit), .text(sourceNote),
                .int(0), .text(""), .text(now), .text(now)
            ]
        )
        let row = (try? db.query("SELECT id FROM opening_positions_v2 ORDER BY id DESC LIMIT 1"))?.first
        return (row?["id"] as? Int64) ?? 0
    }

    public func copyLiveHoldingsToPaper(
        items: [CopyHoldingRequest],
        conflictMode: CopyConflictMode,
        capitalMode: CopyCapitalMode,
        quotes: [String: (price: Double, pctChg: Double)] = [:],
        asOfDate: String? = nil
    ) throws -> (copiedCount: Int, skippedCount: Int, outcome: AccountReplayOutcome) {
        let existingPaperOpenings = fetchOpeningPositions(accountType: .paper, includeDeleted: false)
        let existingCodes = Set(existingPaperOpenings.map { $0.code })
        let now = MimiDatabase.nowString()
        var copied = 0
        var skipped = 0
        var addedCost = 0.0

        try db.transaction { exec in
            for item in items {
                let norm = MarketRules.normalizeCode(item.code)
                guard !norm.isEmpty, item.qty >= 100, item.qty % 100 == 0, item.costPrice > 0 else {
                    skipped += 1
                    continue
                }
                if existingCodes.contains(norm) {
                    switch conflictMode {
                    case .onlyNew:
                        skipped += 1
                        continue
                    case .overwrite:
                        try exec("UPDATE opening_positions_v2 SET is_deleted=1, deleted_at=?, updated_at=? WHERE account_type='paper' AND code=? AND is_deleted=0",
                                 [.text(now), .text(now), .text(norm)])
                    case .append:
                        break
                    }
                }
                try exec(
                    """
                    INSERT INTO opening_positions_v2(
                        account_type, code, name, qty, cost_price, entry_date,
                        stop_loss, take_profit, source_note, is_deleted, deleted_at, created_at, updated_at
                    ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
                    """,
                    [
                        .text("paper"), .text(norm), .text(item.name.isEmpty ? norm : item.name),
                        .int(Int64(item.qty)), .double(item.costPrice), .text(item.entryDate),
                        .double(item.stopLoss), .double(item.takeProfit), .text("从实盘复制期初持仓"),
                        .int(0), .text(""), .text(now), .text(now)
                    ]
                )
                copied += 1
                addedCost += Double(item.qty) * item.costPrice
            }
        }

        if capitalMode == .addMarketValue && addedCost > 0 {
            let curCap = getInitialCapital(for: .paper)
            try updateInitialCapital(accountType: .paper, newCapital: curCap + addedCost)
        }

        let outcome = replayAccount(accountType: .paper, quotes: quotes, asOfDate: asOfDate)
        return (copied, skipped, outcome)
    }

    public func checkSyncStatus(
        accountType: TradeAccountType,
        quotes: [String: (price: Double, pctChg: Double)] = [:],
        asOfDate: String? = nil
    ) -> PositionSyncStatus {
        let activeTrades = fetchRecords(accountType: accountType, includeDeleted: false)
        let openings = fetchOpeningPositions(accountType: accountType, includeDeleted: false)
        let evalDate = asOfDate ?? todayString()
        let now = MimiDatabase.nowString()
        do {
            let outcome = try simulateReplay(accountType: accountType, records: activeTrades, quotes: quotes, asOfDate: evalDate)
            return PositionSyncStatus(
                accountType: accountType,
                validTradeCount: activeTrades.count,
                openingPositionCount: openings.count,
                currentPositionCount: outcome.positions.count,
                calculatedAt: now,
                isConsistent: true,
                anomalyNote: "有效成交与期初持仓重放校验通过",
                needsRecalculation: false
            )
        } catch {
            return PositionSyncStatus(
                accountType: accountType,
                validTradeCount: activeTrades.count,
                openingPositionCount: openings.count,
                currentPositionCount: 0,
                calculatedAt: now,
                isConsistent: false,
                anomalyNote: error.localizedDescription,
                needsRecalculation: true
            )
        }
    }

    // MARK: - 统一垃圾桶（支持分类筛选、单条/批量恢复、单条/批量彻底删除、一键清空）
    public func fetchAllTrashItems(
        accountFilter: TradeAccountType? = nil,
        kindFilter: TrashItemKind? = nil
    ) -> [UnifiedTrashItem] {
        var list: [UnifiedTrashItem] = []

        // 1. 软删除的成交记录
        for acct in TradeAccountType.allCases {
            if let af = accountFilter, af != acct { continue }
            let delTrades = fetchRecords(accountType: acct, includeDeleted: true).filter { $0.isDeleted }
            for t in delTrades {
                let k: TrashItemKind = t.side == .buy ? .buyTrade : .sellTrade
                if let kf = kindFilter, kf != k { continue }
                list.append(UnifiedTrashItem(
                    id: "trade_\(t.id)", rawId: t.id, accountType: acct, kind: k,
                    code: t.code, name: t.name,
                    summary: String(format: "%@ %d股 @ %.2f (%@)", t.side.displayName, t.qty, t.price, t.tradeDate),
                    deletedAt: t.deletedAt
                ))
            }

            // 2. 软删除的复盘记录
            if kindFilter == nil || kindFilter == .review {
                let delRevs = fetchReviews(accountType: acct, includeDeleted: true).filter { $0.isDeleted }
                for r in delRevs {
                    list.append(UnifiedTrashItem(
                        id: "review_\(r.id)", rawId: r.id, accountType: acct, kind: .review,
                        code: r.code, name: r.name,
                        summary: "复盘(\(r.tradeDate))：\(r.lessonSummary.isEmpty ? r.buyReason : r.lessonSummary)",
                        deletedAt: r.deletedAt
                    ))
                }
            }

            // 3. 软删除的期初持仓
            if kindFilter == nil || kindFilter == .openingPosition {
                let delOps = fetchOpeningPositions(accountType: acct, includeDeleted: true).filter { $0.isDeleted }
                for op in delOps {
                    list.append(UnifiedTrashItem(
                        id: "opening_\(op.id)", rawId: op.id, accountType: acct, kind: .openingPosition,
                        code: op.code, name: op.name,
                        summary: String(format: "%d股 · 成本 %.2f (%@)", op.qty, op.costPrice, op.sourceNote),
                        deletedAt: op.deletedAt
                    ))
                }
            }
        }

        // 4. 软删除的实盘持仓（user_holdings）
        if (accountFilter == nil || accountFilter == .live) && (kindFilter == nil || kindFilter == .liveHolding) {
            let rows = (try? db.query("SELECT * FROM user_holdings WHERE account_type='live' AND status='deleted' ORDER BY deleted_at DESC")) ?? []
            for r in rows {
                let hid = (r["id"] as? Int64) ?? 0
                let code = (r["code"] as? String) ?? ""
                let name = (r["name"] as? String) ?? code
                let qty = Int((r["qty"] as? Int64) ?? 0)
                let cost = (r["cost_price"] as? Double) ?? 0.0
                let delAt = (r["deleted_at"] as? String) ?? ""
                list.append(UnifiedTrashItem(
                    id: "liveholding_\(hid)", rawId: hid, accountType: .live, kind: .liveHolding,
                    code: code, name: name,
                    summary: String(format: "实盘持仓 %d股 · 成本 %.2f", qty, cost),
                    deletedAt: delAt
                ))
            }
        }

        return list.sorted { $0.deletedAt > $1.deletedAt }
    }

    public func restoreTrashItem(_ item: UnifiedTrashItem, quotes: [String: (price: Double, pctChg: Double)] = [:]) throws {
        switch item.kind {
        case .buyTrade, .sellTrade:
            _ = try restoreTrade(id: item.rawId, accountType: item.accountType, quotes: quotes)
        case .review:
            try restoreReview(id: item.rawId, accountType: item.accountType)
        case .openingPosition:
            let now = MimiDatabase.nowString()
            try db.execute("UPDATE opening_positions_v2 SET is_deleted=0, deleted_at='', updated_at=? WHERE id=?",
                           params: [.text(now), .int(item.rawId)])
        case .liveHolding:
            try db.execute("UPDATE user_holdings SET status='open', deleted_at='' WHERE id=?", params: [.int(item.rawId)])
        }
    }

    public func hardDeleteTrashItem(_ item: UnifiedTrashItem) throws {
        switch item.kind {
        case .buyTrade, .sellTrade:
            try db.execute("DELETE FROM trade_ledger_v2 WHERE id=? AND is_deleted=1", params: [.int(item.rawId)])
        case .review:
            try db.execute("DELETE FROM trade_reviews_v2 WHERE id=? AND is_deleted=1", params: [.int(item.rawId)])
        case .openingPosition:
            try db.execute("DELETE FROM opening_positions_v2 WHERE id=? AND is_deleted=1", params: [.int(item.rawId)])
        case .liveHolding:
            try db.execute("DELETE FROM user_holdings WHERE id=? AND status='deleted'", params: [.int(item.rawId)])
        }
    }

    public func batchRestoreTrashItems(_ items: [UnifiedTrashItem], quotes: [String: (price: Double, pctChg: Double)] = [:]) throws {
        for item in items {
            try restoreTrashItem(item, quotes: quotes)
        }
    }

    public func batchHardDeleteTrashItems(_ items: [UnifiedTrashItem]) throws {
        for item in items {
            try hardDeleteTrashItem(item)
        }
    }

    public func emptyTrash(accountFilter: TradeAccountType? = nil) throws {
        let items = fetchAllTrashItems(accountFilter: accountFilter)
        try batchHardDeleteTrashItems(items)
    }
}
