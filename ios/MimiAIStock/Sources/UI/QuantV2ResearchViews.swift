import SwiftUI

// MARK: - V2 全市场六策略 + 安心买入 + 联合投研中心

enum V2HubTab: String, CaseIterable, Identifiable {
    case funnelAndCoverage = "漏斗与扫描"
    case sixStrategies = "六大策略"
    case safeBuy = "安心买入"
    case potentialPool = "潜力观察"
    case jointResearch = "联合投研"
    case strategyPerf = "策略表现"

    var id: String { rawValue }
}

struct QuantV2HubView: View {
    @ObservedObject var vm: AppViewModel
    @State private var selectedTab: V2HubTab

    init(vm: AppViewModel, initialTab: V2HubTab = .funnelAndCoverage) {
        self.vm = vm
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(V2HubTab.allCases) { tab in
                        Button {
                            selectedTab = tab
                        } label: {
                            Text(tab.rawValue)
                                .font(.caption.bold())
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(selectedTab == tab ? MimiTheme.accentBlue : MimiTheme.bgCard)
                                .foregroundColor(selectedTab == tab ? .white : MimiTheme.textMuted)
                                .cornerRadius(16)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16)
                                        .stroke(MimiTheme.border, lineWidth: 1)
                                )
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
            }
            .background(MimiTheme.bgMain)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedTab {
                    case .funnelAndCoverage:
                        ScanCoverageAndFunnelView(vm: vm)
                    case .sixStrategies:
                        SixStrategiesV2View(vm: vm)
                    case .safeBuy:
                        SafeBuyResearchV2View(vm: vm)
                    case .potentialPool:
                        PotentialPoolV2View(vm: vm)
                    case .jointResearch:
                        JointResearchListV2View(vm: vm)
                    case .strategyPerf:
                        StrategyPerformanceV2View(vm: vm)
                    }
                }
                .padding()
            }
            .background(MimiTheme.bgMain)
        }
        .navigationTitle("全市场智能投研 2.0")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await vm.runFullScreener() }
                } label: {
                    if vm.isScreening {
                        ProgressView().scaleEffect(0.8)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(vm.isScreening)
            }
        }
    }
}

// MARK: - 1. 全市场扫描覆盖统计与五层漏斗

