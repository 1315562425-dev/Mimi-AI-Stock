import Foundation

public struct FactorPerformanceItem: Identifiable, Equatable {
    public var id: String { factorName }
    public let factorName: String
    public let sampleCount: Int
    public let highFactorAvgRetPct: Double
    public let lowFactorAvgRetPct: Double
    public let spreadPct: Double
}

public struct ModelErrorStats: Equatable {
    public let highScoreDropped: Int
    public let lowScoreRose: Int
    public let breakoutFailed: Int
    public let falseBreakout: Int
    public let quickStopLossHit: Int
    public let incompleteDataErrors: Int
}

public struct ExperimentalStrategyRecord: Identifiable, Equatable {
    public let id: Int64
    public let name: String
    public let minScore: Double
    public let stopLossPct: Double
    public let takeProfitRR: Double
    public let maxHoldDays: Int
    public let inSampleRet: Double
    public let outSampleRet: Double
    public let outSampleWinRate: Double
    public let outSampleDD: Double
    public let formalOutSampleRet: Double
    public let createdAt: String
}

public struct SelfEvaluationReport: Equatable {
    public let factors: [FactorPerformanceItem]
    public let errors: ModelErrorStats
    public let totalAnalyzed: Int
}

/// 阶段六：选股模型自我评估与独立参数实验（严禁自动修改正式评分权重、80分门槛、止损止盈与交易规则）
public enum ModelSelfEvaluator {

    public static func evaluate(signals: [SignalHistoryRecord], db: MimiDatabase? = nil) -> SelfEvaluationReport {
        let settled = signals.filter { $0.trackStatus == "completed" || $0.trackStatus == "partial" }

        var dbSubMap: [Int64: [String: Double]] = [:]
        var dbMissingSource: Set<Int64> = []
        if let db {
            let rows = (try? db.query("SELECT id, sub_scores, data_source FROM signal_history")) ?? []
            for r in rows {
                let sid = (r["id"] as? Int64) ?? 0
                if let ds = r["data_source"] as? String, ds.isEmpty { dbMissingSource.insert(sid) }
                if let jsonStr = r["sub_scores"] as? String,
                   let data = jsonStr.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Double] {
                    dbSubMap[sid] = obj
                }
            }
        }

        var parsedRows: [(sig: SignalHistoryRecord, sub: [String: Double], ret: Double)] = []
        for s in settled {
            guard let ret = (s.ret5d ?? s.ret3d ?? s.ret1d) else { continue }
            let subMap = dbSubMap[s.id] ?? [:]
            parsedRows.append((s, subMap, ret))
        }

        let factorDefs: [(String, String, Double)] = [
            ("趋势评分", "trend", 15.0),
            ("量价评分", "volAmt", 12.0),
            ("板块评分", "sector", 12.0),
            ("资金评分", "fundFlow", 8.0),
            ("技术形态", "pattern", 10.0),
            ("风险扣分", "riskDeduct", 1.0)
        ]

        let factors = factorDefs.map { name, key, threshold -> FactorPerformanceItem in
            let withKey = parsedRows.filter { $0.sub[key] != nil }
            let highs = withKey.filter { ($0.sub[key] ?? 0) >= threshold }.map { $0.ret }
            let lows = withKey.filter { ($0.sub[key] ?? 0) < threshold }.map { $0.ret }
            let hAvg = avg(highs)
            let lAvg = avg(lows)
            return FactorPerformanceItem(
                factorName: name,
                sampleCount: withKey.count,
                highFactorAvgRetPct: hAvg,
                lowFactorAvgRetPct: lAvg,
                spreadPct: ((hAvg - lAvg) * 100.0).rounded() / 100.0
            )
        }

        let highDropped = parsedRows.filter { $0.sig.score >= 80.0 && $0.ret < 0 }.count
        let lowRose = parsedRows.filter { $0.sig.score < 75.0 && $0.ret > 0 }.count
        let brkFailed = parsedRows.filter { $0.sig.reason.contains("突破") && $0.ret < 0 }.count
        let falseBrk = parsedRows.filter { $0.sig.reason.contains("突破") && ($0.sig.maxGain5d ?? 0) > 2.0 && $0.ret < 0 }.count
        let quickSL = parsedRows.filter { $0.sig.hitSl == 1 }.count
        let dataErr = settled.filter { $0.entryValid == 0 || dbMissingSource.contains($0.id) }.count

