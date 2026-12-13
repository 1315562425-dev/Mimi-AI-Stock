import SwiftUI

enum MimiTheme {
    static let bgMain = Color(red: 13/255, green: 17/255, blue: 23/255)       // #0d1117
    static let bgCard = Color(red: 22/255, green: 27/255, blue: 34/255)       // #161b22
    static let border = Color(red: 48/255, green: 54/255, blue: 61/255)       // #30363d
    static let accentBlue = Color(red: 88/255, green: 166/255, blue: 255/255) // #58a6ff
    // A 股标准颜色：红涨绿跌
    static let stockUp = Color(red: 248/255, green: 81/255, blue: 73/255)     // #f85149 (上涨红)
    static let stockDown = Color(red: 63/255, green: 185/255, blue: 80/255)   // #3fb950 (下跌绿)
    static let okGreen = Color(red: 63/255, green: 185/255, blue: 80/255)     // #3fb950 (系统正常)
    static let warnAmber = Color(red: 210/255, green: 153/255, blue: 34/255)  // #d29922
    static let textMuted = Color(red: 139/255, green: 148/255, blue: 158/255) // #8b949e

    static func pnlColor(_ value: Double) -> Color {
        if value > 0 { return stockUp }
        if value < 0 { return stockDown }
        return textMuted
    }
}

struct ContentView: View {
    @ObservedObject var vm: AppViewModel
    @StateObject private var stage0Store = Stage0SQLiteStore()

    init(vm: AppViewModel) {
        self.vm = vm
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(red: 22/255, green: 27/255, blue: 34/255, alpha: 1.0)
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    var body: some View {
        TabView {
            if let auto = vm.automation {
                HomeView(vm: vm, auto: auto)
                    .tabItem {
                        Label("首页", systemImage: "chart.line.uptrend.xyaxis")
                    }
            }

            PlaceholderModuleView(
                title: "股票推荐",
                icon: "sparkles",
                stageLabel: "Batch B 接入",
                description: "MimiCore 算法与统一自动行情底座已就绪。\n\nBatch B 将接入全市场两阶段扫描、板块热度排名、自动驾驶 A~G 状态机与历史信号追踪。"
            )
            .tabItem {
                Label("股票推荐", systemImage: "sparkles")
            }

            PlaceholderModuleView(
                title: "我的持仓",
                icon: "briefcase.fill",
                stageLabel: "Batch C 接入",
                description: "个人实盘持仓记录与「我的持仓顾问」（含离线 OCR 截图识别）将在 Batch C 接入，与历史信号严格隔离。"
            )
            .tabItem {
                Label("我的持仓", systemImage: "briefcase.fill")
            }

            PlaceholderModuleView(
                title: "交易记录",
                icon: "list.bullet.rectangle",
                stageLabel: "Batch C 接入",
                description: "10,000 元模拟账户、T+1 持仓管理、资金流水与收益曲线将在 Batch C 接入。"
            )
            .tabItem {
                Label("交易记录", systemImage: "list.bullet.rectangle")
            }

            SettingsView(vm: vm, auto: vm.automation, stage0Store: stage0Store)
                .tabItem {
                    Label("设置", systemImage: "gearshape.fill")
                }
        }
        .tint(MimiTheme.accentBlue)
    }
}

private struct HomeView: View {
    @ObservedObject var vm: AppViewModel
    @ObservedObject var auto: MarketAutomationService

    private var appVersion: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.1"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "4"
        return "v\(ver) (Build \(build))"
    }

    private var nextRefreshText: String {
        guard auto.autoRefreshEnabled else { return "已暂停（手动模式）" }
        guard let next = auto.nextRefreshAt else { return "准备中" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return "\(f.string(from: next))（\(auto.nextRefreshCountdown)s）"
    }

    private var statusBadgeColor: Color {
        if auto.isOffline || auto.isStaleData || auto.marketStatusLabel == "缺失" {
            return MimiTheme.warnAmber
        }
        return MimiTheme.accentBlue
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. 系统总览
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("咪咪 AI 选股系统")
                                    .font(.title2.bold())
                                    .foregroundColor(.white)
                                Text("iOS 原生端 · \(appVersion)")
                                    .font(.subheadline)
                                    .foregroundColor(MimiTheme.accentBlue)
                            }
                            Spacer()
                            Label(auto.autoRefreshEnabled ? "自动监控" : "手动模式", systemImage: "bolt.horizontal.circle.fill")
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background((auto.autoRefreshEnabled ? MimiTheme.okGreen : MimiTheme.warnAmber).opacity(0.18))
                                .foregroundColor(auto.autoRefreshEnabled ? MimiTheme.okGreen : MimiTheme.warnAmber)
                                .clipShape(Capsule())
                        }

                        Divider().background(MimiTheme.border)

