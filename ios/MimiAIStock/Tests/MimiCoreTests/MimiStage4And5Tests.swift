import XCTest
@testable import MimiCore

final class MimiStage4And5Tests: XCTestCase {

    func testStage4BuyRecheckAccountAlertsAndDailyReport() throws {
        let strongEnv = MarketEnvV2Result(
            assessedAt: "2026-12-14 14:30:00", regimeLabel: "强势市场", envScore: 76.0,
            suggestedMinScore: 80.0, allowEmptyPosition: false, indexSummary: "上证 3400(+1.1%)",
            totalTurnoverYi: 9500, upCount: 3500, downCount: 1200, limitUpCount: 80, limitDownCount: 5,
            brokenBoardRatePct: 12.0, sentimentNote: "真实统计", hotSectors: ["半导体(+3.2%)"], riskAdvice: "正常操作"
        )
        let weakEnv = MarketEnvV2Result(
            assessedAt: "2026-12-14 14:30:00", regimeLabel: "高风险市场", envScore: 28.0,
            suggestedMinScore: 85.0, allowEmptyPosition: true, indexSummary: "上证 3200(-2.1%)",
            totalTurnoverYi: 6000, upCount: 800, downCount: 4000, limitUpCount: 10, limitDownCount: 50,
            brokenBoardRatePct: 45.0, sentimentNote: "真实统计", hotSectors: [], riskAdvice: "建议空仓"
        )

        let okCheck = Stage4MonitoringService.recheckBuyCondition(
            code: "600519", name: "贵州茅台", currentPrice: 1500, entryLow: 1485, entryHigh: 1515,
            rewardRisk: 2.2, marketEnv: strongEnv, sectorRank: 3, hasMajorRisk: false
        )
        XCTAssertTrue(okCheck.shouldNotify)

        let blockedCheck = Stage4MonitoringService.recheckBuyCondition(
            code: "600519", name: "贵州茅台", currentPrice: 1500, entryLow: 1485, entryHigh: 1515,
            rewardRisk: 2.2, marketEnv: weakEnv, sectorRank: 3, hasMajorRisk: false
        )
        XCTAssertFalse(blockedCheck.shouldNotify)

        let paperPos = LedgerPosition(
            code: "000001", name: "平安银行", qty: 200, availQty: 200, costPrice: 10.0, lastPrice: 9.5,
            marketValue: 1900, floatingPnl: -100, floatingPnlPct: -5.0, todayChangePct: -4.0,
            weightPct: 20.0, stopLoss: 9.5, takeProfit: 11.2, holdDays: 2,
            buyDate: "2026-12-12", buyReason: "测试", riskHint: ""
        )
        let alerts = Stage4MonitoringService.evaluatePositionAlerts(positions: [paperPos], accountType: .paper)
        XCTAssertEqual(alerts.count, 1)
        XCTAssertTrue(alerts[0].detail.contains("[模拟账户]"))

        let report = Stage4MonitoringService.generateDailyReport(
            tradeDate: "2026-12-14", marketEnv: strongEnv, hotSectors: [],
            potentialPool: [], formalPicks: [], top5Reports: []
        )
        XCTAssertTrue(report.marketSummary.contains("强势市场"))
        XCTAssertFalse(report.riskWarnings.isEmpty)
    }

    func testStage5MultiRegimeOutOfSampleAndOptimizationProposals() throws {
        let db = try MimiDatabase(path: ":memory:")
        try db.execute(
            """
            INSERT INTO strategy_signals(trade_date, strategy_name, code, name, price, score, stop_loss, take_profit, market_regime, ret_3d, created_at)
            VALUES('2026-12-01', '放量突破', '600519', '贵州茅台', 1500, 85, 1420, 1650, '强势市场', 3.5, '2026-12-01 15:00:00')
            """,
            params: []
        )
        try db.execute(
            """
            INSERT INTO strategy_signals(trade_date, strategy_name, code, name, price, score, stop_loss, take_profit, market_regime, ret_3d, created_at)
            VALUES('2026-12-02', '放量突破', '000001', '平安银行', 10.0, 82, 9.5, 11.0, '弱势市场', -1.8, '2026-12-02 15:00:00')
            """,
            params: []
        )

        let buckets = Stage5BacktestValidationService.evaluateByMarketRegime(db: db, strategyName: "放量突破")
        XCTAssertEqual(buckets.count, 2)

        let oos = Stage5BacktestValidationService.outOfSampleSplitCheck(returnsChronological: [2.0, 2.5, 3.0, 1.5, -1.0, -2.0])
        XCTAssertTrue(oos.overfitRisk)

        let stats = SixStrategyEngine.performanceStats(db: db)
        let proposals = Stage5BacktestValidationService.generateOptimizationProposals(stats: stats)
        XCTAssertEqual(proposals.count, 6)
        XCTAssertTrue(proposals.allSatisfy { $0.requiresManualApproval })
    }
}
