import Foundation

/// 候补观察结构化结论（替代模糊的“技术面偏多但缺实时确认”）
public struct StructuredWatchConclusion: Codable, Equatable {
    public let technicalDirection: String      // 偏多 / 中性 / 偏空
    public let currentBasis: [String]          // 均线、趋势、量价、技术形态依据
    public let realtimeConfirmed: Bool         // 已确认 / 未确认
    public let missingConditions: [String]     // 具体缺少的价格突破、成交量配合或最新行情确认
    public let nextWatchCondition: String      // 下一步明确需要等待的条件
    public let actionAdvice: String            // 等待 / 观察 / 满足条件后再研究

    public static func buildFromQuant(entity: UnifiedStockEntity) -> StructuredWatchConclusion {
        let dir = entity.quantScore >= 75 ? "偏多" : (entity.quantScore >= 60 ? "中性" : "偏空")
        var basis: [String] = []
        if !entity.strategySignals.isEmpty {
            basis.append("触发策略：\(entity.strategySignals.joined(separator: "、"))")
        }
        if let weakest = entity.scoreReport?.weakestDimension, !weakest.isEmpty {
            basis.append("主要短板：\(weakest)")
        }
        if basis.isEmpty {
            basis.append(String(format: "量化综合评分 %.1f 分", entity.quantScore))
        }

        var missing: [String] = []
        if entity.isDataExpired || entity.isDataMissing {
            missing.append("最新实时行情确认（当前数据\(entity.isDataExpired ? "已过期" : "缺失")）")
        }
        if entity.quantScore < 80 {
            missing.append(String(format: "量化综合分需提升至 80 分以上（当前 %.1f 分）", entity.quantScore))
        }
        if !entity.safeBuyCanBuy {
            missing.append("安心买入买点与风控条件尚不完整（当前评级 \(entity.safeBuyRating)）")
        }
        if missing.isEmpty {
            missing.append("需确认量能持续放大与板块共振")
        }

        let confirmed = !entity.isDataExpired && !entity.isDataMissing && entity.isFormalPick
        let nextCond = entity.notFormalReason.isEmpty
            ? "等待放量突破关键压力位并维持板块强度"
            : "等待满足：\(entity.notFormalReason)"
        let advice = confirmed ? "满足条件，可进一步启动手动AI研究" : "暂以观察为主，满足缺失条件后再行研究"

        return StructuredWatchConclusion(
            technicalDirection: dir,
            currentBasis: basis,
            realtimeConfirmed: confirmed,
            missingConditions: missing,
            nextWatchCondition: nextCond,
            actionAdvice: advice
        )
    }
}

/// 个股智能分析 10 个独立专项分析按钮定义
public enum SingleStockAnalysisTopic: String, CaseIterable, Codable, Identifiable {
    case fullDeepResearch = "全面深度研究"
    case technicalAnalysis = "技术面分析"
    case fundamentalAnalysis = "基本面分析"
    case shortTermEntry = "短线买点分析"
    case announcementRisk = "公告风险分析"
    case capitalAndSector = "资金与板块分析"
    case scenario1to5Days = "未来1～5个交易日情景分析"
    case contrarianReview = "反方风险审查"
    case holdingHealth = "持仓健康度分析"
    case smartTradePlan = "智能交易计划"

    public var id: String { rawValue }

    public var promptFocus: String {
        switch self {
        case .fullDeepResearch:
            return "执行全面深度研究（涵盖技术面、基本面、短线买点、板块资金、公告风险、1~5日情景与反方审查）。"
        case .technicalAnalysis:
            return "仅执行技术面专项分析：均线结构、趋势、支撑压力、量价配合与技术形态。"
        case .fundamentalAnalysis:
            return "仅执行基本面专项分析：主营业务、盈利质量、估值水平与核心财务风险（若财报未接入须明示）。"
        case .shortTermEntry:
            return "仅执行短线买点专项分析：理想买入区间、追高风险、触发确认条件与风险收益比。"
        case .announcementRisk:
            return "仅执行公告风险专项分析：减持、解禁、ST/退市警示、问询函与重大不确定性（若无公告源须明示）。"
        case .capitalAndSector:
            return "仅执行资金与板块专项分析：所属一级/二级行业、概念热点持续性、板块龙头与资金流向状态。"
        case .scenario1to5Days:
            return "仅执行未来1～5个交易日情景推演：乐观/中性/悲观三种路径的触发价与应对策略。"
        case .contrarianReview:
            return "仅执行反方风险审查：专门寻找看空理由、逻辑漏洞、板块退潮风险与交易失效条件。"
        case .holdingHealth:
            return "仅执行持仓健康度专项分析：当前持仓安全性、止损线有效性、加减仓与止盈纪律。"
        case .smartTradePlan:
            return "仅执行智能交易计划专项分析：买入价、止损价、第一/第二止盈价、仓位建议与失效撤退条件。"
        }
    }
}