struct ScanCoverageAndFunnelView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let env = vm.marketEnvV2 {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("独立市场环境")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                        Spacer()
                        Text("\(env.regimeLabel) · \(String(format: "%.0f", env.envScore))分")
                            .font(.caption.bold())
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(envColor(env.regimeLabel).opacity(0.2))
                            .foregroundColor(envColor(env.regimeLabel))
                            .cornerRadius(6)
                    }
                    Text(env.indexSummary)
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(MimiTheme.textMuted)
                    HStack(spacing: 12) {
                        if let to = env.totalTurnoverYi {
                            Text("两市成交 \(String(format: "%.0f", to))亿")
                                .font(.caption2).foregroundColor(.white)
                        }
                        if let u = env.upCount, let d = env.downCount {
                            Text("涨 \(u) / 跌 \(d)")
                                .font(.caption2).foregroundColor(.white)
                        }
                        if let lu = env.limitUpCount, let ld = env.limitDownCount {
                            Text("涨停 \(lu) / 跌停 \(ld)")
                                .font(.caption2).foregroundColor(MimiTheme.warnAmber)
                        }
                    }
                    Text(env.sentimentNote)
                        .font(.caption2)
                        .foregroundColor(MimiTheme.textMuted)
                    Text("风控建议：\(env.riskAdvice)（建议开仓门槛 ≥\(String(format: "%.0f", env.suggestedMinScore))分）")
                        .font(.caption2)
                        .foregroundColor(env.allowEmptyPosition ? MimiTheme.warnAmber : MimiTheme.okGreen)
                }
                .cardStyle()
            }

            if let cov = vm.coverageReport {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("全市场扫描覆盖统计（沪深北A股）")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                        Spacer()
                        Text(cov.dataStatus)
                            .font(.caption2.bold())
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(MimiTheme.accentBlue.opacity(0.2))
                            .foregroundColor(MimiTheme.accentBlue)
                            .cornerRadius(4)
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        metricCell("全市场股票总数", "\(cov.totalMarketCount) 只")
                        metricCell("实际扫描成功", "\(cov.scannedSuccessCount) 只")
                        metricCell("扫描失败数量", "\(cov.failedCount) 只")
                        metricCell("延迟行情数量", "\(cov.delayedCount) 只")
                        metricCell("缺失数据数量", "\(cov.missingDataCount) 只")
                        metricCell("被过滤数量", "\(cov.filteredCount) 只")
                        metricCell("最终候选数量", "\(cov.finalCandidateCount) 只")
                        metricCell("行情来源", cov.dataSource)
                    }
                    Text("更新时间：\(cov.updatedAt) · 耗时 \(String(format: "%.1f", cov.scanDurationSec)) 秒")
                        .font(.caption2)
                        .foregroundColor(MimiTheme.textMuted)
                }
                .cardStyle()
            } else {
                emptyPlaceholder("尚未执行全市场扫描，请点击右上角刷新按钮运行扫描。")
            }

            if let f = vm.funnelSummary {
                VStack(alignment: .leading, spacing: 8) {
                    Text("五层选股漏斗")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                    funnelRow("L1 全市场基础股票池", count: f.layer1Market, total: max(1, f.layer1Market), color: MimiTheme.textMuted)
                    funnelRow("L2 六策略初筛池", count: f.layer2Screened, total: max(1, f.layer1Market), color: MimiTheme.accentBlue)
                    funnelRow("L3 重点观察池 (20~50只)", count: f.layer3Focus, total: max(1, f.layer1Market), color: MimiTheme.warnAmber)
                    funnelRow("L4 Top5 重点观察池", count: f.layer4Top5, total: 5, color: MimiTheme.stockUp)
                    funnelRow("L5 正式精选 (≥80分)", count: f.layer5Formal, total: 5, color: MimiTheme.okGreen)
                }
                .cardStyle()
            }

            if !vm.l5Traces.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("L5 ≥ 80 分逐只追溯（与 AI 选股正式精选同源）")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                    ForEach(vm.l5Traces) { tr in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("\(tr.code) \(tr.name)")
                                    .font(.caption.bold())
                                    .foregroundColor(.white)
                                Spacer()
                                Text(String(format: "L5: %.1f · %@", tr.l5Score, tr.passedFormalPick ? "已入选正式精选" : "未入选"))
                                    .font(.caption2.bold())
                                    .foregroundColor(tr.passedFormalPick ? MimiTheme.okGreen : MimiTheme.warnAmber)
                            }
                            if !tr.passedFormalPick && !tr.notFormalReason.isEmpty {
                                Text("未通过原因：\(tr.notFormalReason)")
                                    .font(.caption2)
                                    .foregroundColor(MimiTheme.textMuted)
                            }
                            if tr.isDataExpired || tr.isDataMissing {
                                Text("数据状态：\(tr.isDataExpired ? "行情过期" : "")\(tr.isDataMissing ? " 数据缺失" : "")")
                                    .font(.caption2)
                                    .foregroundColor(MimiTheme.stockUp)
                            }
                        }
                        .padding(8)
                        .background(MimiTheme.bgMain)
                        .cornerRadius(8)
                    }
                }
                .cardStyle()
            }
        }
    }

    private func metricCell(_ title: String, _ val: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundColor(MimiTheme.textMuted)
            Text(val).font(.caption.bold().monospacedDigit()).foregroundColor(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(MimiTheme.bgMain)
        .cornerRadius(8)
    }

    private func funnelRow(_ label: String, count: Int, total: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.caption).foregroundColor(.white)
                Spacer()
                Text("\(count) 只").font(.caption.bold().monospacedDigit()).foregroundColor(color)
            }
            ProgressView(value: min(1.0, Double(count) / Double(max(1, total))))
                .tint(color)
        }
    }

    private func envColor(_ label: String) -> Color {
        if label.contains("强势") { return MimiTheme.okGreen }
        if label.contains("震荡") { return MimiTheme.accentBlue }
        return MimiTheme.warnAmber
    }
}

