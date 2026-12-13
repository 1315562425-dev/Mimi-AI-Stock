import XCTest
@testable import MimiCore

final class MimiQuoteAndHoldingTests: XCTestCase {

    // 1. 沪市、深市、创业板、科创板、北交所代码映射测试
    func testCodeMappingAcrossBoards() {
        XCTAssertEqual(MarketRules.marketPrefix(code: "600519"), "sh")
        XCTAssertEqual(MarketRules.marketPrefix(code: "688001"), "sh")
        XCTAssertEqual(MarketRules.marketPrefix(code: "000001"), "sz")
        XCTAssertEqual(MarketRules.marketPrefix(code: "2708"), "sz")
        XCTAssertEqual(MarketRules.normalizeCode("2708"), "002708")
        XCTAssertEqual(MarketRules.marketPrefix(code: "300750"), "sz")
        XCTAssertEqual(MarketRules.boardOf(code: "300750"), .chinext)
        XCTAssertEqual(MarketRules.marketPrefix(code: "830799"), "bj")
    }

    // 2. 东财、新浪、腾讯行情单位与不同价格区间解析测试（元/股/万元->元）
    func testEastmoneySinaTencentQuoteParsingAndUnits() throws {
        // 东财高价股 (贵州茅台 1520.50 元)
        let emJSON: [String: Any] = [
            "data": [
                "diff": [
                    ["f12": "600519", "f14": "贵州茅台", "f2": 1520.50, "f3": 1.25, "f4": 18.78, "f5": 12000, "f6": 1824600000.0, "f15": 1530.0, "f16": 1505.0, "f17": 1508.0, "f18": 1501.72]
                ]
            ]
        ]
        let emData = try JSONSerialization.data(withJSONObject: emJSON)
        let emQuotes = try MarketDataProvider.parseEastmoneySpot(data: emData)
        XCTAssertEqual(emQuotes.count, 1)
        XCTAssertEqual(emQuotes[0].price, 1520.50, accuracy: 0.001)
        XCTAssertEqual(emQuotes[0].volume, 1_200_000.0, accuracy: 1.0) // 手 -> 股

        // 新浪创业板 (宁德时代 248.80 元)
        var sinaFields = Array(repeating: "0", count: 32)
        sinaFields[0] = "宁德时代"
        sinaFields[1] = "245.00"
        sinaFields[2] = "244.00"
        sinaFields[3] = "248.80"
        sinaFields[4] = "250.00"
        sinaFields[5] = "243.50"
        sinaFields[8] = "5000000"
        sinaFields[9] = "1244000000.0"
        sinaFields[30] = "2026-12-13"
        sinaFields[31] = "14:55:00"
        let sinaText = "var hq_str_sz300750=\"\(sinaFields.joined(separator: ","))\";"
        let (sinaQuotes, sinaTime) = MarketDataProvider.parseSinaStockQuotes(text: sinaText)
        XCTAssertEqual(sinaQuotes.count, 1)
        XCTAssertEqual(sinaQuotes[0].code, "300750")
        XCTAssertEqual(sinaQuotes[0].price, 248.80, accuracy: 0.001)
        XCTAssertEqual(sinaTime, "2026-12-13 14:55:00")

        // 腾讯低价股 (3.45 元，成交额万元->元)
        var txFields = Array(repeating: "0", count: 40)
        txFields[1] = "测试低价"
        txFields[2] = "000001"
        txFields[3] = "3.45"
        txFields[4] = "3.40"
        txFields[5] = "3.41"
        txFields[6] = "10000"         // 手
        txFields[30] = "20261213145800"
        txFields[33] = "3.50"
        txFields[34] = "3.39"
        txFields[37] = "345.0"        // 万元
        let txText = "v_sz000001=\"\(txFields.joined(separator: "~"))\";"
        let (txQuotes, txTime) = MarketDataProvider.parseTencentStockQuotes(text: txText)
        XCTAssertEqual(txQuotes.count, 1)
        XCTAssertEqual(txQuotes[0].price, 3.45, accuracy: 0.001)
        XCTAssertEqual(txQuotes[0].amount, 3_450_000.0, accuracy: 1.0)
        XCTAssertEqual(txTime, "2026-12-13 14:58:00")
    }

