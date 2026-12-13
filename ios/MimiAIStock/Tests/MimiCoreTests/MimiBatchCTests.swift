import XCTest
@testable import MimiCore

final class MimiBatchCTests: XCTestCase {

    func testPaperTradingT1LimitAndSeparation() throws {
        let db = try MimiDatabase(path: ":memory:")
        let engine = PaperTradingEngine(db: db)

        let s0 = engine.summary()
        XCTAssertEqual(s0.initialCapital, 10000.0, accuracy: 1e-6)
        XCTAssertEqual(s0.cash, 10000.0, accuracy: 1e-6)

        // 1. 涨停拒买
        let luBuy = engine.submitBuy(
            code: "000001", name: "平安银行", price: 11.00, prevClose: 10.00, volume: 1e6,
            stopLoss: 9.5, takeProfit: 12.0, tradeDate: "2026-12-10"
        )
        XCTAssertFalse(luBuy.ok, "涨停禁止买入")

        // 2. 正常买入（2% 风险 + 100 股整数倍）
        let okBuy = engine.submitBuy(
            code: "000001", name: "平安银行", price: 10.00, prevClose: 9.80, volume: 1e6,
            stopLoss: 9.50, takeProfit: 11.00, tradeDate: "2026-12-10"
        )
        XCTAssertTrue(okBuy.ok, okBuy.message)
        let pos = engine.listPositions()
        XCTAssertEqual(pos.count, 1)
        XCTAssertEqual(pos[0].availQty, 0, "T+1 当日可卖数量必须为 0")
        XCTAssertEqual(pos[0].qty % 100, 0)

        // 3. 防重复买入
        let dupBuy = engine.submitBuy(
            code: "000001", name: "平安银行", price: 10.00, prevClose: 9.80, volume: 1e6,
            stopLoss: 9.50, takeProfit: 11.00, tradeDate: "2026-12-10"
        )
        XCTAssertFalse(dupBuy.ok, "禁止重复持仓")

        // 4. T+1 当日卖出被拒
        let sameDaySell = engine.submitSell(
            code: "000001", price: 10.50, prevClose: 10.00, volume: 1e6, tradeDate: "2026-12-10"
        )
        XCTAssertFalse(sameDaySell.ok, "当日买入不可卖出")

        // 5. 推进到次交易日 -> 解锁 T+1 -> 跌停拒卖 -> 正常止盈卖出
        engine.rollTradingDay(currentDate: "2026-12-11")
        XCTAssertEqual(engine.listPositions()[0].availQty, pos[0].qty)

        let ldSell = engine.submitSell(
            code: "000001", price: 9.00, prevClose: 10.00, volume: 1e6, tradeDate: "2026-12-11"
        )
        XCTAssertFalse(ldSell.ok, "跌停禁止卖出")

        let okSell = engine.submitSell(
            code: "000001", price: 11.00, prevClose: 10.00, volume: 1e6, tradeDate: "2026-12-11"
        )
        XCTAssertTrue(okSell.ok, okSell.message)
        XCTAssertTrue(engine.listPositions().isEmpty)
        XCTAssertGreaterThan(engine.summary().realizedPnl, 0)

        // 6. 验证与 user_holdings / signal_history 严格分离
        let advisor = PositionAdvisorService(db: db)
        let addRes = advisor.addHolding(code: "600519", name: "贵州茅台", buyPrice: 1500.0, qty: 100, buyDate: "2026-12-11")
        XCTAssertTrue(addRes.ok)
        XCTAssertEqual(advisor.listHoldings().count, 1)
        XCTAssertEqual(engine.listPositions().count, 0, "个人持仓不得混入模拟持仓")

        let parsed = PositionAdvisorService.parseHoldingText("持仓 002594 比亚迪 成本 25.60 数量 300")
        XCTAssertEqual(parsed.code, "002594")
        XCTAssertEqual(parsed.price ?? 0, 25.60, accuracy: 1e-4)
        XCTAssertEqual(parsed.qty, 300)
    }
}