// MARK: - 2. 六大核心策略选股视图

struct SixStrategiesV2View: View {
    @ObservedObject var vm: AppViewModel
    @State private var selectedStrategy: String = "全部"

    private var strategyTabs: [String] {
        ["全部"] + CoreStrategyKind.allCases.map { $0.rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(strategyTabs, id: \.self) { st in
                        Button {
                            selectedStrategy = st
                        } label: {
                            Text(st)
                                .font(.caption2.bold())
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(selectedStrategy == st ? MimiTheme.accentBlue : MimiTheme.bgCard)
                                .foregroundColor(selectedStrategy == st ? .white : MimiTheme.textMuted)
                                .cornerRadius(12)
                        }
                    }
                }
            }

            let matched = vm.watchlist.filter { item in
                let hits = vm.strategyHitsByCode[item.code] ?? []
                if selectedStrategy == "全部" { return !hits.isEmpty }
                return hits.contains { $0.strategyName == selectedStrategy }
            }

            if matched.isEmpty {
                emptyPlaceholder("当前筛选下暂无命中策略的标的（请先执行全市场扫描）。")
            } else {
                ForEach(matched) { item in
                    let hits = vm.strategyHitsByCode[item.code] ?? []
                    let exp = vm.experimentalScores[item.code]
                    let metric = vm.stockV2Metrics[item.code]
                    let sec = metric?.sector ?? ""
                    let pct = metric?.pctChg ?? 0.0
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(item.code) \(item.name)")
                                    .font(.subheadline.bold())
                                    .foregroundColor(.white)
                                Text(sec.isEmpty ? "行业未映射" : sec)
                                    .font(.caption2)
                                    .foregroundColor(MimiTheme.textMuted)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(String(format: "%.2f (%+.2f%%)", item.price, pct))
                                    .font(.caption.bold().monospacedDigit())
                                    .foregroundColor(MimiTheme.pnlColor(pct))
                                Text("正式 \(String(format: "%.1f", item.score))分")
                                    .font(.caption2.bold())
                                    .foregroundColor(item.score >= 80 ? MimiTheme.okGreen : MimiTheme.warnAmber)
                            }
                        }

                        ForEach(hits) { h in
                            HStack(alignment: .top, spacing: 6) {
                                Text(h.strategyName)
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(MimiTheme.accentBlue.opacity(0.2))
                                    .foregroundColor(MimiTheme.accentBlue)
                                    .cornerRadius(4)
                                Text(h.reason)
                                    .font(.caption2)
                                    .foregroundColor(.white)
                            }
                        }

                        if let exp {
                            Text(String(format: "实验评分(独立参考): %.1f分 [趋势%.0f/20 量价%.0f/20 板块%.0f/15 强度%.0f/15 资金%.0f/10 形态%.0f/10 风控%.0f/10]",
                                        exp.expScore, exp.trend20, exp.volAmt20, exp.sector15, exp.relStrength15, exp.capital10, exp.pattern10, exp.riskCtrl10))
                                .font(.caption2)
                                .foregroundColor(MimiTheme.textMuted)
                        }
                    }
                    .cardStyle()
                }
            }
        }
    }
}

// MARK: - 3. 安心买入研究视图

struct SafeBuyResearchV2View: View {
    @ObservedObject var vm: AppViewModel
    @State private var showRejected: Bool = false

    var body: some View {
        let buyable = vm.safeBuyAssessments.filter { $0.canBuy }
        let rejected = vm.safeBuyAssessments.filter { !$0.canBuy }
        let displayed = showRejected ? vm.safeBuyAssessments : buyable

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("安心买入 8 项严格检查（宁缺毋滥 · 仅代表交易条件质量，非上涨概率）")
                    .font(.caption2)
                    .foregroundColor(MimiTheme.textMuted)
                Spacer()
                if !rejected.isEmpty {
                    Button(showRejected ? "仅看通过(\(buyable.count))" : "查看未通过(\(rejected.count))") {
                        showRejected.toggle()
                    }
                    .font(.caption2.bold())
                    .foregroundColor(MimiTheme.accentBlue)
                }
            }

