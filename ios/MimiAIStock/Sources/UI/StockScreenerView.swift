import SwiftUI

struct StockScreenerView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 顶部全市场扫描控制卡
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("AI 短线选股")
                                    .font(.headline)
                                    .foregroundColor(.white)
                                Text(vm.screenerStatusText)
                                    .font(.caption)
                                    .foregroundColor(MimiTheme.textMuted)
                            }
                            Spacer()
                            Button {
                                Task { await vm.runFullScreener() }
                            } label: {
                                if vm.isScreening {
                                    ProgressView().scaleEffect(0.85)
                                } else {
                                    Label("全市场扫描", systemImage: "magnifyingglass")
                                        .font(.caption.bold())
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(MimiTheme.accentBlue)
                                        .foregroundColor(.white)
                                        .cornerRadius(8)
                                }
                            }
                            .disabled(vm.isScreening)
                        }

                        if !vm.screenProgressText.isEmpty {
                            Text(vm.screenProgressText)
                                .font(.caption2)
                                .foregroundColor(MimiTheme.accentBlue)
                        }

                        if let reg = vm.lastRegime {
                            Divider().background(MimiTheme.border)
                            HStack {
                                Text("市场环境：\(reg.advice)（风险 \(reg.riskLevel)）")
                                    .font(.caption.bold())
                                    .foregroundColor(reg.allowTrade ? MimiTheme.okGreen : MimiTheme.warnAmber)
                                Spacer()
                            }
                        }

                        Text("规则：正式精选需 ≥80 分（最多 5 只，不达标允许空仓）；DeepSeek 仅做独立分析，不改量化评分与止损。")
                            .font(.caption2)
                            .foregroundColor(MimiTheme.textMuted)
                    }
                    .cardStyle()

                    // 1. 正式精选（≥80分）
                    HStack {
                        Text("正式精选（≥80分）")
                            .font(.subheadline.bold())
                            .foregroundColor(MimiTheme.accentBlue)
                        Spacer()
                        Text("\(vm.formalPicks.count)/5 只")
                            .font(.caption.bold().monospacedDigit())
                            .foregroundColor(MimiTheme.textMuted)
                    }

                    if vm.formalPicks.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("今日空仓观察")
                                .font(.subheadline.bold())
                                .foregroundColor(MimiTheme.warnAmber)
                            Text(vm.watchlistMessage.isEmpty ? "暂无达到 80 分精选门槛的股票，严禁降标凑数。" : vm.watchlistMessage)
                                .font(.caption)
                                .foregroundColor(MimiTheme.textMuted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardStyle()
                    } else {
                        ForEach(vm.formalPicks) { item in
                            PickDecisionCard(item: item, isFormal: true, vm: vm)
                        }
                    }

                    // 2. 候补观察（75~79分）
                    if !vm.backupPicks.isEmpty {
                        HStack {
                            Text("候补观察（75~79分 · 仅参考）")
                                .font(.subheadline.bold())
                                .foregroundColor(MimiTheme.warnAmber)
                            Spacer()
                            Text("\(vm.backupPicks.count) 只")
                                .font(.caption.bold().monospacedDigit())
                                .foregroundColor(MimiTheme.textMuted)
                        }
                        .padding(.top, 4)

                        ForEach(vm.backupPicks) { item in
                            PickDecisionCard(item: item, isFormal: false, vm: vm)
                        }
                    }
                }
                .padding(16)
            }
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle("AI选股")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct PickDecisionCard: View {
    let item: WatchlistItem
    let isFormal: Bool
    @ObservedObject var vm: AppViewModel
    @State private var expandedAI: Bool = false

    private var aiResult: DeepSeekStockAnalysis? {
        vm.stockAIResults[item.code]
    }

    private var isAnalyzing: Bool {
        vm.analyzingCodes.contains(item.code)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 顶部：股票名称、代码、正式/候补徽章、现价、量化评分
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(isFormal ? "正式精选" : "候补")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((isFormal ? MimiTheme.accentBlue : MimiTheme.warnAmber).opacity(0.2))
                            .foregroundColor(isFormal ? MimiTheme.accentBlue : MimiTheme.warnAmber)
                            .cornerRadius(4)

                        Text("\(item.name) \(item.code)")
                            .font(.headline)
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }

                    Text("状态 \(item.evaluation.stateCode.rawValue): \(item.evaluation.stateLabel) · \(item.evaluation.conclusion)")
                        .font(.caption)
                        .foregroundColor(MimiTheme.accentBlue)
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 3) {
                    Text(String(format: "%.2f 元", item.price))
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundColor(MimiTheme.stockUp)
                    Text(String(format: "量化 %.1f分", item.score))
                        .font(.caption.bold().monospacedDigit())
                        .foregroundColor(isFormal ? MimiTheme.stockUp : MimiTheme.warnAmber)
                }
            }

            // 中间：买入条件、止损止盈、主要风险
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("买入区间：\(item.evaluation.entryZone)")
                    Spacer()
                    Text("止损：\(String(format: "%.2f", item.evaluation.stopLoss))")
                        .foregroundColor(MimiTheme.stockDown)
                    Text("止盈：\(String(format: "%.2f", item.evaluation.takeProfit))")
                        .foregroundColor(MimiTheme.stockUp)
                }
                .font(.caption.monospacedDigit())
                .foregroundColor(.white)

                Text("主要风险：\(item.evaluation.riskHint)")
                    .font(.caption2)
                    .foregroundColor(MimiTheme.warnAmber)
            }
            .padding(10)
            .background(MimiTheme.bgMain)
            .cornerRadius(8)

            // DeepSeek 独立判断摘要栏（默认折叠详情）
            HStack {
                if let ai = aiResult {
                    Text("DeepSeek：\(ai.decision) · \(ai.alignment)")
                        .font(.caption.bold())
                        .foregroundColor(ai.decision == "买入" ? MimiTheme.stockUp : (ai.decision == "回避" ? MimiTheme.stockDown : MimiTheme.warnAmber))
                    Text("(\(ai.origin.rawValue))")
                        .font(.caption2)
                        .foregroundColor(MimiTheme.textMuted)
                } else {
                    Text(isFormal ? "DeepSeek：未分析" : "候补股可手动触发 DeepSeek 分析")
                        .font(.caption)
                        .foregroundColor(MimiTheme.textMuted)
                }

                Spacer()

                if isAnalyzing {
                    ProgressView().scaleEffect(0.75)
                } else {
                    Button(expandedAI ? "收起详情" : "AI 详情") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            expandedAI.toggle()
                        }
                    }
                    .font(.caption.bold())
                    .foregroundColor(MimiTheme.accentBlue)
                }
            }

            // 折叠区：点击展开详细 AI 分析 + 手动触发/重测
            if expandedAI {
                VStack(alignment: .leading, spacing: 6) {
                    if let ai = aiResult {
                        if !ai.errorMessage.isEmpty {
                            Text("降级提示：\(ai.errorMessage)")
                                .font(.caption2)
                                .foregroundColor(MimiTheme.warnAmber)
                        }
                        if !ai.summary.isEmpty {
                            Text("结论：\(ai.summary)")
                                .font(.caption)
                                .foregroundColor(.white)
                        }
                        if !ai.reasons.isEmpty {
                            Text("理由：\(ai.reasons.joined(separator: "；"))")
                                .font(.caption2)
                                .foregroundColor(MimiTheme.textMuted)
                        }
                        Text("AI 风险：\(ai.mainRisk)")
                            .font(.caption2)
                            .foregroundColor(MimiTheme.warnAmber)
                        Text("等待条件：\(ai.waitCondition)")
                            .font(.caption2)
                            .foregroundColor(MimiTheme.textMuted)
                        Text("模型：\(ai.modelName) · 时间：\(ai.analyzedAt) · \(ai.origin.rawValue)")
                            .font(.caption2)
                            .foregroundColor(MimiTheme.textMuted)
                    } else {
                        Text("尚未请求 DeepSeek 分析，点击下方按钮可按需分析。")
                            .font(.caption2)
                            .foregroundColor(MimiTheme.textMuted)
                    }

                    HStack {
                        Button(aiResult == nil ? "请求 DeepSeek 分析" : "重新分析") {
                            Task { await vm.analyzeStockWithDeepSeek(item, forceRefresh: aiResult != nil) }
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(MimiTheme.accentBlue.opacity(0.2))
                        .foregroundColor(MimiTheme.accentBlue)
                        .cornerRadius(6)
                        .disabled(isAnalyzing)

                        Spacer()

                        Button("模拟买入") {
                            vm.submitPaperBuy(code: item.code, name: item.name, price: item.price)
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(MimiTheme.stockUp.opacity(0.2))
                        .foregroundColor(MimiTheme.stockUp)
                        .cornerRadius(6)
                    }
                    .padding(.top, 2)
                }
                .padding(10)
                .background(MimiTheme.bgElevated)
                .cornerRadius(8)
            }
        }
        .cardStyle()
    }
}
