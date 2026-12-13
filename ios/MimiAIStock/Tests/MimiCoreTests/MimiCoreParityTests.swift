import XCTest
@testable import MimiCore

private struct ParityFixture: Codable {
    let id: String
    let code: String
    let name: String
    let sectorRank: Int?
    let sectorInflowRank: Int?
    let lhbNetBuy: Double
    let bars: [DailyBar]
    let expected: ExpectedOutput
}

private struct ExpectedSubScores: Codable {
    let trend: Double
    let volAmt: Double
    let sector: Double
    let fundFlow: Double
    let pattern: Double
    let riskDeduct: Double
}

private struct ExpectedOutput: Codable {
    let board: String
    let isST: Bool
    let limitPct: Double
    let limitUpPrice: Double
    let limitDownPrice: Double
    let ma5: Double?
    let ma10: Double?
    let ma20: Double?
    let ma60: Double?
    let volRatio5: Double?
    let dif: Double?
    let dea: Double?
    let macd: Double?
    let rsi14: Double?
    let atr14: Double?
    let k: Double?
    let d: Double?
    let j: Double?
    let bollUp: Double?
    let bollMid: Double?
    let bollLow: Double?
    let score: Double
    let hasSignal: Bool
    let subScores: ExpectedSubScores
    let entryLow: Double
    let entryHigh: Double
    let stopLoss: Double
    let takeProfit: Double
    let suggestedQty: Int
    let buyFee: Double
}

final class MimiCoreParityTests: XCTestCase {

    private func assertOptionalEqual(_ actual: Double?, _ expected: Double?, accuracy: Double = 1e-4, _ msg: String) {
        switch (actual, expected) {
        case (nil, nil):
            break
        case let (a?, e?):
            XCTAssertEqual(a, e, accuracy: accuracy, msg)
        default:
            XCTFail("\(msg): actual=\(String(describing: actual)) expected=\(String(describing: expected))")
        }
    }

