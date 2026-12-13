import Foundation

public struct StockInput {
    public let code: String
    public let name: String
    public let sector: String
    public let sectorRank: Int?
    public let sectorInflowRank: Int?
    public let lhbNetBuy: Double
    public let bars: [DailyBar]

    public init(
        code: String,
        name: String,
        sector: String = "",
        sectorRank: Int? = nil,
        sectorInflowRank: Int? = nil,
        lhbNetBuy: Double = 0.0,
        bars: [DailyBar]
    ) {
        self.code = MarketRules.normalizeCode(code)
        self.name = name
        self.sector = sector
        self.sectorRank = sectorRank
        self.sectorInflowRank = sectorInflowRank
        self.lhbNetBuy = lhbNetBuy
        self.bars = bars
    }
}

public struct ScreenerFilterConfig: Codable, Equatable {
    public let minPrice: Double
    public let maxPrice: Double
    public let minAmount: Double
    public let minPct: Double
    public let maxPct: Double
    public let excludeST: Bool
    public let excludeBJ: Bool
    public let excludeSTAR: Bool
    public let excludeChiNext: Bool
    public let minHistoryBars: Int
    public let maxFinalPicks: Int

    public init(
        minPrice: Double = 3.0,
        maxPrice: Double = 80.0,
        minAmount: Double = 1.5e8,
        minPct: Double = 2.0,
        maxPct: Double = 9.8,
        excludeST: Bool = true,
        excludeBJ: Bool = true,
        excludeSTAR: Bool = false,
        excludeChiNext: Bool = false,
        minHistoryBars: Int = 25,
        maxFinalPicks: Int = 5
    ) {
        self.minPrice = minPrice
        self.maxPrice = maxPrice
        self.minAmount = minAmount
        self.minPct = minPct
        self.maxPct = maxPct
        self.excludeST = excludeST
        self.excludeBJ = excludeBJ
        self.excludeSTAR = excludeSTAR
        self.excludeChiNext = excludeChiNext
        self.minHistoryBars = minHistoryBars
        self.maxFinalPicks = maxFinalPicks
    }
}

public struct SelectedCandidate: Equatable {
    public let rank: Int
    public let code: String
    public let name: String
    public let sector: String
    public let tradeDate: String
    public let close: Double
    public let pctChg: Double
    public let amount: Double
    public let scoreDetail: StockScoreDetail
    public let tradePlan: TradePlan
}

public struct SelectionResult: Equatable {
    public let candidates: [SelectedCandidate]
    public let finalPicks: [SelectedCandidate]
    public let statusMessage: String
}

/// 本地选股计算总入口（整合规则、指标、评分、风控与计划生成）
/// 目标每日 3~5 只，最多 5 只；不足允许少选或 0 只，绝不凑数。
public enum StockSelectionEngine {

    public static func select(
        stocks: [StockInput],
        filter: ScreenerFilterConfig = ScreenerFilterConfig(),
        strategy: StrategyPlanConfig = StrategyPlanConfig(),
        account: AccountRiskConfig = AccountRiskConfig(),
        fees: FeeConfig = FeeConfig()
    ) -> SelectionResult {
        var evaluated: [SelectedCandidate] = []

        for stock in stocks {
            if filter.excludeST && MarketRules.isST(name: stock.name) { continue }
            let board = MarketRules.boardOf(code: stock.code)
            if filter.excludeBJ && board == .bj { continue }
            if filter.excludeSTAR && board == .star { continue }
            if filter.excludeChiNext && board == .chinext { continue }

            guard stock.bars.count >= filter.minHistoryBars else { continue }
            let indicators = TechnicalIndicators.compute(bars: stock.bars)
            guard let last = indicators.last else { continue }

            // 停牌/异常零值过滤，避免数据缺失时产生确定性买入信号
            let bar = last.bar
            guard bar.close > 0, bar.volume > 0, bar.amount >= filter.minAmount else { continue }
            guard bar.close >= filter.minPrice && bar.close <= filter.maxPrice else { continue }

            let effectivePct = bar.pctChg ?? last.pct ?? 0.0
            guard effectivePct >= filter.minPct && effectivePct <= filter.maxPct else { continue }

            let scoreDetail = StockScorer.score(
                indicatorBar: last,
                sectorRank: stock.sectorRank,
                lhbNetBuy: stock.lhbNetBuy,
                sectorInflowRank: stock.sectorInflowRank,
                minScore: strategy.minScore
            )
            let plan = TradePlanner.buildPlan(
                indicatorBar: last,
                totalEquity: account.initialCapital,
                availCash: account.initialCapital,
                strategy: strategy,
                account: account,
                fees: fees
            )

            evaluated.append(SelectedCandidate(
                rank: 0,
                code: stock.code,
                name: stock.name,
                sector: stock.sector,
                tradeDate: bar.date,
                close: MarketRules.roundPrice(bar.close),
                pctChg: (effectivePct * 100.0).rounded() / 100.0,
                amount: bar.amount,
                scoreDetail: scoreDetail,
                tradePlan: plan
            ))
        }

        // 按 signal DESC, score DESC, amount DESC 排序
        let sorted = evaluated.sorted { a, b in
            if a.scoreDetail.hasSignal != b.scoreDetail.hasSignal {
                return a.scoreDetail.hasSignal && !b.scoreDetail.hasSignal
            }
            if a.scoreDetail.score != b.scoreDetail.score {
                return a.scoreDetail.score > b.scoreDetail.score
            }
            return a.amount > b.amount
        }.enumerated().map { idx, item in
            SelectedCandidate(
                rank: idx + 1,
                code: item.code,
                name: item.name,
                sector: item.sector,
                tradeDate: item.tradeDate,
                close: item.close,
                pctChg: item.pctChg,
                amount: item.amount,
                scoreDetail: item.scoreDetail,
                tradePlan: item.tradePlan
            )
        }

        // 严格最多 5 只，不达标不凑数，允许 <3 或 0 只
        let finalPicks = Array(
            sorted.filter { $0.scoreDetail.hasSignal && $0.scoreDetail.score >= strategy.minScore }
                .prefix(filter.maxFinalPicks)
        )

        let msg: String
        if finalPicks.isEmpty {
            msg = "今日空仓观察（无达标高胜率标的，不凑数）"
        } else {
            msg = "今日精选 \(finalPicks.count) 只（目标 3~5 只，最多 5 只）"
        }

        return SelectionResult(candidates: sorted, finalPicks: finalPicks, statusMessage: msg)
    }
}
