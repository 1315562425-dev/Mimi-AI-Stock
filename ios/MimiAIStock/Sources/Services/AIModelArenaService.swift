import Foundation

public struct ModelPredictionRecord: Identifiable, Equatable {
    public let id: Int64
    public let tradeDate: String
    public let code: String
    public let name: String
    public let provider: String      // "OpenAI GPT" / "Google Gemini" / "DeepSeek" / "量化引擎"
    public let modelId: String
    public let quantScore: Double
    public let priceAtPred: Double
    public let predictedDirection: String // "看多" / "观望" / "回避"
    public let stopLoss: Double
    public let takeProfit: Double
    public let ret1d: Double?
    public let ret3d: Double?
    public let ret5d: Double?
    public let mfePct: Double?
    public let maePct: Double?
    public let isCorrect: Bool?
    public let status: String
}

public struct ModelArenaStats: Identifiable, Equatable {
    public var id: String { provider }
    public let provider: String
    public let totalPredictions: Int
    public let settledCount: Int
    public let directionAccuracyPct: Double
    public let avgRet1dPct: Double
    public let avgRet3dPct: Double
    public let avgRet5dPct: Double
    public let avgMfePct: Double
    public let avgMaePct: Double
    public let invalidRatePct: Double
}

/// 第四阶段：AI 交易复盘与模型竞技场（保留成功与失败全部历史预测，严禁事后篡改快照）
public final class AIModelArenaService {
    private let db: MimiDatabase

    public init(db: MimiDatabase) {
        self.db = db
    }

    public func recordPrediction(
        tradeDate: String,
        code rawCode: String,
        name: String,
        provider: String,
        modelId: String,
        quantScore: Double,
        priceAtPred: Double,
        predictedDirection: String,
        stopLoss: Double = 0,
        takeProfit: Double = 0
    ) {
        let code = MarketRules.normalizeCode(rawCode)
        guard priceAtPred > 0 else { return }
        try? db.execute(
            """
            INSERT OR IGNORE INTO ai_model_predictions(
                trade_date,code,name,provider,model_id,quant_score,price_at_pred,
                predicted_direction,stop_loss,take_profit,status,created_at
            ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
            """,
            params: [
                .text(tradeDate), .text(code), .text(name), .text(provider), .text(modelId),
                .double(quantScore), .double(priceAtPred), .text(predictedDirection),
                .double(stopLoss), .double(takeProfit), .text("pending"), .text(MimiDatabase.nowString())
            ]
        )
    }

    /// 使用真实后续日线结算 1日/3日/5日表现（无未来函数，未满观察期不提前结算）
    public func settlePredictions(barsByCode: [String: [DailyBar]]) {
        let rows = (try? db.query("SELECT * FROM ai_model_predictions WHERE status='pending' ORDER BY id DESC LIMIT 200")) ?? []
        for r in rows {
            guard let id = r["id"] as? Int64,
                  let code = r["code"] as? String,
                  let tradeDate = r["trade_date"] as? String,
                  let basePrice = r["price_at_pred"] as? Double, basePrice > 0,
                  let dir = r["predicted_direction"] as? String,
                  let bars = barsByCode[code] else { continue }

            let future = bars.filter { $0.date > tradeDate }.sorted { $0.date < $1.date }
            guard !future.isEmpty else { continue }

            let r1: Double? = future.count >= 1 ? ((future[0].close / basePrice - 1.0) * 10000.0).rounded() / 100.0 : nil
            let r3: Double? = future.count >= 3 ? ((future[2].close / basePrice - 1.0) * 10000.0).rounded() / 100.0 : nil
            let r5: Double? = future.count >= 5 ? ((future[4].close / basePrice - 1.0) * 10000.0).rounded() / 100.0 : nil

            let window = Array(future.prefix(5))
            let maxHigh = window.map(\.high).max() ?? basePrice
            let minLow = window.map(\.low).min() ?? basePrice
            let mfe = ((maxHigh / basePrice - 1.0) * 10000.0).rounded() / 100.0
            let mae = ((minLow / basePrice - 1.0) * 10000.0).rounded() / 100.0

            let checkRet = r3 ?? r1 ?? 0.0
            let isCorrect: Int?
            if r1 == nil {
                isCorrect = nil
            } else if dir == "看多" {
                isCorrect = checkRet > 0 ? 1 : 0
            } else if dir == "回避" {
                isCorrect = checkRet <= 0 ? 1 : 0
            } else {
                isCorrect = abs(checkRet) < 2.0 ? 1 : 0
            }

            let newStatus = future.count >= 5 ? "settled" : "pending"
            try? db.execute(
                """
                UPDATE ai_model_predictions
                SET ret_1d=?, ret_3d=?, ret_5d=?, mfe_pct=?, mae_pct=?, is_correct=?, status=?
                WHERE id=?
                """,
                params: [
                    r1.map { .double($0) } ?? .null,
                    r3.map { .double($0) } ?? .null,
                    r5.map { .double($0) } ?? .null,
                    .double(mfe), .double(mae),
                    isCorrect.map { .int(Int64($0)) } ?? .null,
                    .text(newStatus), .int(id)
                ]
            )
        }
    }

