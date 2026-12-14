import SwiftUI

struct SingleStockAnalysisView: View {
    @ObservedObject var vm: AppViewModel
    @State private var queryText: String = ""
    @State private var initialCodeLoaded: Bool = false
    @State private var subPanel: Int = 0 // 0: 分析结果, 1: 自选股, 2: 历史分析
    @State private var alertMessage: String = ""
    @State private var selectedTopic: SingleStockAnalysisTopic? = nil
    @State private var specializedReport: JointResearchReport? = nil

    var initialCode: String? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                searchHeaderCard
                panelSwitcher
                if subPanel == 0 {
                    if let res = vm.singleStockResult {
                        resultContent(res)
                    } else {
                        emptyPromptCard
                    }
                } else if subPanel == 1 {
                    watchlistPanel
                } else {
                    historyPanel
                }
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("个股智能分析")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if !initialCodeLoaded, let c = initialCode, !c.isEmpty {
                initialCodeLoaded = true
                queryText = c
                await vm.analyzeSingleStock(rawInput: c)
            }
        }
    }

    private var searchHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("全市场 A 股智能分析（主板 / 创业板 / 科创板 / 北交所）")
                .font(.caption.bold())
                .foregroundColor(MimiTheme.accentBlue)

            HStack(spacing: 8) {
                TextField("输入代码或简称（如 600519 / 平安银行）", text: $queryText)
                    .textFieldStyle(.roundedBorder)
                    .autocapitalization(.allCharacters)
                    .disableAutocorrection(true)

                Button {
                    Task {
                        subPanel = 0
                        await vm.analyzeSingleStock(rawInput: queryText, runDeepSeek: false)
                    }
                } label: {
                    if vm.isAnalyzingSingleStock {
                        ProgressView().scaleEffect(0.8)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                    } else {
                        Text("量化分析")
                            .font(.caption.bold())
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(MimiTheme.accentBlue)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                    }
                }
                .disabled(vm.isAnalyzingSingleStock || queryText.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            let suggestions = queryText.trimmingCharacters(in: .whitespaces).isEmpty ? [] : vm.searchStocks(query: queryText)
            if !suggestions.isEmpty && vm.singleStockResult?.code != SingleStockAnalyzerService.parseStockCode(queryText) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestions.prefix(6)) { m in
                            Button {
                                queryText = m.code
                                subPanel = 0
                                Task { await vm.analyzeSingleStock(rawInput: m.code, runDeepSeek: false) }
                            } label: {
                                Text("\(m.name) \(m.code) · \(m.boardLabel)")
                                    .font(.caption2)
                                    .padding(.horizontal, 8).padding(.vertical, 5)
                                    .background(MimiTheme.bgElevated).foregroundColor(.white).cornerRadius(6)
                            }
                        }
                    }
                }
            }

            if !vm.singleStockError.isEmpty {
                Text(vm.singleStockError)
                    .font(.caption2).foregroundColor(MimiTheme.warnAmber)
            }
        }
        .cardStyle()
    }

    private var panelSwitcher: some View {
        Picker("模块", selection: $subPanel) {
            Text("当前分析").tag(0)
            Text("自选股(\(vm.userWatchlist.count))").tag(1)
            Text("历史记录(\(vm.stockAnalysisHistory.count))").tag(2)
        }
        .pickerStyle(.segmented)
    }

    private var emptyPromptCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("输入任意 A 股代码或名称开始分析")
                .font(.subheadline.bold()).foregroundColor(.white)
            Text("系统将自动获取不复权最新行情与 K 线，复用正式量化评分引擎与交易计划模块，并可触发 DeepSeek 深度分析（严禁编造新闻与价格）。")
                .font(.caption).foregroundColor(MimiTheme.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    @ViewBuilder
    private func resultContent(_ r: SingleStockAnalysisResult) -> some View {
        conclusionCard(r)
        specializedAITopicsCard(r)
        marketQuoteCard(r)
        quantScoreCard(r)
        buyPricePlanCard(r)
        riskExitPlanCard(r)
        positionSizingCard(r)
        holdingLinkageCard(r)
        deepSeekAnalysisCard(r)
        watchlistAndAlertsCard(r)
    }

    private func specializedAITopicsCard(_ r: SingleStockAnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("专项 AI 研究（手动选模型启动，默认仅量化）")
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                Spacer()
                Text("10 项独立入口")
                    .font(.caption2)
                    .foregroundColor(MimiTheme.accentBlue)
            }
            Text("点击任一专项按钮后选择 1 个或多个可用大模型启动；专项分析仅执行对应任务，区分客观事实、推测与模型观点。")
                .font(.caption2)
                .foregroundColor(MimiTheme.textMuted)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(SingleStockAnalysisTopic.allCases) { topic in
                    Button {
                        selectedTopic = topic
                    } label: {
                        Text(topic.rawValue)
                            .font(.caption2.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 6)
                            .background(MimiTheme.bgElevated)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(MimiTheme.border, lineWidth: 1))
                    }
                }
            }
        }
        .cardStyle()
        .sheet(item: $selectedTopic) { topic in
            ManualModelPickerSheet(
                title: "\(r.code) \(r.name) · \(topic.rawValue)",
                vm: vm,
                onConfirm: { models in
                    let rep = await vm.runManualJointResearch(
                        code: r.code,
                        name: r.name,
                        topic: "\(topic.rawValue)：\(topic.promptFocus)",
                        selectedModels: models,
                        forceRefresh: true
                    )
                    specializedReport = rep
                }
            )
        }
        .sheet(item: $specializedReport) { rep in
            JointResearchDetailSheet(report: rep)
        }
    }

    private func conclusionCard(_ r: SingleStockAnalysisResult) -> some View {
        let color: Color = {
            switch r.conclusion {
            case .worthBuying: return MimiTheme.stockUp
            case .waitPullback, .waitBreakout, .holdWatch: return MimiTheme.warnAmber
            case .notRecommended, .insufficientData: return MimiTheme.textMuted
            }
        }()
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(r.name) \(r.code)")
                    .font(.headline).foregroundColor(.white)
                Text(r.boardLabel)
                    .font(.caption2.bold())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(MimiTheme.accentBlue.opacity(0.2)).foregroundColor(MimiTheme.accentBlue).cornerRadius(4)
                Spacer()
                Text(r.conclusion.rawValue)
                    .font(.subheadline.bold())
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(color.opacity(0.22)).foregroundColor(color).cornerRadius(6)
            }
            ForEach(r.conclusionReasons, id: \.self) { reason in
                Text("• \(reason)")
                    .font(.caption).foregroundColor(.white)
            }
            if !r.waitConditions.isEmpty {
                Text("等待条件：\(r.waitConditions.joined(separator: "；"))")
                    .font(.caption2).foregroundColor(MimiTheme.warnAmber)
            }
        }
        .cardStyle()
    }

    private func marketQuoteCard(_ r: SingleStockAnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("1. 基础行情")
                    .font(.subheadline.bold()).foregroundColor(.white)
                Spacer()
                Text("\(r.dataSource) [\(r.dataStatus)] · \(r.updatedAt)")
                    .font(.caption2)
                    .foregroundColor(r.dataStatus == "实时" ? MimiTheme.okGreen : MimiTheme.warnAmber)
            }
            Divider().background(MimiTheme.border)
            if let q = r.quote, r.isDataNormal {
                HStack {
                    Text(String(format: "%.2f 元", q.price))
                        .font(.title3.bold().monospacedDigit())
                        .foregroundColor(MimiTheme.pnlColor(q.pctChg))
                    Text(String(format: "%+.2f%%", q.pctChg))
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundColor(MimiTheme.pnlColor(q.pctChg))
                    Spacer()
                    Text("交易所：\(r.exchangeLabel)")
                        .font(.caption2).foregroundColor(MimiTheme.textMuted)
                }
                HStack {
                    Text(String(format: "成交额 %.2f亿", q.amount / 1e8))
                    Spacer()
                    Text("换手 \(q.turnover.map { String(format: "%.2f%%", $0) } ?? "--")")
                    Spacer()
                    Text("量比 \(q.volumeRatio.map { String(format: "%.2f", $0) } ?? "--")")
                    Spacer()
                    Text("总市值 \(q.totalMv.map { String(format: "%.0f亿", $0 / 1e8) } ?? "--")")
                }
                .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
            } else {
                Text(r.isSuspended ? "股票停牌中，暂无实时成交价。" : "未获取到有效实时/延迟行情，严禁使用成本或缓存冒充现价。")
                    .font(.caption).foregroundColor(MimiTheme.warnAmber)
            }
        }
        .cardStyle()
    }

    private func quantScoreCard(_ r: SingleStockAnalysisResult) -> some View {
        let s = r.scoreDetail.subScores
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("2. 正式量化评分（80分精选门槛）")
                    .font(.subheadline.bold()).foregroundColor(.white)
                Spacer()
                Text(String(format: "%.1f 分", r.scoreDetail.score))
                    .font(.headline.bold().monospacedDigit())
                    .foregroundColor(r.passes80Threshold ? MimiTheme.stockUp : MimiTheme.textMuted)
            }
            Divider().background(MimiTheme.border)
            Text(String(format: "趋势 %.0f/25 · 量价 %.0f/20 · 板块 %.0f/20 · 资金 %.0f/15 · 形态 %.0f/15 · 风险扣分 -%.0f",
                        s.trend, s.volAmt, s.sector, s.fundFlow, s.pattern, s.riskDeduct))
                .font(.caption2.monospacedDigit()).foregroundColor(.white)
            if !r.scoreDetail.reasons.isEmpty {
                Text("加分项：\(r.scoreDetail.reasons.joined(separator: "、"))")
                    .font(.caption2).foregroundColor(MimiTheme.okGreen)
            }
            if !r.scoreDetail.riskHints.isEmpty {
                Text("扣分/风险：\(r.scoreDetail.riskHints.joined(separator: "、"))")
                    .font(.caption2).foregroundColor(MimiTheme.warnAmber)
            }
        }
        .cardStyle()
    }

    private func buyPricePlanCard(_ r: SingleStockAnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("3. 买入价格分析")
                .font(.subheadline.bold()).foregroundColor(.white)
            Divider().background(MimiTheme.border)
            if r.hasReliablePricePlan {
                HStack {
                    Text(String(format: "理想区间：%.2f ~ %.2f", r.entryLow, r.entryHigh))
                    Spacer()
                    Text(String(format: "偏离：%+.2f%%", r.deviationPct))
                        .foregroundColor(r.deviationPct > 1.0 ? MimiTheme.warnAmber : MimiTheme.okGreen)
                }
                .font(.caption.bold().monospacedDigit()).foregroundColor(.white)
                HStack {
                    Text(String(format: "回踩参考：%.2f", r.pullbackPrice))
                    Spacer()
                    Text(String(format: "突破触发：%.2f", r.breakoutPrice))
                    Spacer()
                    Text("适合现价买：\(r.suitableToBuyNow ? "是" : "否")")
                        .foregroundColor(r.suitableToBuyNow ? MimiTheme.okGreen : MimiTheme.warnAmber)
                }
                .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
                if !r.chaseWarning.isEmpty {
                    Text("⚠️ \(r.chaseWarning)")
                        .font(.caption2.bold()).foregroundColor(MimiTheme.stockUp)
                }
                Text("依据：\(r.pricePlanBasis)")
                    .font(.caption2).foregroundColor(MimiTheme.textMuted)
            } else {
                Text("数据不足，无法可靠计算买入区间，严禁由 AI 编造价格。")
                    .font(.caption).foregroundColor(MimiTheme.warnAmber)
            }
        }
        .cardStyle()
    }

    private func riskExitPlanCard(_ r: SingleStockAnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("4. 卖出与风险计划（\(r.holdCycle)）")
                .font(.subheadline.bold()).foregroundColor(.white)
            Divider().background(MimiTheme.border)
            if r.hasReliablePricePlan {
                HStack {
                    Text(String(format: "止损：%.2f", r.stopLoss)).foregroundColor(MimiTheme.stockDown)
                    Spacer()
                    Text(String(format: "止盈1：%.2f", r.takeProfit1)).foregroundColor(MimiTheme.stockUp)
                    Spacer()
                    Text(String(format: "止盈2：%.2f", r.takeProfit2)).foregroundColor(MimiTheme.stockUp)
                    Spacer()
                    Text(String(format: "盈亏比 %.1f:1", r.rewardRisk)).foregroundColor(.white)
                }
                .font(.caption.bold().monospacedDigit())
                ForEach(r.exitConditions, id: \.self) { cond in
                    Text("• 退出条件：\(cond)")
                        .font(.caption2).foregroundColor(MimiTheme.textMuted)
                }
            } else {
                Text("暂无可靠止损止盈计算。")
                    .font(.caption2).foregroundColor(MimiTheme.textMuted)
            }
        }
        .cardStyle()
    }

    private func positionSizingCard(_ r: SingleStockAnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("5. 仓位计算（双账户资金严格隔离）")
                .font(.subheadline.bold()).foregroundColor(.white)
            Divider().background(MimiTheme.border)
            sizingRow(r.paperSizing)
            if let live = r.liveSizing {
                Divider().background(MimiTheme.border)
                sizingRow(live)
            } else {
                Text("实盘账户：未配置实盘可用资金，不虚构实盘可买股数。")
                    .font(.caption2).foregroundColor(MimiTheme.textMuted)
            }
        }
        .cardStyle()
    }

    private func sizingRow(_ s: AccountPositionSizing) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("\(s.accountLabel)（可用 ¥\(String(format: "%.0f", s.availCash)) · 2%风控）")
                    .font(.caption.bold()).foregroundColor(MimiTheme.accentBlue)
                Spacer()
                Text(s.canBuy100Shares ? "建议 \(s.suggestedQty) 股" : "不建议买入")
                    .font(.caption.bold()).foregroundColor(s.canBuy100Shares ? .white : MimiTheme.warnAmber)
            }
            if s.canBuy100Shares {
                Text(String(format: "预计金额 ¥%.0f（占比 %.1f%%）· 预计费用 ¥%.2f · 止损最大亏损 ¥%.2f",
                            s.estimatedAmount, s.accountRatioPct, s.estimatedFees, s.maxLossOnStop))
                    .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
            } else {
                Text("限制原因：\(s.blockReason)")
                    .font(.caption2).foregroundColor(MimiTheme.warnAmber)
            }
        }
    }

    @ViewBuilder
    private func holdingLinkageCard(_ r: SingleStockAnalysisResult) -> some View {
        if r.liveHolding != nil || r.paperHolding != nil {
            VStack(alignment: .leading, spacing: 6) {
                Text("6. 我的持仓联动诊断")
                    .font(.subheadline.bold()).foregroundColor(.white)
                if let lh = r.liveHolding {
                    Text(String(format: "实盘持仓：%d股（可卖 %d股）· 浮盈 %+.2f（%+.2f%%）· 建议：%@",
                                lh.qty, lh.availQty, lh.floatingPnl, lh.floatingPnlPct, lh.diagnosisTag.rawValue))
                        .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.warnAmber)
                }
                if let ph = r.paperHolding {
                    Text(String(format: "模拟持仓：%d股（可卖 %d股）· 浮盈 %+.2f（%+.2f%%）· 建议：%@",
                                ph.qty, ph.availQty, ph.floatingPnl, ph.floatingPnlPct, ph.diagnosisTag.rawValue))
                        .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.accentBlue)
                }
            }
            .cardStyle()
        }
    }

    private func deepSeekAnalysisCard(_ r: SingleStockAnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("DeepSeek AI 独立分析（不修改量化参数）")
                    .font(.subheadline.bold()).foregroundColor(.white)
                Spacer()
                Button("重测 AI") {
                    Task { await vm.analyzeSingleStock(rawInput: r.code, runDeepSeek: true, forceRefreshAI: true) }
                }
                .font(.caption2.bold())
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(MimiTheme.border).foregroundColor(.white).cornerRadius(6)
            }
            Divider().background(MimiTheme.border)
            if let ai = r.aiReport {
                Text(String(format: "来源：%@ · 模型：%@ · %@ · %d tok ($%.5f) · %@", ai.origin.rawValue, ai.modelName, ai.thinkingMode, ai.totalTokens, ai.estimatedCostUSD, ai.analyzedAt))
                    .font(.caption2).foregroundColor(MimiTheme.accentBlue)
                Text("核心逻辑：\(ai.coreLogic)").font(.caption).foregroundColor(.white)
                Text("技术形态：\(ai.patternExplanation)").font(.caption2).foregroundColor(MimiTheme.textMuted)
                Text("板块环境：\(ai.sectorMarketEnv)").font(.caption2).foregroundColor(MimiTheme.textMuted)
                Text("催化因素：\(ai.catalysts)").font(.caption2).foregroundColor(MimiTheme.textMuted)
                Text("主要风险：\(ai.mainRisks)").font(.caption2).foregroundColor(MimiTheme.warnAmber)
                Text("短线1~5天：\(ai.shortTermSuitability)").font(.caption2).foregroundColor(.white)
                Text("AI意见：\(ai.finalOpinion)").font(.caption.bold()).foregroundColor(MimiTheme.okGreen)
                Text("注：\(ai.newsNotice)").font(.caption2).foregroundColor(MimiTheme.textMuted)
            } else {
                Text("当前未调用 DeepSeek（可能因行情数据不足或未触发）。")
                    .font(.caption2).foregroundColor(MimiTheme.textMuted)
            }
        }
        .cardStyle()
    }

    private func watchlistAndAlertsCard(_ r: SingleStockAnalysisResult) -> some View {
        let inWatch = vm.userWatchlist.contains(where: { $0.code == r.code })
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("自选股与价格提醒（来源：\(r.dataSource) · \(r.dataStatus)）")
                    .font(.caption.bold()).foregroundColor(.white)
                Spacer()
                Button(inWatch ? "移出自选" : "加入自选") {
                    vm.toggleWatchlist(code: r.code, name: r.name)
                }
                .font(.caption2.bold())
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(inWatch ? MimiTheme.border : MimiTheme.accentBlue)
                .foregroundColor(.white).cornerRadius(6)
            }
            if r.hasReliablePricePlan {
                let srcNote = "来源：\(r.dataSource)(\(r.dataStatus))"
                HStack(spacing: 6) {
                    alertBtn("理想买点", price: r.entryHigh, type: .idealEntryZone, code: r.code, name: r.name, note: srcNote)
                    alertBtn("突破触发", price: r.breakoutPrice, type: .breakoutTrigger, code: r.code, name: r.name, note: srcNote)
                    alertBtn("止损提醒", price: r.stopLoss, type: .hitStopLoss, code: r.code, name: r.name, note: srcNote)
                    alertBtn("止盈提醒", price: r.takeProfit1, type: .hitTP1, code: r.code, name: r.name, note: srcNote)
                }
            }
            if !alertMessage.isEmpty {
                Text(alertMessage).font(.caption2).foregroundColor(MimiTheme.okGreen)
            }
        }
        .cardStyle()
    }

    private func alertBtn(_ title: String, price: Double, type: SmartAlertType, code: String, name: String, note: String) -> some View {
        Button {
            vm.addPriceAlert(code: code, name: name, type: type, targetPrice: price, note: note)
            alertMessage = "已设置 \(title) @ \(String(format: "%.2f", price))（\(note)）"
        } label: {
            Text("\(title)\n\(String(format: "%.2f", price))")
                .font(.caption2.monospacedDigit())
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(MimiTheme.bgElevated).foregroundColor(.white).cornerRadius(6)
        }
    }

    @ViewBuilder
    private var watchlistPanel: some View {
        if vm.userWatchlist.isEmpty {
            Text("暂无自选股。分析个股后可点击「加入自选」保存。")
                .font(.caption).foregroundColor(MimiTheme.textMuted).cardStyle()
        } else {
            ForEach(vm.userWatchlist) { w in
                HStack {
                    Button {
                        queryText = w.code
                        subPanel = 0
                        Task { await vm.analyzeSingleStock(rawInput: w.code, runDeepSeek: true) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(w.name) \(w.code)")
                                .font(.subheadline.bold()).foregroundColor(.white)
                            Text("上次评分 \(String(format: "%.1f", w.lastScore)) · \(w.lastConclusion.isEmpty ? "待分析" : w.lastConclusion) · \(w.lastAnalyzedAt)")
                                .font(.caption2).foregroundColor(MimiTheme.textMuted)
                        }
                    }
                    Spacer()
                    Button {
                        vm.toggleWatchlist(code: w.code, name: w.name)
                    } label: {
                        Image(systemName: "trash").foregroundColor(MimiTheme.stockUp)
                    }
                }
                .cardStyle()
            }
        }
    }

    @ViewBuilder
    private var historyPanel: some View {
        if vm.stockAnalysisHistory.isEmpty {
            Text("暂无个股分析历史记录。")
                .font(.caption).foregroundColor(MimiTheme.textMuted).cardStyle()
        } else {
            ForEach(vm.stockAnalysisHistory) { h in
                Button {
                    queryText = h.code
                    subPanel = 0
                    Task { await vm.analyzeSingleStock(rawInput: h.code, runDeepSeek: true) }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("\(h.name) \(h.code) · \(h.finalConclusion)")
                                .font(.caption.bold()).foregroundColor(.white)
                            Spacer()
                            Text(String(format: "%.1f分 @ %.2f", h.quantScore, h.price))
                                .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.accentBlue)
                        }
                        Text("区间 \(String(format: "%.2f~%.2f", h.entryLow, h.entryHigh)) · 止损 \(String(format: "%.2f", h.stopLoss)) · 止盈1 \(String(format: "%.2f", h.takeProfit1))")
                            .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
                        Text("\(h.analyzedAt) · \(h.aiOrigin) · \(h.aiOpinion)")
                            .font(.caption2).foregroundColor(MimiTheme.textMuted)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle()
                }
                .buttonStyle(.plain)
            }
        }
    }
}