            if displayed.isEmpty {
                emptyPlaceholder(vm.safeBuyAssessments.isEmpty
                    ? "暂无安心买入评估结果，请先运行全市场扫描。"
                    : "今日暂无通过全部 8 项严格检查的安心买入股票（宁缺毋滥）。")
            } else {
                ForEach(displayed) { sb in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("\(sb.code) \(sb.name)")
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                            Spacer()
                            Text("\(sb.rating)级 · \(sb.buyMode)")
                                .font(.caption.bold())
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(ratingColor(sb.rating).opacity(0.2))
                                .foregroundColor(ratingColor(sb.rating))
                                .cornerRadius(6)
                        }

                        if !sb.canBuy && !sb.pauseReason.isEmpty {
                            Text("暂停买入原因：\(sb.pauseReason)")
                                .font(.caption2.bold())
                                .foregroundColor(MimiTheme.warnAmber)
                        }

                        HStack(spacing: 10) {
                            Text("买入区间 \(String(format: "%.2f~%.2f", sb.entryLow, sb.entryHigh))")
                            Text("止损 \(String(format: "%.2f", sb.stopLoss))")
                            Text("盈亏比 \(String(format: "%.1f:1", sb.rewardRisk))")
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(MimiTheme.textMuted)

                        DisclosureGroup("7项检查明细（通过 \(sb.checksPassed)/7）") {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(sb.checks) { chk in
                                    HStack(alignment: .top, spacing: 6) {
                                        Image(systemName: chk.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                            .font(.caption2)
                                            .foregroundColor(chk.ok ? MimiTheme.okGreen : MimiTheme.stockUp)
                                        Text("\(chk.title)：\(chk.detail)")
                                            .font(.caption2)
                                            .foregroundColor(.white)
                                    }
                                }
                            }
                            .padding(.top, 4)
                        }
                        .font(.caption.bold())
                        .foregroundColor(MimiTheme.accentBlue)
                    }
                    .cardStyle()
                }
            }
        }
    }

    private func ratingColor(_ r: String) -> Color {
        switch r {
        case "S": return MimiTheme.okGreen
        case "A": return MimiTheme.accentBlue
        case "B": return MimiTheme.warnAmber
        default: return MimiTheme.stockUp
        }
    }
}

// MARK: - 4. 潜力股观察池视图

struct PotentialPoolV2View: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("重点发现启动前期与初期股票。提示：潜力观察不等于买入信号。")
                .font(.caption2)
                .foregroundColor(MimiTheme.warnAmber)

            if vm.potentialPool.isEmpty {
                emptyPlaceholder("暂无符合启动前/初期特征的潜力观察股。")
            } else {
                ForEach(vm.potentialPool) { p in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("\(p.code) \(p.name)")
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                            Text(p.stage.rawValue)
                                .font(.caption2.bold())
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(MimiTheme.accentBlue.opacity(0.2))
                                .foregroundColor(MimiTheme.accentBlue)
                                .cornerRadius(4)
                            Spacer()
                            Text(String(format: "%.2f (%+.2f%%)", p.price, p.pctChg))
                                .font(.caption.bold().monospacedDigit())
                                .foregroundColor(MimiTheme.pnlColor(p.pctChg))
                        }
                        Text("当前形态：\(p.pattern)")
                            .font(.caption2).foregroundColor(MimiTheme.accentBlue)
                        Text("观察区间：\(p.watchZone) · 触发条件：\(p.potentialTrigger)")
                            .font(.caption2).foregroundColor(.white)
                        Text("失效条件：\(p.invalidCondition)")
                            .font(.caption2).foregroundColor(MimiTheme.warnAmber)
                        Text("风险因素：\(p.riskFactors)")
                            .font(.caption2).foregroundColor(MimiTheme.textMuted)
                    }
                    .cardStyle()
                }
            }
        }
    }
}