    public func listPredictions(limit: Int = 50) -> [ModelPredictionRecord] {
        let rows = (try? db.query("SELECT * FROM ai_model_predictions ORDER BY id DESC LIMIT ?", params: [.int(Int64(limit))])) ?? []
        return rows.compactMap { r in
            guard let id = r["id"] as? Int64, let code = r["code"] as? String else { return nil }
            let corrInt = r["is_correct"] as? Int64
            return ModelPredictionRecord(
                id: id,
                tradeDate: (r["trade_date"] as? String) ?? "",
                code: code,
                name: (r["name"] as? String) ?? code,
                provider: (r["provider"] as? String) ?? "",
                modelId: (r["model_id"] as? String) ?? "",
                quantScore: (r["quant_score"] as? Double) ?? 0.0,
                priceAtPred: (r["price_at_pred"] as? Double) ?? 0.0,
                predictedDirection: (r["predicted_direction"] as? String) ?? "",
                stopLoss: (r["stop_loss"] as? Double) ?? 0.0,
                takeProfit: (r["take_profit"] as? Double) ?? 0.0,
                ret1d: r["ret_1d"] as? Double,
                ret3d: r["ret_3d"] as? Double,
                ret5d: r["ret_5d"] as? Double,
                mfePct: r["mfe_pct"] as? Double,
                maePct: r["mae_pct"] as? Double,
                isCorrect: corrInt.map { $0 == 1 },
                status: (r["status"] as? String) ?? "pending"
            )
        }
    }

    public func buildArenaComparison() -> [ModelArenaStats] {
        let all = listPredictions(limit: 500)
        let grouped = Dictionary(grouping: all, by: \.provider)
        return grouped.map { provider, list in
            let settled = list.filter { $0.isCorrect != nil }
            let correctCnt = settled.filter { $0.isCorrect == true }.count
            let acc = settled.isEmpty ? 0.0 : ((Double(correctCnt) / Double(settled.count) * 10000.0).rounded() / 100.0)
            let invRate = settled.isEmpty ? 0.0 : ((Double(settled.count - correctCnt) / Double(settled.count) * 10000.0).rounded() / 100.0)
            let r1 = list.compactMap(\.ret1d)
            let r3 = list.compactMap(\.ret3d)
            let r5 = list.compactMap(\.ret5d)
            let mfes = list.compactMap(\.mfePct)
            let maes = list.compactMap(\.maePct)
            return ModelArenaStats(
                provider: provider,
                totalPredictions: list.count,
                settledCount: settled.count,
                directionAccuracyPct: acc,
                avgRet1dPct: avg(r1),
                avgRet3dPct: avg(r3),
                avgRet5dPct: avg(r5),
                avgMfePct: avg(mfes),
                avgMaePct: avg(maes),
                invalidRatePct: invRate
            )
        }.sorted { $0.directionAccuracyPct > $1.directionAccuracyPct }
    }

    private func avg(_ vals: [Double]) -> Double {
        guard !vals.isEmpty else { return 0.0 }
        return ((vals.reduce(0, +) / Double(vals.count)) * 100.0).rounded() / 100.0
    }
}