        let errors = ModelErrorStats(
            highScoreDropped: highDropped,
            lowScoreRose: lowRose,
            breakoutFailed: brkFailed,
            falseBreakout: falseBrk,
            quickStopLossHit: quickSL,
            incompleteDataErrors: dataErr
        )
        return SelfEvaluationReport(factors: factors, errors: errors, totalAnalyzed: parsedRows.count)
    }

    /// 独立实验策略与正式策略的样本外对比回测（绝不修改正式策略）
    public static func runOutOfSampleExperiment(
        db: MimiDatabase,
        universe: [StockInput],
        name: String,
        minScore: Double,
        stopLossPct: Double,
        takeProfitRR: Double,
        maxHoldDays: Int
    ) -> ExperimentalStrategyRecord? {
        guard !universe.isEmpty else { return nil }

        // 按日期切分：前 60% 样本内，后 40% 样本外（无未来数据）
        var inSampleUniverse: [StockInput] = []
        var outSampleUniverse: [StockInput] = []
        for s in universe {
            let n = s.bars.count
            guard n >= 45 else { continue }
            let splitIdx = max(25, Int(Double(n) * 0.6))
            let inBars = Array(s.bars.prefix(splitIdx))
            let outBars = Array(s.bars.suffix(n - splitIdx))
            if inBars.count >= 25 {
                inSampleUniverse.append(StockInput(code: s.code, name: s.name, sector: s.sector, sectorRank: s.sectorRank, bars: inBars))
            }
            if outBars.count >= 25 {
                outSampleUniverse.append(StockInput(code: s.code, name: s.name, sector: s.sector, sectorRank: s.sectorRank, bars: outBars))
            }
        }
        guard !outSampleUniverse.isEmpty else { return nil }

        let expRisk = AccountRiskConfig(maxHoldDays: maxHoldDays)
        let expKey = minScore >= 85.0 ? "B" : "C"

        let inRes = BacktestEngine.run(universe: inSampleUniverse, strategyKey: expKey, account: expRisk)
        let outRes = BacktestEngine.run(universe: outSampleUniverse, strategyKey: expKey, account: expRisk)
        let formalOut = BacktestEngine.run(universe: outSampleUniverse, strategyKey: "A", account: AccountRiskConfig())

        let now = MimiDatabase.nowString()
        try? db.execute(
            "INSERT INTO experimental_strategies(name,min_score,stop_loss_pct,take_profit_rr,max_hold_days,in_sample_ret,out_sample_ret,out_sample_win_rate,out_sample_dd,formal_ret,created_at) VALUES(?,?,?,?,?,?,?,?,?,?,?)",
            params: [
                .text(name), .double(minScore), .double(stopLossPct), .double(takeProfitRR), .int(Int64(maxHoldDays)),
                .double(inRes.metrics.totalReturnPct), .double(outRes.metrics.totalReturnPct),
                .double(outRes.metrics.winRatePct), .double(outRes.metrics.maxDrawdownPct),
                .double(formalOut.metrics.totalReturnPct), .text(now)
            ]
        )
        return listExperiments(db: db).first
    }

    public static func listExperiments(db: MimiDatabase) -> [ExperimentalStrategyRecord] {
        let rows = (try? db.query("SELECT * FROM experimental_strategies ORDER BY id DESC LIMIT 20")) ?? []
        return rows.map { r in
            ExperimentalStrategyRecord(
                id: (r["id"] as? Int64) ?? 0,
                name: (r["name"] as? String) ?? "",
                minScore: (r["min_score"] as? Double) ?? 80.0,
                stopLossPct: (r["stop_loss_pct"] as? Double) ?? 0.03,
                takeProfitRR: (r["take_profit_rr"] as? Double) ?? 2.0,
                maxHoldDays: Int((r["max_hold_days"] as? Int64) ?? 5),
                inSampleRet: (r["in_sample_ret"] as? Double) ?? 0.0,
                outSampleRet: (r["out_sample_ret"] as? Double) ?? 0.0,
                outSampleWinRate: (r["out_sample_win_rate"] as? Double) ?? 0.0,
                outSampleDD: (r["out_sample_dd"] as? Double) ?? 0.0,
                formalOutSampleRet: (r["formal_ret"] as? Double) ?? 0.0,
                createdAt: (r["created_at"] as? String) ?? ""
            )
        }
    }

    private static func avg(_ arr: [Double]) -> Double {
        guard !arr.isEmpty else { return 0.0 }
        return ((arr.reduce(0.0, +) / Double(arr.count) * 100.0).rounded() / 100.0)
    }
}