// MARK: - 5. 三大模型联合投研 & 28项报告详情

struct JointResearchListV2View: View {
    @ObservedObject var vm: AppViewModel
    @State private var selectedReport: JointResearchReport? = nil
    @State private var stockQuery: String = ""
    @State private var selectedCode: String = ""
    @State private var selectedName: String = ""
    @State private var selectedTopic: String = "全面联合投研"
    @State private var selectedModels: Set<AIModelKind> = [.deepseek]
    @State private var statusMsg: String = ""

    private let topics = ["全面联合投研", "基本面与行业分析", "技术面与短线买点", "公告与反方风险审查", "1～5日情景推演"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let pm = vm.providerMetricsSummary {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("三大模型当日费用与缓存")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                        Spacer()
                        Text(pm.budgetExceeded ? "已达预算上限" : "预算正常")
                            .font(.caption2.bold())
                            .foregroundColor(pm.budgetExceeded ? MimiTheme.stockUp : MimiTheme.okGreen)
                    }
                    Text(String(format: "调用 %d 次 · 失败 %d · 缓存命中 %.1f%% · Token %d · 费用 $%.4f / $%.2f",
                                pm.totalCalls, pm.totalFailures, pm.cacheHitRatePct, pm.totalTokens, pm.totalCostUSD, pm.dailyBudgetUSD))
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(MimiTheme.textMuted)
                }
                .cardStyle()
            }

            // 手动选择股票 + 研究项目 + 可用大模型
            VStack(alignment: .leading, spacing: 10) {
                Text("手动联合投研（已取消自动选股，用户手动选择后才调用API）")
                    .font(.subheadline.bold())
                    .foregroundColor(.white)

                HStack(spacing: 8) {
                    TextField("输入股票代码或名称搜索", text: $stockQuery)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    if !selectedCode.isEmpty {
                        Text("已选：\(selectedCode) \(selectedName)")
                            .font(.caption2.bold())
                            .foregroundColor(MimiTheme.okGreen)
                    }
                }

                // 候选快捷选择（来自统一候选池 / 匹配结果）
                let matches = vm.unifiedEntities.filter {
                    stockQuery.trimmingCharacters(in: .whitespaces).isEmpty
                        ? true
                        : ($0.code.contains(stockQuery) || $0.name.localizedCaseInsensitiveContains(stockQuery))
                }.prefix(8)
                if !matches.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(matches)) { ent in
                                Button {
                                    selectedCode = ent.code
                                    selectedName = ent.name
                                } label: {
                                    Text("\(ent.code) \(ent.name)")
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 8).padding(.vertical, 5)
                                        .background(selectedCode == ent.code ? MimiTheme.accentBlue : MimiTheme.bgMain)
                                        .foregroundColor(.white)
                                        .cornerRadius(6)
                                }
                            }
                        }
                    }
                }

                // 研究项目
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(topics, id: \.self) { t in
                            Button {
                                selectedTopic = t
                            } label: {
                                Text(t)
                                    .font(.caption2)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(selectedTopic == t ? MimiTheme.accentBlue.opacity(0.25) : MimiTheme.bgMain)
                                    .foregroundColor(selectedTopic == t ? MimiTheme.accentBlue : MimiTheme.textMuted)
                                    .cornerRadius(6)
                            }
                        }
                    }
                }

                // 模型多选（支持单模型 / 双模型 / 三模型；不可用模型禁用并提示）
                let availList = vm.availableAIModels()
                VStack(alignment: .leading, spacing: 6) {
                    Text("选择大模型（单模型标注单模型研究，多模型执行交叉审查与反方质疑）：")
                        .font(.caption2)
                        .foregroundColor(MimiTheme.textMuted)
                    HStack(spacing: 8) {
                        ForEach(availList, id: \.kind) { item in
                            let isOn = selectedModels.contains(item.kind) && item.available
                            Button {
                                guard item.available else { return }
                                if selectedModels.contains(item.kind) {
                                    selectedModels.remove(item.kind)
                                } else {
                                    selectedModels.insert(item.kind)
                                }
                            } label: {
                                VStack(spacing: 2) {
                                    Text(item.kind.displayName)
                                        .font(.caption2.bold())
                                    Text(item.available ? item.reason : "不可用")
                                        .font(.system(size: 9))
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(item.available ? (isOn ? MimiTheme.accentBlue : MimiTheme.bgMain) : MimiTheme.bgMain.opacity(0.4))
                                .foregroundColor(item.available ? .white : MimiTheme.textMuted)
                                .cornerRadius(8)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(isOn ? MimiTheme.accentBlue : MimiTheme.border, lineWidth: 1))
                            }
                            .disabled(!item.available)
                        }
                    }
                }

                Button {
                    let targetCode = !selectedCode.isEmpty ? selectedCode : stockQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !targetCode.isEmpty else {
                        statusMsg = "请先输入或选择股票"
                        return
                    }
                    let chosen = Array(selectedModels).filter { k in availList.first(where: { $0.kind == k })?.available == true }
                    guard !chosen.isEmpty else {
                        statusMsg = "请至少选择 1 个可用大模型"
                        return
                    }
                    statusMsg = "正在启动 \(chosen.map { $0.displayName }.joined(separator: "+")) 研究..."
                    Task {
                        let rep = await vm.runManualJointResearch(
                            code: targetCode,
                            name: selectedName.isEmpty ? targetCode : selectedName,
                            topic: selectedTopic,
                            selectedModels: chosen,
                            forceRefresh: true
                        )
                        statusMsg = rep == nil ? "研究失败，请检查模型配置" : "研究完成：\(rep!.researchMode)"
                    }
                } label: {
                    HStack {
                        if vm.isRunningJointResearch {
                            ProgressView().scaleEffect(0.8)
                        }
                        Text(vm.isRunningJointResearch ? "正在联合投研..." : "开始研究")
                            .font(.caption.bold())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(MimiTheme.accentBlue)
                    .foregroundColor(.white)
                    .cornerRadius(8)
                }
                .disabled(vm.isRunningJointResearch)

                if !statusMsg.isEmpty {
                    Text(statusMsg)
                        .font(.caption2)
                        .foregroundColor(MimiTheme.accentBlue)
                }
            }
            .cardStyle()

            let reports = Array(vm.jointReports.values).sorted { $0.code < $1.code }
            if reports.isEmpty {
                emptyPlaceholder("暂无手动联合投研报告。请在上方选择股票、研究项目与可用模型后点击「开始研究」。")
            } else {
                ForEach(reports) { rep in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("\(rep.code) \(rep.name)")
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                            Spacer()
                            Text(rep.researchMode)
                                .font(.caption2.bold())
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(MimiTheme.accentBlue.opacity(0.2))
                                .foregroundColor(MimiTheme.accentBlue)
                                .cornerRadius(4)
                        }
                        Text("量化结论：\(rep.quantJudgment)")
                            .font(.caption2).foregroundColor(MimiTheme.textMuted)
                        Text("最终AI裁决：\(rep.finalVerdict)")
                            .font(.caption.bold())
                            .foregroundColor(rep.item17WorthBuyingNow ? MimiTheme.okGreen : MimiTheme.warnAmber)
                        HStack {
                            Text("买点 \(rep.item18EntryZone) · 止损 \(String(format: "%.2f", rep.item20StopLoss)) · 盈亏比 \(String(format: "%.1f:1", rep.item23RewardRisk))")
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.white)
                            Spacer()
                            Button("28项详情") {
                                selectedReport = rep
                            }
                            .font(.caption2.bold())
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(MimiTheme.accentBlue)
                            .foregroundColor(.white)
                            .cornerRadius(6)
                        }
                    }
                    .cardStyle()
                }
            }
        }
        .sheet(item: $selectedReport) { rep in
            JointResearchDetailSheet(report: rep)
        }
    }
}

