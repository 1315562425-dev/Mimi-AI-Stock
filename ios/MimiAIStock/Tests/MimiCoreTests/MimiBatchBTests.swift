import XCTest
@testable import MimiCore

final class MimiBatchBTests: XCTestCase {

    func testSectorScoringParity() {
        let sectors = [
            SectorQuote(name: "半导体", boardCode: "BK01", pctChg: 4.5, turnover: 5.0, upCount: 80, downCount: 20, leader: "中芯国际", leaderPct: 9.2),
            SectorQuote(name: "银行", boardCode: "BK02", pctChg: 0.5, turnover: 1.0, upCount: 20, downCount: 20, leader: "招商银行", leaderPct: 1.1),
            SectorQuote(name: "医药", boardCode: "BK03", pctChg: -1.0, turnover: 2.0, upCount: 10, downCount: 90, leader: "恒瑞医药", leaderPct: 0.2),
        ]
        let inflows = ["半导体": 20e8, "银行": 2e8, "医药": -5e8]
        let scored = SectorScoring.score(sectors: sectors, inflowMap: inflows)
        XCTAssertEqual(scored.count, 3)
        XCTAssertEqual(scored[0].name, "半导体")
        XCTAssertEqual(scored[0].rank, 1)
        // 半导体: pct=1.0*50 + flow=1.0*30 + breadth=(80/100)*20 = 96.0
        XCTAssertEqual(scored[0].strength, 96.0, accuracy: 1e-4)
        // 银行: pct=(2/3)*50=33.333 + flow=(2/3)*30=20.0 + breadth=10.0 = 63.33
        XCTAssertEqual(scored[1].strength, 63.33, accuracy: 1e-2)
    }

    func testAutopilotStateMachineAtoG() {
        // State F: below stopLoss
        let fState = AutopilotEngine.evaluatePreBuyState(
            refClose: 10.0, currentPrice: 9.2, prevClose: 10.0,
            code: "000001", name: "平安银行",
            entryLow: 9.9, entryHigh: 10.2, stopLoss: 9.5, takeProfit: 11.0
        )
        XCTAssertEqual(fState.stateCode, .F)
        XCTAssertEqual(fState.qty, 0)

        // State D: above entryHigh (no chasing)
        let dState = AutopilotEngine.evaluatePreBuyState(
            refClose: 10.0, currentPrice: 10.5, prevClose: 10.0,
            code: "000001", name: "平安银行",
            entryLow: 9.9, entryHigh: 10.2, stopLoss: 9.5, takeProfit: 11.0
        )
        XCTAssertEqual(dState.stateCode, .D)

        // State E: below entryLow but above stopLoss
        let eState = AutopilotEngine.evaluatePreBuyState(
            refClose: 10.0, currentPrice: 9.7, prevClose: 10.0,
            code: "000001", name: "平安银行",
            entryLow: 9.9, entryHigh: 10.2, stopLoss: 9.5, takeProfit: 11.0
        )
        XCTAssertEqual(eState.stateCode, .E)

        // State C: realtime breakout inside entry zone
        let cState = AutopilotEngine.evaluatePreBuyState(
            refClose: 10.0, currentPrice: 10.16, prevClose: 10.0,
            code: "000001", name: "平安银行",
            entryLow: 9.9, entryHigh: 10.2, stopLoss: 9.5, takeProfit: 11.0,
            marketAllow: true, dataUsable: true, dataStatus: "实时"
        )
        XCTAssertEqual(cState.stateCode, .C)
        XCTAssertGreaterThanOrEqual(cState.qty, 100)

        // State G: data unusable
        let gState = AutopilotEngine.evaluatePreBuyState(
            refClose: 10.0, currentPrice: 10.0, prevClose: 10.0,
            code: "000001", name: "平安银行",
            entryLow: 9.9, entryHigh: 10.2, stopLoss: 9.5, takeProfit: 11.0,
            dataUsable: false, dataStatus: "缺失"
        )
        XCTAssertEqual(gState.stateCode, .G)
    }

    func testSignalTrackerSavesTop20Separately() throws {
        let db = try MimiDatabase(path: ":memory:")
        let repo = MarketRepository(db: db)
        let tracker = SignalTrackerService(repo: repo, db: db)

        let plan = TradePlan(
            refClose: 10.0, atr14: 0.3, entryLow: 9.9, entryHigh: 10.2,
            breakoutPrice: 10.15, pullbackPrice: 9.9, stopLoss: 9.5, takeProfit: 11.0,
            stopPct: 5.0, rewardRisk: 2.0, invalidCondition: "跌破9.5",
            suggestedQty: 200, estimatedBuyFee: 5.0, maxPlannedLoss: 140.0
        )
        let score = StockScoreDetail(
            score: 82.0, hasSignal: true, reasons: ["均线多头"], riskHints: [], noBuyReason: "",
            subScores: SubScores(trend: 20, volAmt: 18, sector: 14, fundFlow: 15, pattern: 15, riskDeduct: 0),
            scoreDisclaimer: "评分不等于上涨概率"
        )
        let cand = SelectedCandidate(
            rank: 1, code: "000001", name: "平安银行", sector: "银行", tradeDate: "2026-12-11",
            close: 10.0, pctChg: 3.5, amount: 5e8, scoreDetail: score, tradePlan: plan
        )

        let saved = tracker.saveDailySignals(candidates: [cand], dataSource: "eastmoney", dataTime: "2026-12-11 15:00:00")
        XCTAssertEqual(saved, 1)
        // 重复保存幂等
        XCTAssertEqual(tracker.saveDailySignals(candidates: [cand], dataSource: "eastmoney", dataTime: "2026-12-11 15:00:00"), 0)

        let hist = tracker.queryHistory()
        XCTAssertEqual(hist.count, 1)
        XCTAssertEqual(hist[0].code, "000001")
        XCTAssertEqual(hist[0].trackStatus, "pending")
    }
}