    func testPythonParity32Cases() throws {
        guard let url = Bundle.module.url(forResource: "parity_fixtures", withExtension: "json") else {
            XCTFail("Missing parity_fixtures.json in test bundle")
            return
        }
        let data = try Data(contentsOf: url)
        let fixtures = try JSONDecoder().decode([ParityFixture].self, from: data)
        XCTAssertGreaterThanOrEqual(fixtures.count, 30, "至少需要 30 组对照测试样本")

        for f in fixtures {
            let normCode = MarketRules.normalizeCode(f.code)
            XCTAssertEqual(normCode.count, 6, "\(f.id) 代码前导零保留")
            XCTAssertEqual(MarketRules.boardOf(code: normCode).rawValue, f.expected.board, "\(f.id) board")
            XCTAssertEqual(MarketRules.isST(name: f.name), f.expected.isST, "\(f.id) isST")
            XCTAssertEqual(MarketRules.limitPct(code: normCode, name: f.name), f.expected.limitPct, accuracy: 1e-9, "\(f.id) limitPct")

            let prevClose = f.bars.count >= 2 ? f.bars[f.bars.count - 2].close : f.bars.last!.close
            XCTAssertEqual(MarketRules.limitUpPrice(prevClose: prevClose, code: normCode, name: f.name), f.expected.limitUpPrice, accuracy: 1e-4, "\(f.id) limitUp")
            XCTAssertEqual(MarketRules.limitDownPrice(prevClose: prevClose, code: normCode, name: f.name), f.expected.limitDownPrice, accuracy: 1e-4, "\(f.id) limitDown")

            let indicators = TechnicalIndicators.compute(bars: f.bars)
            guard let last = indicators.last else {
                XCTFail("\(f.id) empty indicators")
                continue
            }

            assertOptionalEqual(last.ma5, f.expected.ma5, "\(f.id) ma5")
            assertOptionalEqual(last.ma10, f.expected.ma10, "\(f.id) ma10")
            assertOptionalEqual(last.ma20, f.expected.ma20, "\(f.id) ma20")
            assertOptionalEqual(last.ma60, f.expected.ma60, "\(f.id) ma60")
            assertOptionalEqual(last.volRatio5, f.expected.volRatio5, "\(f.id) volRatio5")
            assertOptionalEqual(last.dif, f.expected.dif, "\(f.id) dif")
            assertOptionalEqual(last.dea, f.expected.dea, "\(f.id) dea")
            assertOptionalEqual(last.macd, f.expected.macd, "\(f.id) macd")
            assertOptionalEqual(last.rsi14, f.expected.rsi14, "\(f.id) rsi14")
            assertOptionalEqual(last.atr14, f.expected.atr14, "\(f.id) atr14")
            assertOptionalEqual(last.k, f.expected.k, "\(f.id) k")
            assertOptionalEqual(last.d, f.expected.d, "\(f.id) d")
            assertOptionalEqual(last.j, f.expected.j, "\(f.id) j")
            assertOptionalEqual(last.bollUp, f.expected.bollUp, "\(f.id) bollUp")
            assertOptionalEqual(last.bollMid, f.expected.bollMid, "\(f.id) bollMid")
            assertOptionalEqual(last.bollLow, f.expected.bollLow, "\(f.id) bollLow")

            let detail = StockScorer.score(
                indicatorBar: last,
                sectorRank: f.sectorRank,
                lhbNetBuy: f.lhbNetBuy,
                sectorInflowRank: f.sectorInflowRank
            )
            XCTAssertEqual(detail.score, f.expected.score, accuracy: 1e-4, "\(f.id) score")
            XCTAssertEqual(detail.hasSignal, f.expected.hasSignal, "\(f.id) hasSignal")
            XCTAssertEqual(detail.subScores.trend, f.expected.subScores.trend, accuracy: 1e-4, "\(f.id) trend")
            XCTAssertEqual(detail.subScores.volAmt, f.expected.subScores.volAmt, accuracy: 1e-4, "\(f.id) volAmt")
            XCTAssertEqual(detail.subScores.sector, f.expected.subScores.sector, accuracy: 1e-4, "\(f.id) sector")
            XCTAssertEqual(detail.subScores.fundFlow, f.expected.subScores.fundFlow, accuracy: 1e-4, "\(f.id) fundFlow")
            XCTAssertEqual(detail.subScores.pattern, f.expected.subScores.pattern, accuracy: 1e-4, "\(f.id) pattern")
            XCTAssertEqual(detail.subScores.riskDeduct, f.expected.subScores.riskDeduct, accuracy: 1e-4, "\(f.id) riskDeduct")

            let plan = TradePlanner.buildPlan(indicatorBar: last)
            XCTAssertEqual(plan.entryLow, f.expected.entryLow, accuracy: 1e-4, "\(f.id) entryLow")
            XCTAssertEqual(plan.entryHigh, f.expected.entryHigh, accuracy: 1e-4, "\(f.id) entryHigh")
            XCTAssertEqual(plan.stopLoss, f.expected.stopLoss, accuracy: 1e-4, "\(f.id) stopLoss")
            XCTAssertEqual(plan.takeProfit, f.expected.takeProfit, accuracy: 1e-4, "\(f.id) takeProfit")
            XCTAssertEqual(plan.suggestedQty, f.expected.suggestedQty, "\(f.id) suggestedQty")
            XCTAssertEqual(plan.estimatedBuyFee, f.expected.buyFee, accuracy: 1e-4, "\(f.id) buyFee")
        }
    }