                        InfoRow(label: "运行阶段", value: auto.phaseNote)
                        InfoRow(label: "模拟账户", value: "10,000 元 · 单笔风险 2%")
                        InfoRow(label: "涨跌配色", value: "A股标准（红涨绿跌）", valueColor: MimiTheme.stockUp)
                    }
                    .cardStyle()

                    // 2. 大盘指数自动行情卡片
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("大盘指数（统一行情托管）")
                                .font(.headline)
                                .foregroundColor(.white)
                            Spacer()
                            Button {
                                Task { await vm.manualRefreshMarket() }
                            } label: {
                                if auto.isRefreshing {
                                    ProgressView().scaleEffect(0.8)
                                } else {
                                    Label("立即刷新", systemImage: "arrow.clockwise")
                                        .font(.caption.bold())
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(MimiTheme.accentBlue)
                                        .foregroundColor(.black)
                                        .cornerRadius(6)
                                }
                            }
                            .disabled(auto.isRefreshing)
                        }

                        InfoRow(label: "数据来源", value: auto.marketSource)
                        InfoRow(label: "行情状态", value: "\(auto.marketStatusLabel)（\(auto.respMs)ms）", valueColor: statusBadgeColor)
                        InfoRow(label: "最后更新", value: auto.lastUpdatedAt)
                        InfoRow(label: "下次刷新", value: nextRefreshText, valueColor: auto.autoRefreshEnabled ? MimiTheme.okGreen : MimiTheme.textMuted)

                        if !auto.lastError.isEmpty {
                            Text("提示：\(auto.lastError)")
                                .font(.caption)
                                .foregroundColor(MimiTheme.warnAmber)
                        }

                        Divider().background(MimiTheme.border)

                        if auto.indices.isEmpty {
                            Text("正在自动检查或等待网络响应，绝不展示虚假行情。")
                                .font(.footnote)
                                .foregroundColor(MimiTheme.textMuted)
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                ForEach(auto.indices) { idx in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(idx.name)
                                            .font(.caption)
                                            .foregroundColor(MimiTheme.textMuted)
                                        Text(String(format: "%.2f", idx.price))
                                            .font(.subheadline.bold().monospacedDigit())
                                            .foregroundColor(MimiTheme.pnlColor(idx.pctChg))
                                        Text(String(format: "%+.2f%%", idx.pctChg))
                                            .font(.caption.bold().monospacedDigit())
                                            .foregroundColor(MimiTheme.pnlColor(idx.pctChg))
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                                    .background(MimiTheme.bgMain)
                                    .cornerRadius(8)
                                }
                            }
                        }
                    }
                    .cardStyle()

                    // 3. 系统健康检查
                    VStack(alignment: .leading, spacing: 10) {
                        Text("系统健康检查")
                            .font(.headline)
                            .foregroundColor(.white)

                        ForEach(vm.healthItems) { item in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: item.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundColor(item.ok ? MimiTheme.okGreen : MimiTheme.warnAmber)
                                    .font(.footnote)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(item.name)
                                            .font(.footnote.bold())
                                            .foregroundColor(.white)
                                        Spacer()
                                        Text(item.status)
                                            .font(.caption.bold())
                                            .foregroundColor(item.ok ? MimiTheme.okGreen : MimiTheme.warnAmber)
                                    }
                                    Text(item.detail)
                                        .font(.caption)
                                        .foregroundColor(MimiTheme.textMuted)
                                }
                            }
                        }
                    }
                    .cardStyle()
                }
                .padding(16)
            }
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle("咪咪 AI 选股")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct PlaceholderModuleView: View {
    let title: String
    let icon: String
    let stageLabel: String
    let description: String

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Spacer()
                Image(systemName: icon)
                    .font(.system(size: 44))
                    .foregroundColor(MimiTheme.accentBlue)
                Text(title)
                    .font(.title2.bold())
                    .foregroundColor(.white)
                Text(stageLabel)
                    .font(.caption.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(MimiTheme.warnAmber.opacity(0.2))
                    .foregroundColor(MimiTheme.warnAmber)
                    .clipShape(Capsule())
                Text(description)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundColor(MimiTheme.textMuted)
                    .padding(.horizontal, 28)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct SettingsView: View {
    @ObservedObject var vm: AppViewModel
    var auto: MarketAutomationService?
    @ObservedObject var stage0Store: Stage0SQLiteStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. 行情自动化设置
                    if let auto {
                        AutomationSettingsCard(auto: auto)
                    }

                    // 2. 27 张 SQLite 表与备份管理
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("本地数据库与备份（mimi.db）")
                                .font(.headline)
                                .foregroundColor(.white)
                            Spacer()
                            Text("\(vm.tableCounts.count)/27 表")
                                .font(.caption.bold())
                                .foregroundColor(MimiTheme.okGreen)
                        }

                        HStack(spacing: 12) {
                            Button {
                                vm.createBackup()
                            } label: {
                                Label("立即备份数据库", systemImage: "square.and.arrow.down")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(MimiTheme.accentBlue)
                                    .foregroundColor(.black)
                                    .cornerRadius(8)
                            }
                            Button {
                                vm.refreshLocalDiagnostics()
                            } label: {
                                Label("刷新统计", systemImage: "arrow.clockwise")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(MimiTheme.border)
                                    .foregroundColor(.white)
                                    .cornerRadius(8)
                            }
                        }

                        if !vm.backupMessage.isEmpty {
                            Text(vm.backupMessage)
                                .font(.caption)
                                .foregroundColor(MimiTheme.okGreen)
                        }

                        if !vm.backups.isEmpty {
                            Divider().background(MimiTheme.border)
                            ForEach(vm.backups.prefix(3), id: \.path) { url in
                                HStack {
                                    Text(url.lastPathComponent)
                                        .font(.caption2)
                                        .foregroundColor(.white)
                                    Spacer()
                                    ShareLink(item: url) {
                                        Label("导出", systemImage: "square.and.arrow.up")
                                            .font(.caption2.bold())
                                            .foregroundColor(MimiTheme.accentBlue)
                                    }
                                }
                            }
                        }
                    }
                    .cardStyle()

                    // 3. 行情源遥测
                    VStack(alignment: .leading, spacing: 8) {
                        Text("行情源遥测与熔断")
                            .font(.headline)
                            .foregroundColor(.white)
                        Divider().background(MimiTheme.border)
                        InfoRow(label: "累计请求 / 成功率", value: "\(vm.telemetry.totalRequests) 次 / \(vm.telemetry.successRate)%")
                        InfoRow(label: "最近来源 / 状态", value: "\(vm.telemetry.lastSource.isEmpty ? "--" : vm.telemetry.lastSource) / \(vm.telemetry.lastStatus)")
                        InfoRow(label: "冷却熔断源", value: vm.telemetry.blockedSources.isEmpty ? "无" : vm.telemetry.blockedSources.keys.sorted().joined(separator: ", "))
                    }
                    .cardStyle()

                    // 4. 风控与策略参数
                    VStack(alignment: .leading, spacing: 8) {
                        Text("风控与策略参数（只读）")
                            .font(.headline)
                            .foregroundColor(.white)
                        Divider().background(MimiTheme.border)
                        InfoRow(label: "初始模拟资金", value: "10,000 元")
                        InfoRow(label: "单笔计划风险", value: "2%（iOS 正式标准）", valueColor: MimiTheme.accentBlue)
                        InfoRow(label: "交易规则", value: "A股 T+1 · 100股整数倍 · 禁止真实下单")
                    }
                    .cardStyle()

                    // 5. 保留阶段 0 SQLite 测试
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("阶段 0 测试库（独立隔离）")
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                            Spacer()
                            Text("共 \(stage0Store.records.count) 条")
                                .font(.caption)
                                .foregroundColor(MimiTheme.accentBlue)
                        }
                        Button {
                            stage0Store.insertTestRecord()
                        } label: {
                            Text("写入 Stage 0 测试记录")
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(MimiTheme.border)
                                .foregroundColor(.white)
                                .cornerRadius(8)
                        }
                    }
                    .cardStyle()
                }
                .padding(16)
            }
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle("设置与数据")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct AutomationSettingsCard: View {
    @ObservedObject var auto: MarketAutomationService

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("行情自动化设置")
                .font(.headline)
                .foregroundColor(.white)
            Divider().background(MimiTheme.border)

            Toggle(isOn: $auto.autoRefreshEnabled) {
                Text("前台自动刷新行情")
                    .font(.subheadline)
                    .foregroundColor(.white)
            }
            .tint(MimiTheme.accentBlue)

            HStack {
                Text("刷新间隔")
                    .font(.subheadline)
                    .foregroundColor(.white)
                Spacer()
                Picker("刷新间隔", selection: $auto.refreshIntervalSeconds) {
                    Text("15 秒").tag(TimeInterval(15))
                    Text("30 秒").tag(TimeInterval(30))
                    Text("60 秒").tag(TimeInterval(60))
                    Text("120 秒").tag(TimeInterval(120))
                }
                .pickerStyle(.menu)
            }

            Text("说明：App 切入后台后由 iOS 16 系统调度后台刷新（不承诺锁屏每30秒唤醒）；断网时保留最后一次有效数据并标明延迟/过期，恢复后自动补齐。")
                .font(.caption2)
                .foregroundColor(MimiTheme.textMuted)
        }
        .cardStyle()
    }
}

private struct InfoRow: View {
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

private extension View {
    func cardStyle() -> some View {
        self
            .padding(16)
            .background(MimiTheme.bgCard)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(MimiTheme.border, lineWidth: 1))
            .cornerRadius(12)
    }
}