struct JointResearchDetailSheet: View {
    let report: JointResearchReport
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(report.code) \(report.name) · 28项标准投研报告")
                            .font(.headline).foregroundColor(.white)
                        Text("模式：\(report.researchMode) · 来源：\(report.dataSource) (\(report.dataTimestamp))")
                            .font(.caption2).foregroundColor(MimiTheme.textMuted)
                        Text("量化结论：\(report.quantJudgment)")
                            .font(.caption2).foregroundColor(MimiTheme.accentBlue)
                        Text("最终裁决：\(report.finalVerdict)")
                            .font(.caption.bold())
                            .foregroundColor(report.item17WorthBuyingNow ? MimiTheme.okGreen : MimiTheme.warnAmber)
                    }
                    .cardStyle()

                    if let status = report.strictConclusionStatus {
                        Text("交易状态结论：\(status)")
                            .font(.caption.bold())
                            .foregroundColor(status == "可以考虑买入" ? MimiTheme.okGreen : MimiTheme.warnAmber)
                            .cardStyle()
                    }

                    if let evidences = report.itemEvidences, !evidences.isEmpty {
                        DisclosureGroup("28项投研指标逐项证据与来源（点击展开）", isExpanded: .constant(true)) {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(evidences) { ev in
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack {
                                            Text(ev.title)
                                                .font(.caption2.bold())
                                                .foregroundColor(.white)
                                            Spacer()
                                            Text(ev.infoType.rawValue)
                                                .font(.system(size: 9, weight: .bold))
                                                .padding(.horizontal, 6).padding(.vertical, 2)
                                                .background(infoTypeColor(ev.infoType).opacity(0.2))
                                                .foregroundColor(infoTypeColor(ev.infoType))
                                                .cornerRadius(4)
                                        }
                                        Text(ev.value)
                                            .font(.caption2)
                                            .foregroundColor(ev.infoType == .unavailable ? MimiTheme.warnAmber : .white)
                                        Text("来源：\(ev.dataSource) · 时间：\(ev.dataTime) · 依据：\(ev.basis) · 可信度：\(ev.confidence)")
                                            .font(.system(size: 9))
                                            .foregroundColor(MimiTheme.textMuted)
                                        if let ur = ev.unknownReason, !ur.isEmpty {
                                            Text("原因说明：\(ur)")
                                                .font(.system(size: 9, weight: .semibold))
                                                .foregroundColor(MimiTheme.warnAmber)
                                        }
                                    }
                                    .padding(8)
                                    .background(MimiTheme.bgMain)
                                    .cornerRadius(8)
                                }
                            }
                            .padding(.top, 6)
                        }
                        .cardStyle()
                    }

                    DisclosureGroup("一、事实数据（基本面/市场/量价/公告）", isExpanded: .constant(false)) {
                        VStack(alignment: .leading, spacing: 6) {
                            row("1. 公司基本情况", report.item1CompanyBasics)
                            row("2. 行业情况", report.item2Industry)
                            row("3. 大盘环境", report.item3MarketEnv)
                            row("4. 板块情况", report.item4Sector)
                            row("5. 个股趋势", report.item5Trend)
                            row("6. 均线结构", report.item6MaStructure)
                            row("7. 成交量与成交额", report.item7VolumeAmount)
                            row("8. 换手率与量比", report.item8TurnoverVolRatio)
                            row("9. 相对强度", report.item9RelativeStrength)
                            row("10. 可靠资金数据", report.item10FundFlow)
                            row("11. 近期公告", report.item11Announcements)
                            row("12. 财务风险", report.item12FinancialRisk)
                        }
                        .padding(.top, 6)
                    }
                    .cardStyle()

                    DisclosureGroup("二、模型独立判断与反方交叉审查", isExpanded: .constant(true)) {
                        VStack(alignment: .leading, spacing: 6) {
                            row("13. 短线上涨逻辑", report.item13BullLogic.joined(separator: "；"))
                            row("14. 看空逻辑", report.item14BearLogic.joined(separator: "；"))
                            row("15. 潜在催化剂", report.item15Catalysts)
                            row("16. 主要风险", report.item16MainRisks.joined(separator: "；"))
                            if !report.independentJudgments.isEmpty {
                                ForEach(Array(report.independentJudgments.keys.sorted()), id: \.self) { k in
                                    row("模型独立判断(\(k))", String((report.independentJudgments[k] ?? "").prefix(240)))
                                }
                            }
                            if !report.crossReviewSummary.isEmpty {
                                ForEach(Array(report.crossReviewSummary.keys.sorted()), id: \.self) { k in
                                    row("反方交叉审查(\(k))", String((report.crossReviewSummary[k] ?? "").prefix(240)))
                                }
                            }
                        }
                        .padding(.top, 6)
                    }
                    .cardStyle()

                    DisclosureGroup("三、交易计划与跟踪裁决（预测与执行）", isExpanded: .constant(true)) {
                        VStack(alignment: .leading, spacing: 6) {
                            row("17. 是否值得考虑买入", report.item17WorthBuyingNow ? "是（满足条件）" : "否 / 暂缓")
                            row("18. 最佳买入区间", report.item18EntryZone)
                            row("19. 买入触发条件", report.item19BuyTrigger)
                            row("20. 止损价格", String(format: "%.2f", report.item20StopLoss))
                            row("21. 第一目标价", String(format: "%.2f", report.item21TakeProfit1))
                            row("22. 第二目标价", String(format: "%.2f", report.item22TakeProfit2))
                            row("23. 盈亏比", String(format: "%.1f:1", report.item23RewardRisk))
                            row("24. 建议仓位", "\(report.item24SuggestedQty) 股")
                            row("25. 失效条件", report.item25InvalidCondition)
                            row("26. 下一交易日观察重点", report.item26NextDayFocus)
                            row("27. 1/3/5日跟踪计划", report.item27TrackingPlan)
                            row("28. 最终AI裁决", report.item28FinalVerdict)
                        }
                        .padding(.top, 6)
                    }
                    .cardStyle()
                }
                .padding()
            }
            .background(MimiTheme.bgMain)
            .navigationTitle("研究报告详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func infoTypeColor(_ t: ReportInfoType) -> Color {
        switch t {
        case .objectiveData: return MimiTheme.okGreen
        case .quantCalc: return MimiTheme.accentBlue
        case .aiJudgment: return Color.purple
        case .unavailable: return MimiTheme.warnAmber
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k).font(.caption2.bold()).foregroundColor(MimiTheme.accentBlue)
            Text(v).font(.caption2).foregroundColor(.white)
        }
    }
}