    func testSelectionEngineMax5AndAllowEmpty() throws {
        guard let url = Bundle.module.url(forResource: "parity_fixtures", withExtension: "json") else {
            XCTFail("Missing parity_fixtures.json")
            return
        }
        let fixtures = try JSONDecoder().decode([ParityFixture].self, from: try Data(contentsOf: url))
        let inputs = fixtures.map {
            StockInput(
                code: $0.code,
                name: $0.name,
                sectorRank: $0.sectorRank,
                sectorInflowRank: $0.sectorInflowRank,
                lhbNetBuy: $0.lhbNetBuy,
                bars: $0.bars
            )
        }
        let res = StockSelectionEngine.select(stocks: inputs)
        XCTAssertLessThanOrEqual(res.finalPicks.count, 5, "正式精选最多 5 只")
        XCTAssertFalse(res.finalPicks.contains { MarketRules.isST(name: $0.name) }, "必须排除 ST")
        XCTAssertFalse(res.finalPicks.contains { MarketRules.boardOf(code: $0.code) == .bj }, "必须排除北交所")

        // 无合格标的时允许 0 只，不凑数
        let emptyRes = StockSelectionEngine.select(stocks: [])
        XCTAssertEqual(emptyRes.finalPicks.count, 0)
        XCTAssertTrue(emptyRes.statusMessage.contains("空仓"))

        // T+1 与整手边界
        XCTAssertEqual(MarketRules.sellableQuantity(totalQty: 300, buyDate: "2026-12-13", currentDate: "2026-12-13"), 0)
        XCTAssertEqual(MarketRules.sellableQuantity(totalQty: 300, buyDate: "2026-12-12", currentDate: "2026-12-13"), 300)
        XCTAssertEqual(MarketRules.floorLot(199), 100)
        XCTAssertEqual(MarketRules.floorLot(99), 0)
    }

    func testBJAndHalfCentRoundingBoundaries() {
        // 1. 恰好落在半分位时的舍入测试（对应 Python Decimal ROUND_HALF_UP）
        XCTAssertEqual(MarketRules.roundPrice(10.005), 10.01, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.roundPrice(10.015), 10.02, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.roundPrice(10.025), 10.03, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.roundPrice(27.495), 27.50, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.roundPrice(14.805), 14.81, accuracy: 1e-9)

        // 2. 北交所 (830/920, ±30%) 涨跌停边界测试
        XCTAssertEqual(MarketRules.limitUpPrice(prevClose: 21.15, code: "830799", name: "艾融软件"), 27.49, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitDownPrice(prevClose: 21.15, code: "830799", name: "艾融软件"), 14.80, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitUpPrice(prevClose: 10.00, code: "830799", name: "艾融软件"), 13.00, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitDownPrice(prevClose: 10.00, code: "830799", name: "艾融软件"), 7.00, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitUpPrice(prevClose: 1.05, code: "830799", name: "艾融软件"), 1.37, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitDownPrice(prevClose: 1.05, code: "830799", name: "艾融软件"), 0.74, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitUpPrice(prevClose: 50.05, code: "830799", name: "艾融软件"), 65.07, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitDownPrice(prevClose: 50.05, code: "830799", name: "艾融软件"), 35.04, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitUpPrice(prevClose: 15.15, code: "920001", name: "北交测试"), 19.70, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitDownPrice(prevClose: 15.15, code: "920001", name: "北交测试"), 10.61, accuracy: 1e-9)

        // 3. 主板 (±10%)、ST (±5%)、创业板 (±20%)、科创板 (±20%) 回归校验
        XCTAssertEqual(MarketRules.limitUpPrice(prevClose: 10.05, code: "000001", name: "平安银行"), 11.06, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitDownPrice(prevClose: 10.05, code: "000001", name: "平安银行"), 9.05, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitUpPrice(prevClose: 10.10, code: "600123", name: "*ST测试"), 10.61, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitDownPrice(prevClose: 10.10, code: "600123", name: "*ST测试"), 9.59, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitUpPrice(prevClose: 100.05, code: "300750", name: "宁德时代"), 120.06, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitDownPrice(prevClose: 100.05, code: "300750", name: "宁德时代"), 80.04, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitUpPrice(prevClose: 50.05, code: "688981", name: "中芯国际"), 60.06, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.limitDownPrice(prevClose: 50.05, code: "688981", name: "中芯国际"), 40.04, accuracy: 1e-9)
    }
}