    // 3. 双源价格一致性校验与持仓盈亏/今日盈亏/止盈止损距离测试
    func testHoldingPnLTodayPnLAndCrossSourceValidation() {
        XCTAssertTrue(HoldingSmartManager.validateCrossSourcePrice(primary: 21.50, secondary: 21.48))
        XCTAssertFalse(HoldingSmartManager.validateCrossSourcePrice(primary: 25.00, secondary: 20.00))

        let h = UserHoldingRecord(
            id: 1, code: "002708", name: "光洋股份", buyPrice: 20.00, qty: 1000, buyDate: "2026-12-10",
            costPrice: 20.01, fees: 10.0, stopLoss: 19.00, takeProfit1: 22.00, takeProfit2: 24.00, status: "open", notes: ""
        )

        let rep = HoldingSmartManager.evaluate(
            holding: h,
            currentPrice: 21.01,
            currentDate: "2026-12-13",
            prevClose: 20.51,
            isDataNormal: true,
            isSuspended: false,
            dataSource: "eastmoney",
            updatedAt: "2026-12-13 14:55:00",
            dataStatus: "实时"
        )
        XCTAssertEqual(rep.floatingPnl, 1000.0, accuracy: 0.01)
        XCTAssertEqual(rep.todayPnl, 500.0, accuracy: 0.01)
        XCTAssertEqual(rep.availQty, 1000)
        XCTAssertEqual(rep.dataSource, "eastmoney")
        XCTAssertEqual(rep.dataStatus, "实时")
        XCTAssertGreaterThan(rep.stopLossDistPct, 0.0)
        XCTAssertGreaterThan(rep.takeProfitDistPct, 0.0)

        // 数据缺失时不得静默显示虚假盈亏
        let missing = HoldingSmartManager.evaluate(holding: h, currentPrice: 0.0, currentDate: "2026-12-13", isDataNormal: false, dataSource: "未连接", updatedAt: "--", dataStatus: "缺失")
        XCTAssertEqual(missing.status, .dataAbnormal)
        XCTAssertEqual(missing.floatingPnl, 0.0)
    }

    // 4. 智能持仓管理中心：账户总览、健康评分、排行榜、复盘与诊断落库
    func testHoldingCenterOverviewHealthRankReviewAndDiagnosisPersistence() throws {
        let db = try MimiDatabase(path: ":memory:")
        let svc = HoldingCenterService(db: db)

        var bars: [DailyBar] = []
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let start = f.date(from: "2026-10-01")!
        for i in 0..<30 {
            let d = Calendar.current.date(byAdding: .day, value: i, to: start)!
            let p = 10.0 + Double(i) * 0.1
            bars.append(DailyBar(date: f.string(from: d), open: p, high: p * 1.02, low: p * 0.98, close: p, volume: 1_000_000, amount: 3e8, turnover: 4.0, pctChg: 1.0))
        }

        let q1 = SpotQuote(code: "000001", name: "平安银行", price: 13.5, pctChg: 3.0, change: 0.39, volume: 2_000_000, amount: 6e8, high: 13.6, low: 13.1, open: 13.2, prevClose: 13.11, volumeRatio: 1.6, turnover: 4.0, pe: nil, pb: nil, totalMv: nil, floatMv: nil)
        let q2 = SpotQuote(code: "600519", name: "贵州茅台", price: 9.4, pctChg: -3.5, change: -0.34, volume: 500_000, amount: 1e8, high: 9.8, low: 9.3, open: 9.7, prevClose: 9.74, volumeRatio: 1.8, turnover: 2.0, pe: nil, pb: nil, totalMv: nil, floatMv: nil)

        let item1 = svc.evaluateUnifiedPosition(
            holdingId: 1, sourceKind: "paper", code: "000001", name: "平安银行",
            qty: 200, availQty: 200, frozenQty: 0, costPrice: 12.0, stopLoss: 11.4, takeProfit1: 14.0, takeProfit2: 15.0,
            buyDate: "2026-12-10", buyReason: "均线多头", quote: q1, bars: bars, sectorRank: 3,
            currentDate: "2026-12-13", dataSource: "eastmoney", updatedAt: "2026-12-13 14:55:00", dataStatus: "实时"
        )
        let item2 = svc.evaluateUnifiedPosition(
            holdingId: 2, sourceKind: "personal", code: "600519", name: "贵州茅台",
            qty: 100, availQty: 0, frozenQty: 100, costPrice: 10.0, stopLoss: 9.5, takeProfit1: 11.2, takeProfit2: 12.0,
            buyDate: "2026-12-13", buyReason: "手动建仓", quote: q2, bars: bars, sectorRank: 25,
            currentDate: "2026-12-13", dataSource: "eastmoney", updatedAt: "2026-12-13 14:55:00", dataStatus: "实时"
        )

        XCTAssertGreaterThan(item1.health.totalScore, item2.health.totalScore)
        XCTAssertEqual(item2.diagnosisTag, .stopLossRisk)
        XCTAssertEqual(item2.availQty, 0)
        XCTAssertEqual(item2.frozenQty, 100)

        let ov = svc.buildOverview(paperSummary: nil, items: [item1, item2], dataSource: "eastmoney", updatedAt: "2026-12-13 14:55:00", dataStatus: "实时")
        XCTAssertEqual(ov.winningCount, 1)
        XCTAssertEqual(ov.losingCount, 1)
        XCTAssertGreaterThan(ov.positionRatioPct, 0.0)

        let byRisk = svc.rank(items: [item1, item2], by: .highestRisk)
        XCTAssertEqual(byRisk.first?.code, "600519")

        svc.saveDiagnosisRecord(HoldingDiagnosisRecord(
            id: 0, holdingId: 2, code: "600519", name: "贵州茅台", tag: .stopLossRisk,
            healthScore: item2.health.totalScore, reason: item2.diagnosisReason,
            riskFactors: "跌破止损", refPrice: 9.4, modelName: "本地规则", analyzedAt: "2026-12-13 14:55:00"
        ))
        let hist = svc.listDiagnosisHistory(code: "600519")
        XCTAssertEqual(hist.count, 1)
        XCTAssertEqual(hist.first?.tag, .stopLossRisk)
    }
}
