import Foundation

public struct JointResearchStockContext: Codable, Equatable {
    public let code: String
    public let name: String
    public let tradeDate: String
    public let price: Double
    public let pctChg: Double
    public let amount: Double
    public let sector: String
    public let quantScore: Double
    public let quantConclusion: String
    public let marketEnv: String
    public let maStructure: String
    public let volRatio: String
    public let turnover: String
    public let relativeStrength: String
    public let entryLow: Double
    public let entryHigh: Double
    public let pullbackPrice: Double
    public let breakoutPrice: Double
    public let stopLoss: Double
    public let takeProfit1: Double
    public let takeProfit2: Double
    public let rewardRisk: Double
    public let suggestedQty: Int
    public let invalidCondition: String
    public let announcements: String
    public let fundFlow: String
    public let dataSource: String
    public let dataTimestamp: String

    public init(
        code: String,
        name: String,
        tradeDate: String,
        price: Double,
        pctChg: Double,
        amount: Double,
        sector: String,
        quantScore: Double,
        quantConclusion: String,
        marketEnv: String,
        maStructure: String,
        volRatio: String,
        turnover: String,
        relativeStrength: String,
        entryLow: Double,
        entryHigh: Double,
        pullbackPrice: Double,
        breakoutPrice: Double,
        stopLoss: Double,
        takeProfit1: Double,
        takeProfit2: Double,
        rewardRisk: Double,
        suggestedQty: Int,
        invalidCondition: String,
        announcements: String = "未获取（不得编造公告）",
        fundFlow: String = "未获取（不得编造主力资金流入）",
        dataSource: String,
        dataTimestamp: String
    ) {
        self.code = code
        self.name = name
        self.tradeDate = tradeDate
        self.price = price
        self.pctChg = pctChg
        self.amount = amount
        self.sector = sector
        self.quantScore = quantScore
        self.quantConclusion = quantConclusion
        self.marketEnv = marketEnv
        self.maStructure = maStructure
        self.volRatio = volRatio
        self.turnover = turnover
        self.relativeStrength = relativeStrength
        self.entryLow = entryLow
        self.entryHigh = entryHigh
        self.pullbackPrice = pullbackPrice
        self.breakoutPrice = breakoutPrice
        self.stopLoss = stopLoss
        self.takeProfit1 = takeProfit1
        self.takeProfit2 = takeProfit2
        self.rewardRisk = rewardRisk
        self.suggestedQty = suggestedQty
        self.invalidCondition = invalidCondition
        self.announcements = announcements
        self.fundFlow = fundFlow
        self.dataSource = dataSource
        self.dataTimestamp = dataTimestamp
    }
}

/// 28项报告四种信息类型（严格区分客观事实、量化计算、模型观点与暂缺信息）
public enum ReportInfoType: String, Codable, Equatable {
    case objectiveData = "客观数据"
    case quantCalc = "量化计算"
    case aiJudgment = "大模型判断"
    case unavailable = "暂缺/未接入"
}

/// 严格交易结论状态（禁止仅因高分就直接显示安心买入）
public enum StrictConclusionStatus: String, Codable, CaseIterable, Equatable {
    case considerBuy = "可以考虑买入"
    case waitPullback = "等待回踩"
    case waitBreakout = "等待突破确认"
    case continueWatch = "继续观察"
    case pauseBuy = "暂停买入"
    case logicInvalid = "逻辑失效"
}

/// 28项投研报告单项证据与来源元数据
public struct ResearchItemEvidence: Codable, Equatable, Identifiable {
    public var id: Int { itemNumber }
    public let itemNumber: Int
    public let title: String
    public let value: String
    public let infoType: ReportInfoType
    public let dataSource: String
    public let dataTime: String
    public let basis: String
    public let confidence: String
    public let dataStatus: String
    public let unknownReason: String?
    public let hasConflictOrRisk: Bool
}

public struct JointResearchReport: Codable, Equatable, Identifiable {
    public var id: String { "\(code)_\(tradeDate)_\(versionId ?? researchMode)" }
    public let code: String
    public let name: String
    public let tradeDate: String
    public let aiEnabled: Bool
    public let incomplete: Bool
    public let researchMode: String
    public let enabledModels: [String]
    public let activeModels: [String]
    public let failedModels: [String: String]
    public let judgeModel: String
    public let notice: String

    // 明确区分量化结论、模型独立判断、交叉审查与最终裁决
    public let quantJudgment: String
    public let independentJudgments: [String: String]
    public let crossReviewSummary: [String: String]
    public let finalVerdict: String

    // 28 项统一研究结构（事实 / 推断 / 预测分开）
    public let item1CompanyBasics: String
    public let item2Industry: String
    public let item3MarketEnv: String
    public let item4Sector: String
    public let item5Trend: String
    public let item6MaStructure: String
    public let item7VolumeAmount: String
    public let item8TurnoverVolRatio: String
    public let item9RelativeStrength: String
    public let item10FundFlow: String
    public let item11Announcements: String
    public let item12FinancialRisk: String
    public let item13BullLogic: [String]
    public let item14BearLogic: [String]
    public let item15Catalysts: String
    public let item16MainRisks: [String]
    public let item17WorthBuyingNow: Bool
    public let item18EntryZone: String
    public let item19BuyTrigger: String
    public let item20StopLoss: Double
    public let item21TakeProfit1: Double
    public let item22TakeProfit2: Double
    public let item23RewardRisk: Double
    public let item24SuggestedQty: Int
    public let item25InvalidCondition: String
    public let item26NextDayFocus: String
    public let item27TrackingPlan: String
    public let item28FinalVerdict: String

    public let totalTokens: Int
    public let totalCostUSD: Double
    public let dataSource: String
    public let dataTimestamp: String
    public var fromCache: Bool
    public var versionId: String? = nil
    public var createdAt: String? = nil
    public var strictConclusionStatus: String? = nil
    public var itemEvidences: [ResearchItemEvidence]? = nil
}

