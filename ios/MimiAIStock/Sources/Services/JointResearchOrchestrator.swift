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

public struct JointResearchReport: Codable, Equatable, Identifiable {
    public var id: String { "\(code)_\(tradeDate)_\(researchMode)" }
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
            let r3Sys = "你是首席裁决官 GPT。请综合三模型第一轮独立结论与第二轮反方质疑进行最终裁决；若任一模型发现重大财务或公告风险，必须暂停买入建议。输出完整28项标准研究报告 JSON。"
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
            let r3Sys = "你是主裁决模型 \(judgeModel.displayName)。请综合双模型独立研究与反方质疑，输出完整28项标准研究报告 JSON。"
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
            let r3Sys = "请完成全部15项单模型研究任务（基本面/行业/大盘/板块/技术/量价/公告风险/看多/看空/买入区间/止损止盈/盈亏比/仓位/反方质疑/自我交叉审查/最终裁决），结合前两轮输出修正后的完整28项标准研究报告 JSON。"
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

        var verdict = (fp["final_verdict"] as? String) ?? (fp["decision"] as? String) ?? (majorRisk ? "暂停买入（发现重大风险）" : "观望")
        if majorRisk && verdict.contains("买入") && !verdict.contains("不") && !verdict.contains("暂停") {
            verdict = "暂停买入（交叉审查发现重大风险）"
        }

        let bullArr = (fp["bull_logic"] as? [String]) ?? ["量化结构支撑"]
        let bearArr = (fp["bear_logic"] as? [String]) ?? round2.values.map { String($0.content.prefix(120)) }
        let riskArr = (fp["main_risks"] as? [String]) ?? ["短线波动与止损风险"]
        let worthNow = majorRisk ? false : ((fp["worth_buying_now"] as? Bool) ?? false)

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
            item1CompanyBasics: (fp["company_basics"] as? String) ?? "\(ctx.name)(\(ctx.code))",
            item2Industry: (fp["industry"] as? String) ?? (ctx.sector.isEmpty ? "未获取" : ctx.sector),
            item3MarketEnv: (fp["market_env"] as? String) ?? ctx.marketEnv,
            item4Sector: ctx.sector.isEmpty ? "未映射" : ctx.sector,
            item5Trend: (fp["trend"] as? String) ?? "参见均线与量化评分",
            item6MaStructure: ctx.maStructure,
            item7VolumeAmount: String(format: "成交额 %.2f 亿", ctx.amount / 1e8),
            item8TurnoverVolRatio: "换手 \(ctx.turnover) · 量比 \(ctx.volRatio)",
            item9RelativeStrength: (fp["relative_strength"] as? String) ?? ctx.relativeStrength,
            item10FundFlow: ctx.fundFlow,
            item11Announcements: ctx.announcements,
            item12FinancialRisk: (fp["financial_risk"] as? String) ?? "未获取独立财报源",
            item13BullLogic: bullArr,
            item14BearLogic: bearArr,
            item15Catalysts: (fp["catalysts"] as? String) ?? "无独立公告催化",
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
            item26NextDayFocus: (fp["next_day_focus"] as? String) ?? "关注量价配合与理想买点区间",
            item27TrackingPlan: "1日 / 3日 / 5日自动追踪收益、MFE 与 MAE",
            item28FinalVerdict: verdict,
            totalTokens: totTokens,
            totalCostUSD: totCost,
            dataSource: ctx.dataSource,
            dataTimestamp: ctx.dataTimestamp,
            fromCache: false
        )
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
