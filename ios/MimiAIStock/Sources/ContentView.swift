import SwiftUI

enum MimiTheme {
    private static func adaptive(dark: UIColor, light: UIColor) -> Color {
        Color(UIColor { tc in tc.userInterfaceStyle == .dark ? dark : light })
    }

    static let bgMain = adaptive(
        dark: UIColor(red: 11/255, green: 15/255, blue: 25/255, alpha: 1),
        light: UIColor(red: 244/255, green: 246/255, blue: 250/255, alpha: 1)
    )
    static let bgCard = adaptive(
        dark: UIColor(red: 17/255, green: 24/255, blue: 39/255, alpha: 1),
        light: UIColor.white
    )
    static let bgElevated = adaptive(
        dark: UIColor(red: 22/255, green: 31/255, blue: 48/255, alpha: 1),
        light: UIColor(red: 238/255, green: 242/255, blue: 247/255, alpha: 1)
    )
    static let border = adaptive(
        dark: UIColor(red: 30/255, green: 41/255, blue: 59/255, alpha: 1),
        light: UIColor(red: 226/255, green: 232/255, blue: 240/255, alpha: 1)
    )
    static let navyPrimary = Color(red: 30/255, green: 58/255, blue: 138/255)   // 藏蓝主色 #1e3a8a
    static let accentBlue = adaptive(
        dark: UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 1),
        light: UIColor(red: 29/255, green: 78/255, blue: 216/255, alpha: 1)
    )
    // A 股标准颜色：红涨绿跌
    static let stockUp = Color(red: 239/255, green: 68/255, blue: 68/255)       // #ef4444 (上涨红)
    static let stockDown = Color(red: 34/255, green: 197/255, blue: 94/255)     // #22c55e (下跌绿)
    static let okGreen = Color(red: 34/255, green: 197/255, blue: 94/255)       // #22c55e (系统正常)
    static let warnAmber = Color(red: 245/255, green: 158/255, blue: 11/255)    // #f59e0b
    static let textPrimary = adaptive(
        dark: UIColor.white,
        light: UIColor(red: 15/255, green: 23/255, blue: 42/255, alpha: 1)
    )
    static let textMuted = adaptive(
        dark: UIColor(red: 148/255, green: 163/255, blue: 184/255, alpha: 1),
        light: UIColor(red: 100/255, green: 116/255, blue: 139/255, alpha: 1)
    )

    static func pnlColor(_ value: Double) -> Color {
        if value > 0 { return stockUp }
        if value < 0 { return stockDown }
        return textMuted
    }
}

enum MimiRootTab: Int, CaseIterable, Identifiable {
    case home = 0
    case watchlist = 1
    case screener = 2
    case singleStock = 3
    case holdings = 4
    case mine = 5

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .home: return "首页"
        case .watchlist: return "自选股"
        case .screener: return "智能选股"
        case .singleStock: return "个股研究"
        case .holdings: return "我的持仓"
        case .mine: return "我的"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .watchlist: return "star.fill"
        case .screener: return "sparkles"
        case .singleStock: return "magnifyingglass.circle.fill"
        case .holdings: return "briefcase.fill"
        case .mine: return "person.crop.circle"
        }
    }
}

struct ContentView: View {
    @ObservedObject var vm: AppViewModel
    @StateObject private var stage0Store = Stage0SQLiteStore()
    @State private var selectedTab: Int = 0
    @AppStorage("app_appearance_mode") private var appearanceMode: String = "system"