public final class JointResearchOrchestrator {
    private static let cachePrefix = "joint_research_v2_"
    private let db: MimiDatabase
    private let aiManager: AIProviderManager

    public init(db: MimiDatabase, aiManager: AIProviderManager) {
        self.db = db
        self.aiManager = aiManager
    }

    public func researchStock(
        context ctx: JointResearchStockContext,
        selectedModels: [AIModelKind]? = nil,
        researchTopic: String = "全面联合投研",
        forceRefresh: Bool = false,
        midRunCheck: (() -> [AIModelKind])? = nil
    ) async -> JointResearchReport {
        let requested = selectedModels ?? aiManager.enabledProvidersList()
        var unavailableModels: [String: String] = [:]
        var enabledSnapshot: [AIModelKind] = []
        for k in requested {
            if aiManager.isProviderAvailable(k) {
                if !enabledSnapshot.contains(k) { enabledSnapshot.append(k) }
            } else {
                unavailableModels[k.rawValue] = "\(k.displayName) 未配置 API Key 或未启用（不可用）"
            }
        }

        // 0 个可用模型：不调用 AI，纯量化运行
        if enabledSnapshot.isEmpty {
            return makeQuantOnlyReport(ctx: ctx)
        }

        let enabledKeys = enabledSnapshot.map { $0.rawValue }.joined(separator: ",")
        let roundedPrice = (ctx.price * 100.0).rounded() / 100.0
        let cacheKey = "\(Self.cachePrefix)\(ctx.code)_\(ctx.tradeDate)_\(enabledKeys)_\(String(format: "%.2f", roundedPrice))"

        if !forceRefresh,
           let cachedJson = try? db.getKV(cacheKey),
           let data = cachedJson.data(using: .utf8),
           var cached = try? JSONDecoder().decode(JointResearchReport.self, from: data) {
            cached.fromCache = true
            aiManager.recordMetric(
                provider: enabledSnapshot[0],
                modelId: aiManager.loadConfig().modelId(for: enabledSnapshot[0]),
                ok: true, cacheHit: true, promptTokens: 0, completionTokens: 0,
                totalTokens: 0, costUSD: 0, latencyMs: 0, error: ""
            )
            return cached
        }

        let cfg = aiManager.loadConfig()
        let contextJSON = encodeContext(ctx)

        // Round 1: 各启用模型独立研究
        var round1: [AIModelKind: AIUnifiedCallResult] = [:]
        var failed: [String: String] = [:]
        for kind in enabledSnapshot {
            let roleDesc = roleDescription(for: kind)
            let sysPrompt = """
            你是 A 股短线联合投研系统的【\(kind.displayName)】（职责：\(roleDesc)）。
            必须严格依据提供的真实结构化行情与量化指标分析；若公告或资金流未获取，必须明确写未获取，严禁编造。
            必须明确区分【事实】【推断】【预测】。
            请输出 JSON，包含 company_basics, industry, market_env, trend, relative_strength, financial_risk, bull_logic(数组), bear_logic(数组), catalysts, main_risks(数组), worth_buying_now(布尔), next_day_focus, final_verdict。
            """
            do {
                let res = try await aiManager.callSpecificProvider(kind, systemPrompt: sysPrompt, userPrompt: contextJSON, thinkingMode: .standard, maxTokens: 1800, timeout: 35)
                round1[kind] = res
            } catch {
                failed[kind.rawValue] = error.localizedDescription
            }
        }

        if let check = midRunCheck {
            let current = check()
            if Set(current) != Set(enabledSnapshot) {
                return makeIncompleteReport(ctx: ctx, enabled: enabledSnapshot, round1: round1, failed: failed, reason: "研究中途模型开关发生变更，未完成完整联合验证")
            }
        }

        if round1.isEmpty {
            return makeIncompleteReport(ctx: ctx, enabled: enabledSnapshot, round1: round1, failed: failed, reason: "所有启用模型均调用失败：\(failed)")
        }

        if !failed.isEmpty && !cfg.allowDegradeOnFailure {
            return makeIncompleteReport(ctx: ctx, enabled: enabledSnapshot, round1: round1, failed: failed, reason: "部分模型失败且未开启降级：\(failed)")
        }

        let activeModels = enabledSnapshot.filter { round1[$0] != nil }
        var round2: [AIModelKind: AIUnifiedCallResult] = [:]
        var finalRes: AIUnifiedCallResult? = nil
        var judgeModel: AIModelKind = activeModels[0]
        var modeLabel = ""

        if activeModels.count == 3 {
            modeLabel = "三模型联合独立研究（GPT裁决）"
            judgeModel = .openai
            for kind in activeModels {
                let others = activeModels.filter { $0 != kind }.map { "\($0.displayName): \(String((round1[$0]?.content ?? "").prefix(450)))" }.joined(separator: "\n")
                let r2Sys = "你是联合投研交叉审查员与反方质询官。请审查其他模型观点，指出逻辑漏洞、重大风险与不适合追高的理由，输出 JSON（含 bear_challenges 数组, major_risk_found 布尔, major_risk_note 字符串）。"
                let r2Usr = "\(contextJSON)\n\n其他模型第一轮独立结论：\n\(others)"
                if let res = try? await aiManager.callSpecificProvider(kind, systemPrompt: r2Sys, userPrompt: r2Usr, maxTokens: 1200, timeout: 30) {
                    round2[kind] = res
                }
            }
            let r3Sys = """
            你是首席裁决官 GPT。请综合三模型第一轮独立结论与第二轮反方质疑进行最终裁决；若任一模型发现重大财务或公告风险，必须暂停买入建议。
            请严格输出 JSON 对象，必须包含以下键：
            trend(趋势判断), financial_risk(财务与风险判断), catalysts(催化因素), bull_logic(看多逻辑数组), bear_logic(看空逻辑数组), main_risks(主要风险数组), worth_buying_now(布尔), conclusion_status(只能取: 可以考虑买入/等待回踩/等待突破确认/继续观察/暂停买入/逻辑失效), next_day_focus(下一交易日观察重点), final_verdict(最终裁决)。
            不得编造任何行情价格、成交量、均线或未提供的公告内容。
            """
            let r3Usr = buildJudgePayload(ctxJSON: contextJSON, round1: round1, round2: round2)
            finalRes = try? await aiManager.callSpecificProvider(judgeModel, systemPrompt: r3Sys, userPrompt: r3Usr, maxTokens: 2000, timeout: 35)
        } else if activeModels.count == 2 {
            judgeModel = activeModels.contains(.openai) ? .openai : (activeModels.contains(cfg.twoModelJudge) ? cfg.twoModelJudge : activeModels[0])
            let degradeTag = failed.isEmpty ? "" : "（由\(enabledSnapshot.count)模型降级，因 \(failed.keys.joined(separator: ",")) 失败）"
            modeLabel = "双模型联合研究（\(judgeModel.displayName)裁决）\(degradeTag)"
            for kind in activeModels {
                let other = activeModels.first { $0 != kind }!
                let r2Sys = "你是反方审查员。请审查对方第一轮研究结论，提出反方质疑与风险提示，输出 JSON（含 bear_challenges, major_risk_found, major_risk_note）。"
                let r2Usr = "\(contextJSON)\n\n对方(\(other.displayName))第一轮结论：\n\(String((round1[other]?.content ?? "").prefix(500)))"
                if let res = try? await aiManager.callSpecificProvider(kind, systemPrompt: r2Sys, userPrompt: r2Usr, maxTokens: 1200, timeout: 30) {
                    round2[kind] = res
                }
            }
            let r3Sys = """
            你是主裁决模型 \(judgeModel.displayName)。请综合双模型独立研究与反方质疑进行最终裁决，严格输出 JSON 对象，包含：
            trend, financial_risk, catalysts, bull_logic(数组), bear_logic(数组), main_risks(数组), worth_buying_now(布尔), conclusion_status(可以考虑买入/等待回踩/等待突破确认/继续观察/暂停买入/逻辑失效), next_day_focus, final_verdict。
            """
            let r3Usr = buildJudgePayload(ctxJSON: contextJSON, round1: round1, round2: round2)
            finalRes = try? await aiManager.callSpecificProvider(judgeModel, systemPrompt: r3Sys, userPrompt: r3Usr, maxTokens: 2000, timeout: 35)
        } else {
            let only = activeModels[0]
            judgeModel = only
            let degradeTag = failed.isEmpty ? "" : "（由多模型降级，因 \(failed.keys.joined(separator: ",")) 失败）"
            modeLabel = "单模型研究（\(only.displayName) · 非多模型交叉验证）\(degradeTag)"
            let r2Sys = "现在请切换为【独立反方审查员】，完成15项研究任务中的反方质疑与自我交叉审查，严格质疑第一轮结论中的盲点、追高风险、行业与公告风险，输出 JSON（含 bear_challenges 数组, major_risk_found 布尔, invalid_conditions 字符串）。"
            let r2Usr = "\(contextJSON)\n\n第一轮研究结论：\n\(String((round1[only]?.content ?? "").prefix(600)))"
            if let res = try? await aiManager.callSpecificProvider(only, systemPrompt: r2Sys, userPrompt: r2Usr, maxTokens: 1200, timeout: 30) {
                round2[only] = res
            }
            let r3Sys = """
            请完成单模型研究任务并严格输出 JSON 对象，包含：
            trend, financial_risk, catalysts, bull_logic(数组), bear_logic(数组), main_risks(数组), worth_buying_now(布尔), conclusion_status(可以考虑买入/等待回踩/等待突破确认/继续观察/暂停买入/逻辑失效), next_day_focus, final_verdict。
            若缺乏财报或公告数据，请明确写「数据源未接入」，严禁编造。
            """
            let r3Usr = buildJudgePayload(ctxJSON: contextJSON, round1: round1, round2: round2)
            finalRes = try? await aiManager.callSpecificProvider(only, systemPrompt: r3Sys, userPrompt: r3Usr, maxTokens: 2000, timeout: 35)
        }

        let allCalls = Array(round1.values) + Array(round2.values) + (finalRes.map { [$0] } ?? [])
        let totTokens = allCalls.reduce(0) { $0 + $1.totalTokens }
        let totCost = (allCalls.reduce(0.0) { $0 + $1.estimatedCostUSD } * 1_000_000.0).rounded() / 1_000_000.0

        let report = assembleReport(
            ctx: ctx,
            modeLabel: modeLabel,
            enabledSnapshot: enabledSnapshot,
            activeModels: activeModels,
            failed: failed,
            judgeModel: judgeModel,
            round1: round1,
            round2: round2,
            finalRes: finalRes,
            totTokens: totTokens,
            totCost: totCost
        )

        if let data = try? JSONEncoder().encode(report), let str = String(data: data, encoding: .utf8) {
            try? db.setKV(cacheKey, value: str)
            try? db.execute(
                """
                INSERT INTO joint_research_reports(
                    trade_date, code, name, research_mode, enabled_models, judge_model,
                    verdict, total_tokens, total_cost_usd, report_json, data_source, data_timestamp, created_at
                ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
                """,
                params: [
                    .text(ctx.tradeDate), .text(ctx.code), .text(ctx.name), .text(modeLabel),
                    .text(activeModels.map { $0.rawValue }.joined(separator: ",")),
                    .text(judgeModel.rawValue), .text(report.finalVerdict),
                    .int(Int64(totTokens)), .double(totCost), .text(str),
                    .text(ctx.dataSource), .text(ctx.dataTimestamp), .text(MimiDatabase.nowString())
                ]
            )
            let rType = activeModels.count >= 2 ? "multi_model" : "single_model"
            let modelsJSON = (try? JSONEncoder().encode(activeModels.map { $0.rawValue })).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            let versionsDict = Dictionary(uniqueKeysWithValues: activeModels.map { ($0.rawValue, round1[$0]?.usedModelId ?? cfg.modelId(for: $0)) })
            let versionsJSON = (try? JSONSerialization.data(withJSONObject: versionsDict)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            var statusDict: [String: String] = [:]
            for k in activeModels { statusDict[k.rawValue] = "成功" }
            for (k, v) in failed { statusDict[k] = "失败：\(v)" }
            for (k, v) in unavailableModels { statusDict[k] = v }
            let statusJSON = (try? JSONSerialization.data(withJSONObject: statusDict)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            try? db.execute(
                """
                INSERT INTO ai_research_records(
                    entry_point, code, name, research_type, topic, selected_models_json,
                    model_versions_json, call_status_json, data_snapshot_json, content_json, conclusion, created_at
                ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
                """,
                params: [
                    .text("联合投研"), .text(ctx.code), .text(ctx.name), .text(rType), .text(researchTopic),
                    .text(modelsJSON), .text(versionsJSON), .text(statusJSON), .text(contextJSON),
                    .text(str), .text(report.finalVerdict), .text(MimiDatabase.nowString())
                ]
            )
        }

        return report
    }

    private func roleDescription(for kind: AIModelKind) -> String {
        switch kind {
        case .openai: return "首席研究员与最终裁决"
        case .gemini: return "公司行业、公告财报与外部信息研究"
        case .deepseek: return "量价结构、交易计划与风险审查"
        }
    }

    private func encodeContext(_ ctx: JointResearchStockContext) -> String {
        (try? JSONEncoder().encode(ctx)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    private func buildJudgePayload(ctxJSON: String, round1: [AIModelKind: AIUnifiedCallResult], round2: [AIModelKind: AIUnifiedCallResult]) -> String {
        let r1 = round1.map { "\($0.key.rawValue): \($0.value.content)" }.joined(separator: "\n")
        let r2 = round2.map { "\($0.key.rawValue): \($0.value.content)" }.joined(separator: "\n")
        return "行情与量化结构化数据:\n\(ctxJSON)\n\n第一轮独立研究:\n\(r1)\n\n第二轮反方交叉审查:\n\(r2)"
    }

    private func parseDict(_ text: String) -> [String: Any] {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = s.firstIndex(of: "{"), let end = s.lastIndex(of: "}") {
            s = String(s[start...end])
        }
        guard let data = s.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    private func makeQuantOnlyReport(ctx: JointResearchStockContext) -> JointResearchReport {
        JointResearchReport(
            code: ctx.code, name: ctx.name, tradeDate: ctx.tradeDate,
            aiEnabled: false, incomplete: false,
            researchMode: "未启用AI模型（纯量化）",
            enabledModels: [], activeModels: [], failedModels: [:], judgeModel: "",
            notice: "当前三个大模型均已关闭，未调用 AI 接口，量化选股与风控继续独立运行。",
            quantJudgment: "量化评分 \(String(format: "%.1f", ctx.quantScore)) · \(ctx.quantConclusion)",
            independentJudgments: [:], crossReviewSummary: [:],
            finalVerdict: ctx.quantConclusion,
            item1CompanyBasics: "\(ctx.name)(\(ctx.code))",
            item2Industry: ctx.sector.isEmpty ? "未获取" : ctx.sector,
            item3MarketEnv: ctx.marketEnv,
            item4Sector: ctx.sector.isEmpty ? "未映射" : ctx.sector,
            item5Trend: "按量化趋势评分执行",
            item6MaStructure: ctx.maStructure,
            item7VolumeAmount: String(format: "成交额 %.2f 亿", ctx.amount / 1e8),
            item8TurnoverVolRatio: "换手 \(ctx.turnover) · 量比 \(ctx.volRatio)",
            item9RelativeStrength: ctx.relativeStrength,
            item10FundFlow: ctx.fundFlow,
            item11Announcements: ctx.announcements,
            item12FinancialRisk: "未启用AI，仅依赖本地规则过滤",
            item13BullLogic: ["量化信号评分 \(String(format: "%.1f", ctx.quantScore))"],
            item14BearLogic: ["未启用AI反方审查，严格执行止损风控"],
            item15Catalysts: "无独立公告催化",
            item16MainRisks: ["短线波动与止损风险"],
            item17WorthBuyingNow: ctx.quantScore >= 80.0,
            item18EntryZone: String(format: "%.2f ~ %.2f", ctx.entryLow, ctx.entryHigh),
            item19BuyTrigger: String(format: "突破 %.2f 或回踩 %.2f", ctx.breakoutPrice, ctx.pullbackPrice),
            item20StopLoss: ctx.stopLoss,
            item21TakeProfit1: ctx.takeProfit1,
            item22TakeProfit2: ctx.takeProfit2,
            item23RewardRisk: ctx.rewardRisk,
            item24SuggestedQty: ctx.suggestedQty,
            item25InvalidCondition: ctx.invalidCondition,
            item26NextDayFocus: "关注理想买点区间与量价配合",
            item27TrackingPlan: "1日 / 3日 / 5日自动追踪收益、MFE 与 MAE",
            item28FinalVerdict: ctx.quantConclusion,
            totalTokens: 0, totalCostUSD: 0.0,
            dataSource: ctx.dataSource, dataTimestamp: ctx.dataTimestamp, fromCache: false
        )
    }

    private func makeIncompleteReport(
        ctx: JointResearchStockContext,
        enabled: [AIModelKind],
        round1: [AIModelKind: AIUnifiedCallResult],
        failed: [String: String],
        reason: String
    ) -> JointResearchReport {
        let totTok = round1.values.reduce(0) { $0 + $1.totalTokens }
        let totCost = round1.values.reduce(0.0) { $0 + $1.estimatedCostUSD }
        return JointResearchReport(
            code: ctx.code, name: ctx.name, tradeDate: ctx.tradeDate,
            aiEnabled: true, incomplete: true,
            researchMode: "研究未完成",
            enabledModels: enabled.map { $0.rawValue },
            activeModels: round1.keys.map { $0.rawValue },
            failedModels: failed, judgeModel: "", notice: reason,
            quantJudgment: "量化评分 \(String(format: "%.1f", ctx.quantScore)) · \(ctx.quantConclusion)",
            independentJudgments: round1.mapKeysAndValues { ($0.rawValue, $1.content) },
            crossReviewSummary: [:],
            finalVerdict: "暂不买入（AI研究未完成，按量化风控处理）",
            item1CompanyBasics: "\(ctx.name)(\(ctx.code))",
            item2Industry: ctx.sector, item3MarketEnv: ctx.marketEnv, item4Sector: ctx.sector,
            item5Trend: "研究未完成", item6MaStructure: ctx.maStructure,
            item7VolumeAmount: String(format: "成交额 %.2f 亿", ctx.amount / 1e8),
            item8TurnoverVolRatio: "换手 \(ctx.turnover) · 量比 \(ctx.volRatio)",
            item9RelativeStrength: ctx.relativeStrength,
            item10FundFlow: ctx.fundFlow, item11Announcements: ctx.announcements,
            item12FinancialRisk: reason,
            item13BullLogic: [], item14BearLogic: [reason],
            item15Catalysts: "未知", item16MainRisks: [reason],
            item17WorthBuyingNow: false,
            item18EntryZone: String(format: "%.2f ~ %.2f", ctx.entryLow, ctx.entryHigh),
            item19BuyTrigger: String(format: "突破 %.2f 或回踩 %.2f", ctx.breakoutPrice, ctx.pullbackPrice),
            item20StopLoss: ctx.stopLoss, item21TakeProfit1: ctx.takeProfit1, item22TakeProfit2: ctx.takeProfit2,
            item23RewardRisk: ctx.rewardRisk, item24SuggestedQty: ctx.suggestedQty,
            item25InvalidCondition: ctx.invalidCondition,
            item26NextDayFocus: "请检查模型 Key 与网络后重试",
            item27TrackingPlan: "1日 / 3日 / 5日自动追踪收益、MFE 与 MAE",
            item28FinalVerdict: "暂不买入（AI研究未完成）",
            totalTokens: totTok, totalCostUSD: totCost,
            dataSource: ctx.dataSource, dataTimestamp: ctx.dataTimestamp, fromCache: false
        )
    }

    private func assembleReport(
        ctx: JointResearchStockContext,
        modeLabel: String,
        enabledSnapshot: [AIModelKind],
        activeModels: [AIModelKind],
        failed: [String: String],
        judgeModel: AIModelKind,
        round1: [AIModelKind: AIUnifiedCallResult],
        round2: [AIModelKind: AIUnifiedCallResult],
        finalRes: AIUnifiedCallResult?,
        totTokens: Int,
        totCost: Double
    ) -> JointResearchReport {
        let fp = parseDict(finalRes?.content ?? (round1[judgeModel]?.content ?? ""))
        let majorRisk = round2.values.contains { r in
            let d = parseDict(r.content)
            return (d["major_risk_found"] as? Bool) == true
        }
        let llmParsedOk = !fp.isEmpty
        let modelTag = "\(judgeModel.displayName) (\(aiManager.loadConfig().modelId(for: judgeModel)))"
        let nowStr = MimiDatabase.nowString()

        var verdict = (fp["final_verdict"] as? String) ?? (fp["decision"] as? String) ?? (majorRisk ? "暂停买入（发现重大风险）" : "继续观察（模型未返回标准裁决字段）")
        if majorRisk && verdict.contains("买入") && !verdict.contains("不") && !verdict.contains("暂停") {
            verdict = "暂停买入（交叉审查发现重大风险）"
        }

        let rawStatus = (fp["conclusion_status"] as? String) ?? ""
        let strictStatus: String
        if majorRisk || ctx.quantScore < 50 || ctx.price <= 0 {
            strictStatus = StrictConclusionStatus.pauseBuy.rawValue
        } else if let valid = StrictConclusionStatus(rawValue: rawStatus) {
            if valid == .considerBuy && ctx.quantScore < 80.0 {
                strictStatus = StrictConclusionStatus.continueWatch.rawValue
            } else {
                strictStatus = valid.rawValue
            }
        } else {
            strictStatus = ((fp["worth_buying_now"] as? Bool) == true && ctx.quantScore >= 80.0)
                ? StrictConclusionStatus.considerBuy.rawValue
                : StrictConclusionStatus.continueWatch.rawValue
        }

        let bullArr = (fp["bull_logic"] as? [String]) ?? (llmParsedOk ? ["模型未单列看多条目"] : ["大模型回答不符合JSON格式，已保留量化评分 \(String(format: "%.1f", ctx.quantScore))"])
        let bearArr = (fp["bear_logic"] as? [String]) ?? (round2.isEmpty ? ["模型未单列看空条目"] : round2.values.map { String($0.content.prefix(120)) })
        let riskArr = (fp["main_risks"] as? [String]) ?? ["短线波动与止损执行风险"]
        let worthNow = (majorRisk || ctx.price <= 0) ? false : (((fp["worth_buying_now"] as? Bool) ?? false) && ctx.quantScore >= 80.0)

        let item1 = "\(ctx.name)(\(ctx.code)) · 现价 \(String(format: "%.2f", ctx.price)) (\(String(format: "%+.2f%%", ctx.pctChg)))"
        let item2 = ctx.sector.isEmpty || ctx.sector == "未映射" ? "数据源未接入或未映射该股所属行业" : ctx.sector
        let item3 = ctx.marketEnv.isEmpty ? "计算条件不足（未传入大盘环境）" : ctx.marketEnv
        let item4 = ctx.sector.isEmpty || ctx.sector == "未映射" ? "未映射所属板块（暂无行业归属数据）" : ctx.sector
        let item5 = (fp["trend"] as? String) ?? "量化评分 \(String(format: "%.1f", ctx.quantScore)) · \(ctx.quantConclusion)"
        let item6 = ctx.maStructure
        let item7 = ctx.amount > 0 ? String(format: "成交额 %.2f 亿", ctx.amount / 1e8) : "数据源返回为空（成交额为0）"
        let item8 = "换手 \(ctx.turnover) · 量比 \(ctx.volRatio)"
        let item9 = ctx.relativeStrength
        let item10 = ctx.fundFlow.isEmpty ? "数据源未接入（未接入实时主力资金流向API，不编造）" : ctx.fundFlow
        let item11 = ctx.announcements.isEmpty ? "数据源未接入（未接入公告API，不编造）" : ctx.announcements
        let item12 = (fp["financial_risk"] as? String) ?? "数据源未接入（独立财报源暂未接入）"
        let item15 = (fp["catalysts"] as? String) ?? (llmParsedOk ? "模型未识别出明确短期催化" : "大模型回答不符合格式，无法提取催化")
        let item26 = (fp["next_day_focus"] as? String) ?? "关注量价配合与理想买点区间 \(String(format: "%.2f~%.2f", ctx.entryLow, ctx.entryHigh))"
        let item27 = "1日 / 3日 / 5日 / 10日自动追踪收益，不回改历史报告结论"

        let evidences = build28ItemEvidences(
            ctx: ctx,
            modelTag: modelTag,
            nowStr: nowStr,
            llmParsedOk: llmParsedOk,
            majorRisk: majorRisk,
            item1: item1, item2: item2, item3: item3, item4: item4, item5: item5,
            item6: item6, item7: item7, item8: item8, item9: item9, item10: item10,
            item11: item11, item12: item12, bullArr: bullArr, bearArr: bearArr,
            item15: item15, riskArr: riskArr, worthNow: worthNow,
            item26: item26, item27: item27, verdict: verdict
        )

        return JointResearchReport(
            code: ctx.code, name: ctx.name, tradeDate: ctx.tradeDate,
            aiEnabled: true, incomplete: false,
            researchMode: modeLabel,
            enabledModels: enabledSnapshot.map { $0.rawValue },
            activeModels: activeModels.map { $0.rawValue },
            failedModels: failed,
            judgeModel: judgeModel.rawValue,
            notice: failed.isEmpty ? "" : "部分模型调用失败：\(failed)",
            quantJudgment: "量化评分 \(String(format: "%.1f", ctx.quantScore)) · \(ctx.quantConclusion)",
            independentJudgments: round1.mapKeysAndValues { ($0.rawValue, $1.content) },
            crossReviewSummary: round2.mapKeysAndValues { ($0.rawValue, $1.content) },
            finalVerdict: verdict,
            item1CompanyBasics: item1,
            item2Industry: item2,
            item3MarketEnv: item3,
            item4Sector: item4,
            item5Trend: item5,
            item6MaStructure: item6,
            item7VolumeAmount: item7,
            item8TurnoverVolRatio: item8,
            item9RelativeStrength: item9,
            item10FundFlow: item10,
            item11Announcements: item11,
            item12FinancialRisk: item12,
            item13BullLogic: bullArr,
            item14BearLogic: bearArr,
            item15Catalysts: item15,
            item16MainRisks: riskArr,
            item17WorthBuyingNow: worthNow,
            item18EntryZone: String(format: "%.2f ~ %.2f", ctx.entryLow, ctx.entryHigh),
            item19BuyTrigger: String(format: "突破 %.2f 或回踩 %.2f", ctx.breakoutPrice, ctx.pullbackPrice),
            item20StopLoss: ctx.stopLoss,
            item21TakeProfit1: ctx.takeProfit1,
            item22TakeProfit2: ctx.takeProfit2,
            item23RewardRisk: ctx.rewardRisk,
            item24SuggestedQty: ctx.suggestedQty,
            item25InvalidCondition: ctx.invalidCondition,
            item26NextDayFocus: item26,
            item27TrackingPlan: item27,
            item28FinalVerdict: verdict,
            totalTokens: totTokens,
            totalCostUSD: totCost,
            dataSource: ctx.dataSource,
            dataTimestamp: ctx.dataTimestamp,
            fromCache: false,
            versionId: UUID().uuidString,
            createdAt: nowStr,
            strictConclusionStatus: strictStatus,
            itemEvidences: evidences
        )
    }

    private func build28ItemEvidences(
        ctx: JointResearchStockContext,
        modelTag: String,
        nowStr: String,
        llmParsedOk: Bool,
        majorRisk: Bool,
        item1: String, item2: String, item3: String, item4: String, item5: String,
        item6: String, item7: String, item8: String, item9: String, item10: String,
        item11: String, item12: String, bullArr: [String], bearArr: [String],
        item15: String, riskArr: [String], worthNow: Bool,
        item26: String, item27: String, verdict: String
    ) -> [ResearchItemEvidence] {
        let src = ctx.dataSource.isEmpty ? "未接入" : ctx.dataSource
        let ts = ctx.dataTimestamp.isEmpty ? nowStr : ctx.dataTimestamp
        let hasPrice = ctx.price > 0
        let hasSector = !ctx.sector.isEmpty && ctx.sector != "未映射"
        let hasMA = !ctx.maStructure.contains("MA5 0.00")

        return [
            ResearchItemEvidence(itemNumber: 1, title: "1. 标的与最新行情", value: item1, infoType: hasPrice ? .objectiveData : .unavailable, dataSource: src, dataTime: ts, basis: "行情快照", confidence: hasPrice ? "高" : "不可用", dataStatus: hasPrice ? "有效" : "缺失", unknownReason: hasPrice ? nil : "数据源返回为空", hasConflictOrRisk: !hasPrice),
            ResearchItemEvidence(itemNumber: 2, title: "2. 所属行业", value: item2, infoType: hasSector ? .objectiveData : .unavailable, dataSource: hasSector ? "stock_industry" : "未接入", dataTime: ts, basis: "行业映射表", confidence: hasSector ? "高" : "不可用", dataStatus: hasSector ? "有效" : "未映射", unknownReason: hasSector ? nil : "数据源未接入该股行业映射", hasConflictOrRisk: !hasSector),
            ResearchItemEvidence(itemNumber: 3, title: "3. 大盘环境", value: item3, infoType: .quantCalc, dataSource: src, dataTime: ts, basis: "指数与市场情绪量化评估", confidence: "中", dataStatus: "有效", unknownReason: nil, hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 4, title: "4. 所属板块热度", value: item4, infoType: hasSector ? .objectiveData : .unavailable, dataSource: hasSector ? "sector_rank" : "未接入", dataTime: ts, basis: "板块涨跌与热度排名", confidence: hasSector ? "中" : "不可用", dataStatus: hasSector ? "有效" : "未映射", unknownReason: hasSector ? nil : "数据源未接入", hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 5, title: "5. 趋势判断", value: item5, infoType: .aiJudgment, dataSource: modelTag, dataTime: nowStr, basis: "均线结构+模型综合研判", confidence: llmParsedOk ? "中" : "低", dataStatus: llmParsedOk ? "已生成" : "格式降级", unknownReason: llmParsedOk ? nil : "大模型回答不符合格式", hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 6, title: "6. 均线结构", value: item6, infoType: hasMA ? .objectiveData : .unavailable, dataSource: src, dataTime: ts, basis: "日线收盘价计算MA5/10/20/60", confidence: hasMA ? "高" : "不可用", dataStatus: hasMA ? "有效" : "条件不足", unknownReason: hasMA ? nil : "计算条件不足（K线不足60日或未获取）", hasConflictOrRisk: !hasMA),
            ResearchItemEvidence(itemNumber: 7, title: "7. 成交额", value: item7, infoType: ctx.amount > 0 ? .objectiveData : .unavailable, dataSource: src, dataTime: ts, basis: "真实成交额字段", confidence: ctx.amount > 0 ? "高" : "不可用", dataStatus: ctx.amount > 0 ? "有效" : "缺失", unknownReason: ctx.amount > 0 ? nil : "数据源返回为空", hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 8, title: "8. 换手率与量比", value: item8, infoType: .objectiveData, dataSource: src, dataTime: ts, basis: "行情换手率与5日量比", confidence: "高", dataStatus: ctx.turnover == "--" ? "部分缺失" : "有效", unknownReason: ctx.turnover == "--" ? "数据源未返回换手率" : nil, hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 9, title: "9. 20日相对强度", value: item9, infoType: ctx.relativeStrength != "--" ? .objectiveData : .unavailable, dataSource: src, dataTime: ts, basis: "20日累计涨跌幅计算", confidence: ctx.relativeStrength != "--" ? "高" : "不可用", dataStatus: ctx.relativeStrength != "--" ? "有效" : "条件不足", unknownReason: ctx.relativeStrength == "--" ? "计算条件不足（历史K线不足21日）" : nil, hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 10, title: "10. 主力资金流向", value: item10, infoType: .unavailable, dataSource: "未接入", dataTime: ts, basis: "资金流向接口", confidence: "不可用", dataStatus: "未接入", unknownReason: "数据源未接入（等待接入，严禁编造）", hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 11, title: "11. 公告与事件", value: item11, infoType: .unavailable, dataSource: "未接入", dataTime: ts, basis: "公司公告接口", confidence: "不可用", dataStatus: "未接入", unknownReason: "数据源未接入（等待接入，严禁编造）", hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 12, title: "12. 财务与经营风险", value: item12, infoType: .aiJudgment, dataSource: modelTag, dataTime: nowStr, basis: "模型风险提示（无独立财报源）", confidence: "低", dataStatus: "仅参考", unknownReason: "独立财报数据源未接入", hasConflictOrRisk: majorRisk),
            ResearchItemEvidence(itemNumber: 13, title: "13. 看多逻辑", value: bullArr.joined(separator: "；"), infoType: .aiJudgment, dataSource: modelTag, dataTime: nowStr, basis: "模型多头逻辑归纳", confidence: llmParsedOk ? "中" : "低", dataStatus: llmParsedOk ? "已生成" : "格式降级", unknownReason: llmParsedOk ? nil : "大模型回答不符合格式", hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 14, title: "14. 反方看空逻辑", value: bearArr.joined(separator: "；"), infoType: .aiJudgment, dataSource: modelTag, dataTime: nowStr, basis: "第二轮反方交叉质询", confidence: "中", dataStatus: "已生成", unknownReason: nil, hasConflictOrRisk: majorRisk),
            ResearchItemEvidence(itemNumber: 15, title: "15. 短线催化因素", value: item15, infoType: .aiJudgment, dataSource: modelTag, dataTime: nowStr, basis: "模型催化因素研判", confidence: llmParsedOk ? "中" : "低", dataStatus: llmParsedOk ? "已生成" : "未获取", unknownReason: llmParsedOk ? nil : "大模型回答不符合格式", hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 16, title: "16. 主要风险清单", value: riskArr.joined(separator: "；"), infoType: .aiJudgment, dataSource: modelTag, dataTime: nowStr, basis: "模型风险识别", confidence: "中", dataStatus: "已生成", unknownReason: nil, hasConflictOrRisk: majorRisk),
            ResearchItemEvidence(itemNumber: 17, title: "17. 当前是否值得买入", value: worthNow ? "满足条件可考虑" : "暂不建议直接买入", infoType: .quantCalc, dataSource: "量化+模型裁决", dataTime: nowStr, basis: "量化≥80且无重大风险否决", confidence: "中", dataStatus: "有效", unknownReason: nil, hasConflictOrRisk: !worthNow),
            ResearchItemEvidence(itemNumber: 18, title: "18. 合理买入区间", value: String(format: "%.2f ~ %.2f", ctx.entryLow, ctx.entryHigh), infoType: .quantCalc, dataSource: "TradePlanner", dataTime: ts, basis: "ATR与均线支撑计算", confidence: hasPrice ? "高" : "不可用", dataStatus: hasPrice ? "有效" : "条件不足", unknownReason: hasPrice ? nil : "计算条件不足", hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 19, title: "19. 买入触发信号", value: String(format: "突破 %.2f 或回踩 %.2f", ctx.breakoutPrice, ctx.pullbackPrice), infoType: .quantCalc, dataSource: "TradePlanner", dataTime: ts, basis: "前高突破/回踩支撑位", confidence: hasPrice ? "高" : "不可用", dataStatus: hasPrice ? "有效" : "条件不足", unknownReason: nil, hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 20, title: "20. 止损位", value: String(format: "%.2f", ctx.stopLoss), infoType: .quantCalc, dataSource: "TradePlanner", dataTime: ts, basis: "ATR风控止损线", confidence: ctx.stopLoss > 0 ? "高" : "不可用", dataStatus: ctx.stopLoss > 0 ? "有效" : "条件不足", unknownReason: nil, hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 21, title: "21. 第一止盈目标", value: String(format: "%.2f", ctx.takeProfit1), infoType: .quantCalc, dataSource: "TradePlanner", dataTime: ts, basis: "风险收益比测算", confidence: ctx.takeProfit1 > 0 ? "高" : "不可用", dataStatus: ctx.takeProfit1 > 0 ? "有效" : "条件不足", unknownReason: nil, hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 22, title: "22. 第二止盈目标", value: String(format: "%.2f", ctx.takeProfit2), infoType: .quantCalc, dataSource: "TradePlanner", dataTime: ts, basis: "3倍风险空间测算", confidence: ctx.takeProfit2 > 0 ? "高" : "不可用", dataStatus: ctx.takeProfit2 > 0 ? "有效" : "条件不足", unknownReason: nil, hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 23, title: "23. 风险收益比", value: String(format: "%.2f : 1", ctx.rewardRisk), infoType: .quantCalc, dataSource: "TradePlanner", dataTime: ts, basis: "(目标-现价)/(现价-止损)", confidence: "高", dataStatus: "有效", unknownReason: nil, hasConflictOrRisk: ctx.rewardRisk < 2.0),
            ResearchItemEvidence(itemNumber: 24, title: "24. 建议股数", value: "\(ctx.suggestedQty) 股", infoType: .quantCalc, dataSource: "2%单笔风控", dataTime: ts, basis: "账户净值2%最大亏损/100股整手", confidence: "高", dataStatus: "有效", unknownReason: nil, hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 25, title: "25. 逻辑失效条件", value: ctx.invalidCondition, infoType: .quantCalc, dataSource: "TradePlanner", dataTime: ts, basis: "跌破止损或趋势破坏条件", confidence: "高", dataStatus: "有效", unknownReason: nil, hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 26, title: "26. 下一交易日关注重点", value: item26, infoType: .aiJudgment, dataSource: modelTag, dataTime: nowStr, basis: "情景推演（非确定预测）", confidence: "中", dataStatus: "已生成", unknownReason: nil, hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 27, title: "27. 后续跟踪计划", value: item27, infoType: .quantCalc, dataSource: "SignalTracker", dataTime: nowStr, basis: "1/3/5/10日客观表现追踪", confidence: "高", dataStatus: "有效", unknownReason: nil, hasConflictOrRisk: false),
            ResearchItemEvidence(itemNumber: 28, title: "28. 最终裁决结论", value: verdict, infoType: .aiJudgment, dataSource: modelTag, dataTime: nowStr, basis: "量化+独立研判+反方交叉审查", confidence: majorRisk ? "高(风控否决)" : "中", dataStatus: "已生成", unknownReason: nil, hasConflictOrRisk: majorRisk)
        ]
    }

    public func listHistory(code rawCode: String, limit: Int = 20) -> [JointResearchReport] {
        let code = MarketRules.normalizeCode(rawCode)
        let rows = (try? db.query(
            "SELECT report_json FROM joint_research_reports WHERE code=? ORDER BY id DESC LIMIT ?",
            params: [.text(code), .int(Int64(limit))]
        )) ?? []
        let dec = JSONDecoder()
        return rows.compactMap { r in
            guard let json = r["report_json"] as? String,
                  let data = json.data(using: .utf8) else { return nil }
            return try? dec.decode(JointResearchReport.self, from: data)
        }
    }
}

private extension Dictionary {
    func mapKeysAndValues<K2: Hashable, V2>(_ transform: (Key, Value) -> (K2, V2)) -> [K2: V2] {
        var out: [K2: V2] = [:]
        for (k, v) in self {
            let (nk, nv) = transform(k, v)
            out[nk] = nv
        }
        return out
    }
}