// MARK: - 6. 六大策略历史表现视图

struct StrategyPerformanceV2View: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if vm.strategyPerfStats.isEmpty {
                emptyPlaceholder("暂无策略历史信号记录，运行全市场扫描后将自动累计统计。")
            } else {
                ForEach(vm.strategyPerfStats) { st in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(st.strategy)
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                            Spacer()
                            Text("信号 \(st.totalSignals) · 已结算 \(st.settled)")
                                .font(.caption2)
                                .foregroundColor(MimiTheme.textMuted)
                        }
                        HStack(spacing: 12) {
                            Text(String(format: "1日 %+.2f%%", st.avgRet1d))
                            Text(String(format: "3日 %+.2f%%", st.avgRet3d))
                            Text(String(format: "5日 %+.2f%%", st.avgRet5d))
                            Text(String(format: "胜率 %.1f%%", st.winRatePct))
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.white)
                        HStack(spacing: 12) {
                            Text(String(format: "MFE %+.2f%%", st.avgMFE))
                            Text(String(format: "MAE %+.2f%%", st.avgMAE))
                            Text(String(format: "期望 %+.2f%%", st.expectancyPct))
                            Text(String(format: "最大回撤 %.2f%%", st.maxDrawdownPct))
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(MimiTheme.textMuted)
                    }
                    .cardStyle()
                }
            }
        }
    }
}

private func emptyPlaceholder(_ msg: String) -> some View {
    Text(msg)
        .font(.caption)
        .foregroundColor(MimiTheme.textMuted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
}