    private var preferredScheme: ColorScheme? {
        switch appearanceMode {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }

    init(vm: AppViewModel) {
        self.vm = vm
    }

    var body: some View {
        ZStack {
            if let auto = vm.automation {
                HomeView(vm: vm, auto: auto, selectedTab: $selectedTab)
                    .opacity(selectedTab == MimiRootTab.home.rawValue ? 1 : 0)
                    .allowsHitTesting(selectedTab == MimiRootTab.home.rawValue)
            }

            NavigationStack {
                WatchlistCenterView(vm: vm)
            }
            .opacity(selectedTab == MimiRootTab.watchlist.rawValue ? 1 : 0)
            .allowsHitTesting(selectedTab == MimiRootTab.watchlist.rawValue)

            StockScreenerView(vm: vm)
                .opacity(selectedTab == MimiRootTab.screener.rawValue ? 1 : 0)
                .allowsHitTesting(selectedTab == MimiRootTab.screener.rawValue)

            NavigationStack {
                SingleStockAnalysisView(vm: vm)
            }
            .opacity(selectedTab == MimiRootTab.singleStock.rawValue ? 1 : 0)
            .allowsHitTesting(selectedTab == MimiRootTab.singleStock.rawValue)

            MyHoldingsView(vm: vm)
                .opacity(selectedTab == MimiRootTab.holdings.rawValue ? 1 : 0)
                .allowsHitTesting(selectedTab == MimiRootTab.holdings.rawValue)

            MineView(vm: vm, stage0Store: stage0Store)
                .opacity(selectedTab == MimiRootTab.mine.rawValue ? 1 : 0)
                .allowsHitTesting(selectedTab == MimiRootTab.mine.rawValue)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            MimiSixTabBar(selectedTab: $selectedTab)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .tint(MimiTheme.accentBlue)
        .preferredColorScheme(preferredScheme)
    }
}

private struct MimiSixTabBar: View {
    @Binding var selectedTab: Int

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(MimiTheme.border)
                .frame(height: 0.75)
            HStack(spacing: 0) {
                ForEach(MimiRootTab.allCases) { tab in
                    let isSelected = selectedTab == tab.rawValue
                    Button {
                        selectedTab = tab.rawValue
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 16, weight: isSelected ? .semibold : .regular))
                            Text(tab.title)
                                .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                        .padding(.bottom, 6)
                        .foregroundColor(isSelected ? MimiTheme.accentBlue : MimiTheme.textMuted)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab.title)
                }
            }
            .background(MimiTheme.bgCard.ignoresSafeArea(edges: .bottom))
        }
    }
}

