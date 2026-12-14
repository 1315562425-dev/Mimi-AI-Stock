import Foundation

public enum MarketRiskTier: String, Codable, Equatable {
    case low = "低风险"
    case medium = "中等风险"
    case high = "高风险"
    case extreme = "极高风险"
}

public struct MarketEnvironmentReport: Equatable {
    public let assessedAt: String
    public let riskTier: MarketRiskTier
    public let environmentScore: Double      // 0~100（仅用于风险提示，不修改正式个股评分）
    public let indexSummary: String
    public let totalTurnoverYi: Double?
    public let sentimentStatus: String       // 明确标注真实数据或“情绪明细数据缺失”
    public let upCount: Int?
    public let downCount: Int?
    public let limitUpCount: Int?
    public let limitDownCount: Int?
    public let brokenBoardRatePct: Double?
    public let maxBoardHeight: Int?
    public let hotSectorRotation: [String]
    public let rotationPersistenceNote: String
    public let dynamicRiskAdvices: [String]
    public let suggestEmptyPosition: Bool
}

/// 第二阶段：市场环境智能判断系统（不伪造缺失的涨跌停或市场情绪数据）
public enum MarketEnvironmentService {

    public static func evaluate(
        indices: [IndexQuote],
        regime: MarketRegimeAssessment?,
        hotSectors: [ScoredSector],
        spotBreadthSample: [SpotQuote] = []
    ) -> MarketEnvironmentReport {
        let now = MimiDatabase.nowString()

        let sh = indices.first(where: { $0.code == "000001" })
        let sz = indices.first(where: { $0.code == "399001" })
        let cyb = indices.first(where: { $0.code == "399006" })

        var idxParts: [String] = []
        if let sh { idxParts.append(String(format: "上证 %.2f(%+.2f%%)", sh.price, sh.pctChg)) }
        if let sz { idxParts.append(String(format: "深成 %.2f(%+.2f%%)", sz.price, sz.pctChg)) }
        if let cyb { idxParts.append(String(format: "创业板 %.2f(%+.2f%%)", cyb.price, cyb.pctChg)) }
        let idxSummary = idxParts.isEmpty ? "指数行情暂缺失" : idxParts.joined(separator: " | ")

        let turnoverSum = indices.filter { $0.code == "000001" || $0.code == "399001" }.map(\.amount).reduce(0, +)
        let turnoverYi = turnoverSum > 0 ? (turnoverSum / 1e8) : nil

        // 仅在真实全市场样本存在时统计涨跌家数与涨停/跌停，绝不虚构
        let upCnt: Int?
        let downCnt: Int?
        let limUp: Int?
        let limDown: Int?
        let brokenRate: Double?
        let sentStatus: String

        if spotBreadthSample.count >= 100 {
            let ups = spotBreadthSample.filter { $0.pctChg > 0 }.count
            let downs = spotBreadthSample.filter { $0.pctChg < 0 }.count
            let lu = spotBreadthSample.filter { $0.pctChg >= 9.8 }.count
            let ld = spotBreadthSample.filter { $0.pctChg <= -9.8 }.count
            let touchedUp = spotBreadthSample.filter {
                $0.prevClose > 0 && (($0.high / $0.prevClose - 1.0) * 100.0) >= 9.8 && $0.pctChg < 9.5
            }.count
            let bRate = (lu + touchedUp) > 0 ? (Double(touchedUp) / Double(lu + touchedUp) * 10000.0).rounded() / 100.0 : 0.0

            upCnt = ups
            downCnt = downs
            limUp = lu
            limDown = ld
            brokenRate = bRate
            sentStatus = "基于真实行情样本（\(spotBreadthSample.count)只）统计：涨\(ups)/跌\(downs)，涨停约\(lu)/跌停约\(ld)"
        } else {
            upCnt = nil
            downCnt = nil
            limUp = nil
            limDown = nil
            brokenRate = nil
            sentStatus = "市场情绪明细数据缺失（未执行全市场截面扫描，严禁编造涨停数与连板高度）"
        }

        let avgPct = indices.isEmpty ? 0.0 : (indices.map(\.pctChg).reduce(0, +) / Double(indices.count))
        var envScore = 55.0 + avgPct * 12.0
        if let r = regime {
            let regScore = r.riskLevel == "低" ? 75.0 : (r.riskLevel == "中" ? 55.0 : 30.0)
            envScore = (envScore + regScore) / 2.0
        }
        if let u = upCnt, let d = downCnt, (u + d) > 0 {
            let ratio = Double(u) / Double(u + d)
            envScore += (ratio - 0.5) * 30.0
        }
        envScore = max(0.0, min(100.0, (envScore * 10.0).rounded() / 10.0))

        let tier: MarketRiskTier
        if envScore >= 70.0 && (regime?.allowTrade ?? true) {
            tier = .low
        } else if envScore >= 50.0 {
            tier = .medium
        } else if envScore >= 32.0 {
            tier = .high
        } else {
            tier = .extreme
        }

        let topSec = hotSectors.prefix(5).map { "\($0.name)(\(String(format: "%+.2f%%", $0.pctChg)))" }
        let rotNote = hotSectors.isEmpty
            ? "板块轮动数据暂缺失"
            : "领涨主线：\(hotSectors.prefix(3).map(\.name).joined(separator: "、"))，关注前排核心持续性"

        var advices: [String] = []
        let suggestEmpty = (tier == .extreme)
        switch tier {
        case .low:
            advices.append("市场环境偏强，可按正式 80 分精选信号与 2% 单笔风控正常参与。")
        case .medium:
            advices.append("市场处于震荡分化期，优先聚焦主线板块回踩/突破买点，避免盲目追高。")
        case .high:
            advices.append("市场风险偏高：建议主动降低仓位、减少开仓频率、严禁追高。")
        case .extreme:
            advices.append("市场环境极度恶劣：建议减少仓位甚至空仓等待，严格执行止损纪律。")
        }

        return MarketEnvironmentReport(
            assessedAt: now,
            riskTier: tier,
            environmentScore: envScore,
            indexSummary: idxSummary,
            totalTurnoverYi: turnoverYi,
            sentimentStatus: sentStatus,
            upCount: upCnt,
            downCount: downCnt,
            limitUpCount: limUp,
            limitDownCount: limDown,
            brokenBoardRatePct: brokenRate,
            maxBoardHeight: nil, // 无独立连板数据源时不虚构
            hotSectorRotation: Array(topSec),
            rotationPersistenceNote: rotNote,
            dynamicRiskAdvices: advices,
            suggestEmptyPosition: suggestEmpty
        )
    }
}