private struct HomeView: View {
    @ObservedObject var vm: AppViewModel
    @ObservedObject var auto: MarketAutomationService
    @Binding var selectedTab: Int

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // 1. 顶部行情与刷新状态条
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("咪咪 AI 选股")
                                .font(.title3.bold())
                                .foregroundColor(MimiTheme.textPrimary)
                            Text("更新：\(auto.lastUpdatedAt) · \(auto.marketStatusLabel)")
                                .font(.caption)
                                .foregroundColor(auto.isOffline ? MimiTheme.warnAmber : MimiTheme.textMuted)
                        }
                        Spacer()
                        Button {
                            Task { await vm.manualRefreshMarket() }
                        } label: {
                            if auto.isRefreshing {
                                ProgressView().scaleEffect(0.85)
                            } else {
                                Label("刷新", systemImage: "arrow.clockwise")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(MimiTheme.accentBlue)
                                    .foregroundColor(.white)
                                    .cornerRadius(8)
                            }
                        }
                        .disabled(auto.isRefreshing)
                    }
                    .padding(.horizontal, 2)

                    // 2. 市场环境与风险等级卡片
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("市场环境")
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                            Spacer()
                            if let reg = vm.lastRegime {
                                Text("\(reg.advice) · 风险\(reg.riskLevel)")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background((reg.allowTrade ? MimiTheme.okGreen : MimiTheme.warnAmber).opacity(0.18))
                                    .foregroundColor(reg.allowTrade ? MimiTheme.okGreen : MimiTheme.warnAmber)
                                    .cornerRadius(6)
                            } else {
                                Text(auto.phaseNote)
                                    .font(.caption)
                                    .foregroundColor(MimiTheme.accentBlue)
                            }
                        }

                        if !auto.indices.isEmpty {
                            HStack(spacing: 8) {
                                ForEach(auto.indices.prefix(3)) { idx in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(idx.name)
                                            .font(.caption2)
                                            .foregroundColor(MimiTheme.textMuted)
                                            .lineLimit(1)
                                        Text(String(format: "%.2f", idx.price))
                                            .font(.caption.bold().monospacedDigit())
                                            .foregroundColor(MimiTheme.pnlColor(idx.pctChg))
                                        Text(String(format: "%+.2f%%", idx.pctChg))
                                            .font(.caption2.bold().monospacedDigit())
                                            .foregroundColor(MimiTheme.pnlColor(idx.pctChg))
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(8)
                                    .background(MimiTheme.bgMain)
                                    .cornerRadius(8)
                                }
                            }
                        }

                        if let reg = vm.lastRegime {
                            Text(reg.reason)
                                .font(.caption)
                                .foregroundColor(MimiTheme.textMuted)
                                .lineLimit(2)
                        }

                        if let env = vm.marketEnvReport {
                            Divider().background(MimiTheme.border)
                            HStack {
                                Text("环境风险：\(env.riskTier.rawValue)（\(Int(env.environmentScore))分）")
                                    .font(.caption.bold())
                                    .foregroundColor(env.riskTier == .low ? MimiTheme.okGreen : (env.riskTier == .medium ? MimiTheme.warnAmber : MimiTheme.stockUp))
                                Spacer()
                            }
                            Text(env.sentimentStatus)
                                .font(.caption2).foregroundColor(MimiTheme.textMuted)
                            if let adv = env.dynamicRiskAdvices.first {
                                Text(adv).font(.caption2).foregroundColor(.white)
                            }
                        }

                        if let sd = vm.sentimentDetail {
                            Divider().background(MimiTheme.border)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("市场情绪：\(sd.phase.rawValue)")
                                        .font(.caption.bold())
                                        .foregroundColor(MimiTheme.accentBlue)
                                    Spacer()
                                    Text("来源：\(sd.meta.source) · \(sd.meta.statTime)")
                                        .font(.system(size: 10))
                                        .foregroundColor(MimiTheme.textMuted)
                                }
                                Text("涨 \(sd.upCount.map { "\($0)" } ?? "缺失") / 跌 \(sd.downCount.map { "\($0)" } ?? "缺失") / 平 \(sd.flatCount.map { "\($0)" } ?? "缺失") · 涨停 \(sd.limitUpCount.map { "\($0)" } ?? "缺失") / 跌停 \(sd.limitDownCount.map { "\($0)" } ?? "缺失")")
                                    .font(.caption2.monospacedDigit()).foregroundColor(.white)
                                Text("赚钱效应 \(sd.profitEffectPct.map { String(format: "%.1f%%", $0) } ?? "缺失") · 亏钱效应 \(sd.lossEffectPct.map { String(format: "%.1f%%", $0) } ?? "缺失") · 成交额 \(sd.totalTurnoverYi.map { String(format: "%.0f亿", $0) } ?? "缺失")(\(sd.turnoverChangePct.map { String(format: "%+.1f%%", $0) } ?? "无前值"))")
                                    .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
                                Text("连板 \(sd.consecutiveBoardCount.map { "\($0)" } ?? "未接入") · 最高连板 \(sd.maxConsecutiveHeight.map { "\($0)" } ?? "未接入") · 炸板 \(sd.brokenBoardCount.map { "\($0)" } ?? "未接入")(\(sd.brokenBoardRatePct.map { String(format: "%.1f%%", $0) } ?? "未接入"))")
                                    .font(.caption2).foregroundColor(sd.boardFeedMeta.isValid ? .white : MimiTheme.warnAmber)
                                if !sd.hotSectors.isEmpty || !sd.recedingSectors.isEmpty {
                                    Text("热点：\(sd.hotSectors.joined(separator: "、")) · 退潮：\(sd.recedingSectors.isEmpty ? "无" : sd.recedingSectors.joined(separator: "、"))")
                                        .font(.caption2).foregroundColor(MimiTheme.textMuted)
                                }
                            }
                        }

                        if !vm.industryHeat.isEmpty || !vm.conceptHeat.isEmpty {
                            Divider().background(MimiTheme.border)
                            HStack {
                                Text("行业TOP3：\(vm.industryHeat.prefix(3).map { String(format: "%@(%+.1f%%)", $0.name, $0.pctChg) }.joined(separator: " "))")
                                    .font(.caption2).foregroundColor(MimiTheme.okGreen)
                            }
                            if !vm.conceptHeat.isEmpty {
                                Text("概念TOP3：\(vm.conceptHeat.prefix(3).map { String(format: "%@(%+.1f%%)", $0.name, $0.pctChg) }.joined(separator: " "))")
                                    .font(.caption2).foregroundColor(MimiTheme.accentBlue)
                            }
                        }

                        HStack(spacing: 8) {
                            Button("盘中雷达扫描") {
                                Task { await vm.runIntradayRadarScan() }
                            }
                            .font(.caption2.bold())
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(MimiTheme.border).foregroundColor(.white).cornerRadius(6)

                            Button("收盘后全流程") {
                                Task { await vm.runPostCloseButlerWorkflow() }
                            }
                            .font(.caption2.bold())
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(6)
                        }
                        if !vm.postCloseStatusText.isEmpty {
                            Text(vm.postCloseStatusText)
                                .font(.caption2).foregroundColor(MimiTheme.accentBlue)
                        }
                    }
                    .cardStyle()

                    if !vm.butlerRiskAlerts.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("智能管家风控提醒（\(vm.butlerRiskAlerts.count)）")
                                .font(.subheadline.bold()).foregroundColor(MimiTheme.warnAmber)
                            ForEach(vm.butlerRiskAlerts.prefix(3)) { al in
                                Text("• [\(al.severity)] \(al.title)：\(al.detail)")
                                    .font(.caption2).foregroundColor(.white)
                            }
                        }
                        .cardStyle()
                    }

                    // 2.5 V2 全市场六策略 + 安心买入 + 联合投研总览
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("全市场智能投研 2.0")
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                            Spacer()
                            NavigationLink {
                                QuantV2HubView(vm: vm)
                            } label: {
                                Text("进入投研中心 >")
                                    .font(.caption2.bold())
                                    .foregroundColor(MimiTheme.accentBlue)
                            }
                        }
                        if let env2 = vm.marketEnvV2 {
                            Text("市场状态：\(env2.regimeLabel)（\(String(format: "%.0f", env2.envScore))分） · \(env2.sentimentNote)")
                                .font(.caption2)
                                .foregroundColor(env2.allowEmptyPosition ? MimiTheme.warnAmber : MimiTheme.okGreen)
                        }
                        if let cov = vm.coverageReport {
                            Text("全市场 \(cov.totalMarketCount) 只 · 成功 \(cov.scannedSuccessCount) · 候选 \(cov.finalCandidateCount) · 安心买(S/A) \(vm.safeBuyAssessments.filter { $0.canBuy }.count) 只 · 潜力观察 \(vm.potentialPool.count) 只")
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(MimiTheme.textMuted)
                        } else {
                            Text("尚未执行全市场扫描；支持六大策略、五层漏斗、安心买入与三大模型联合投研")
                                .font(.caption2)
                                .foregroundColor(MimiTheme.textMuted)
                        }
                        HStack(spacing: 8) {
                            NavigationLink {
                                QuantV2HubView(vm: vm, initialTab: .sixStrategies)
                            } label: {
                                Text("六策略")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(MimiTheme.bgMain).foregroundColor(.white).cornerRadius(6)
                            }
                            NavigationLink {
                                QuantV2HubView(vm: vm, initialTab: .safeBuy)
                            } label: {
                                Text("安心买入")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(MimiTheme.bgMain).foregroundColor(MimiTheme.okGreen).cornerRadius(6)
                            }
                            NavigationLink {
                                QuantV2HubView(vm: vm, initialTab: .potentialPool)
                            } label: {
                                Text("潜力观察")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(MimiTheme.bgMain).foregroundColor(MimiTheme.warnAmber).cornerRadius(6)
                            }
                            NavigationLink {
                                QuantV2HubView(vm: vm, initialTab: .jointResearch)
                            } label: {
                                Text("联合投研(\(vm.jointReports.count))")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(MimiTheme.bgMain).foregroundColor(MimiTheme.accentBlue).cornerRadius(6)
                            }
                        }
                    }
                    .cardStyle()

                    // 3. 今日正式精选卡片（点击进入 智能选股）
                    Button {
                        selectedTab = 2
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("今日正式精选（≥80分）")
                                    .font(.subheadline.bold())
                                    .foregroundColor(.white)
                                Spacer()
                                Text("\(vm.formalPicks.count) 只")
                                    .font(.headline.bold().monospacedDigit())
                                    .foregroundColor(vm.formalPicks.isEmpty ? MimiTheme.warnAmber : MimiTheme.stockUp)
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundColor(MimiTheme.textMuted)
                            }

                            if vm.formalPicks.isEmpty {
                                Text(vm.watchlist.isEmpty ? "点击前往「AI选股」执行全市场扫描" : "今日未达 80 分门槛，建议空仓观察")
                                    .font(.caption)
                                    .foregroundColor(MimiTheme.textMuted)
                            } else {
                                ForEach(vm.formalPicks.prefix(3)) { item in
                                    HStack {
                                        Text("\(item.code) \(item.name)")
                                            .font(.caption.bold())
                                            .foregroundColor(.white)
                                        Spacer()
                                        Text(String(format: "%.2f元 · %.1f分", item.price, item.score))
                                            .font(.caption.monospacedDigit())
                                            .foregroundColor(MimiTheme.accentBlue)
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                        }
                        .cardStyle()
                    }
                    .buttonStyle(.plain)

                    // 4. 模拟与实盘账户资产及今日盈亏卡片（点击进入模拟交易）
                    NavigationLink {
                        PaperTradingView(vm: vm)
                    } label: {
                        HStack(spacing: 12) {
                            let pDash = vm.paperLedgerOutcome?.dashboard
                            VStack(alignment: .leading, spacing: 4) {
                                Text("模拟账户资产")
                                    .font(.caption)
                                    .foregroundColor(MimiTheme.textMuted)
                                Text(String(format: "¥%.2f", pDash?.totalAssets ?? 10000.0))
                                    .font(.title3.bold().monospacedDigit())
                                    .foregroundColor(MimiTheme.textPrimary)
                            }
                            Spacer()
                            VStack(alignment: .center, spacing: 4) {
                                Text("模拟今日盈亏")
                                    .font(.caption)
                                    .foregroundColor(MimiTheme.textMuted)
                                let tp = pDash?.todayPnl ?? 0.0
                                let valid = pDash?.todayPnlDetail?.isDataValid ?? true
                                Text(valid ? String(format: "%+.2f", tp) : "数据不足")
                                    .font(.subheadline.bold().monospacedDigit())
                                    .foregroundColor(valid ? MimiTheme.pnlColor(tp) : MimiTheme.warnAmber)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Text("累计收益率")
                                    .font(.caption)
                                    .foregroundColor(MimiTheme.textMuted)
                                let ret = pDash?.totalReturnPct ?? 0.0
                                Text(String(format: "%+.2f%%", ret))
                                    .font(.title3.bold().monospacedDigit())
                                    .foregroundColor(MimiTheme.pnlColor(ret))
                            }
                        }
                        .cardStyle()
                    }
                    .buttonStyle(.plain)

                    // 5. DeepSeek AI 与复盘/提醒状态卡片
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("DeepSeek AI 状态")
                                    .font(.subheadline.bold())
                                    .foregroundColor(.white)
                                Text(vm.deepSeekConfigured ? "已连接（\(vm.deepSeekConfig.model)）" : "未配置 Key · 仅本地量化运行")
                                    .font(.caption)
                                    .foregroundColor(vm.deepSeekConfigured ? MimiTheme.okGreen : MimiTheme.warnAmber)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 3) {
                                Text("今日 \(vm.deepSeekUsage.calls)/\(vm.deepSeekConfig.dailyCallLimit) 次")
                                    .font(.caption.bold().monospacedDigit())
                                    .foregroundColor(.white)
                                Text(String(format: "估算 ¥%.3f", vm.deepSeekUsage.estimatedCostRMB))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundColor(MimiTheme.textMuted)
                            }
                        }
                        Divider().background(MimiTheme.border)
                        HStack {
                            Text("今日复盘：\(vm.hasTodayReview ? "已生成" : "待收盘生成")")
                                .font(.caption)
                                .foregroundColor(vm.hasTodayReview ? MimiTheme.okGreen : MimiTheme.textMuted)
                            Spacer()
                            Text("价格提醒：\(vm.alertRules.count) 条监控 · 已触发 \(vm.alertHistory.count) 次")
                                .font(.caption)
                                .foregroundColor(MimiTheme.accentBlue)
                        }
                    }
                    .cardStyle()
                }
                .padding(16)
            }
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationBarHidden(true)
        }
    }
}

struct InfoRow: View {
    let label: String
    let value: String
    var valueColor: Color = .white

    var body: some View {
        HStack {
            Text(label)
                .foregroundColor(MimiTheme.textMuted)
            Spacer()
            Text(value)
                .foregroundColor(valueColor)
                .multilineTextAlignment(.trailing)
        }
        .font(.footnote)
    }
}

extension View {
    func cardStyle() -> some View {
        self
            .padding(14)
            .background(MimiTheme.bgCard)
            .cornerRadius(14)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(MimiTheme.border, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.06), radius: 6, x: 0, y: 2)
    }
}
