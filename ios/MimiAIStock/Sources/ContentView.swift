import SwiftUI

enum MimiTheme {
    static let bgMain = Color(red: 13/255, green: 17/255, blue: 23/255)       // #0d1117
    static let bgCard = Color(red: 22/255, green: 27/255, blue: 34/255)       // #161b22
    static let border = Color(red: 48/255, green: 54/255, blue: 61/255)       // #30363d
    static let accentBlue = Color(red: 88/255, green: 166/255, blue: 255/255) // #58a6ff
    static let statusGreen = Color(red: 63/255, green: 185/255, blue: 80/255) // #3fb950
    static let warnAmber = Color(red: 210/255, green: 153/255, blue: 34/255)  // #d29922
    static let textMuted = Color(red: 139/255, green: 148/255, blue: 158/255) // #8b949e
}

struct ContentView: View {
    @StateObject private var store = Stage0SQLiteStore()

    init() {
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(red: 22/255, green: 27/255, blue: 34/255, alpha: 1.0)
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    var body: some View {
        TabView {
            HomeView(store: store)
                .tabItem {
                    Label("首页", systemImage: "chart.line.uptrend.xyaxis")
                }

            PlaceholderModuleView(
                title: "股票推荐",
                icon: "sparkles",
                stageLabel: "阶段 2~3 接入",
                description: "本地选股算法（MarketRules / TechnicalIndicators / StockScorer / TradePlanner / StockSelectionEngine）已在阶段 1 完成迁移。\n\n当前尚未接入实时行情，不生成虚假推荐。"
            )
            .tabItem {
                Label("股票推荐", systemImage: "sparkles")
            }

            PlaceholderModuleView(
                title: "我的持仓",
                icon: "briefcase.fill",
                stageLabel: "阶段 4 接入",
                description: "个人实盘持仓记录与「我的持仓顾问」将在阶段 4 实现，与历史选股信号严格隔离，绝不触发真实券商下单。"
            )
            .tabItem {
                Label("我的持仓", systemImage: "briefcase.fill")
            }

            PlaceholderModuleView(
                title: "交易记录",
                icon: "list.bullet.rectangle",
                stageLabel: "阶段 4 接入",
                description: "10,000 元模拟账户流水、T+1 持仓与资金曲线将在阶段 4 接入本地 SQLite。"
            )
            .tabItem {
                Label("交易记录", systemImage: "list.bullet.rectangle")
            }

            SettingsView()
                .tabItem {
                    Label("设置", systemImage: "gearshape.fill")
                }
        }
        .tint(MimiTheme.accentBlue)
    }
}

private struct HomeView: View {
    @ObservedObject var store: Stage0SQLiteStore

    private var appVersion: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "2"
        return "v\(ver) (Build \(build))"
    }

    private let completedModules = [
        ("MarketRules", "A股板块 / 涨跌停 / T+1 / 整手"),
        ("TechnicalIndicators", "MA / EMA / MACD / RSI / KDJ / ATR / BOLL"),
        ("StockScorer", "25/20/20/15/15/5 正式评分"),
        ("TradePlanner", "ATR止损 / 2R止盈 / 2%单笔风控"),
        ("StockSelectionEngine", "本地选股总入口（最多5只/允许空仓）")
    ]

    private let pendingModules = [
        "免费行情直连 (阶段2)",
        "完整SQLite业务库 (阶段2)",
        "模拟交易与持仓顾问 (阶段4)",
        "盘中/龙虎榜/回测复盘 (阶段5)"
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 顶部总览卡片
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
                            Label("核心算法就绪", systemImage: "cpu.fill")
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(MimiTheme.statusGreen.opacity(0.18))
                                .foregroundColor(MimiTheme.statusGreen)
                                .clipShape(Capsule())
                        }

                        Divider().background(MimiTheme.border)

                        InfoRow(label: "当前阶段", value: "核心算法迁移（阶段 1）")
                        InfoRow(label: "模拟账户", value: "10,000 元", valueColor: MimiTheme.statusGreen)
                        InfoRow(label: "交易风格", value: "高胜率精选（1~5 交易日）")
                        InfoRow(label: "单笔风险", value: "2%（严格 100 股整数倍 · T+1）", valueColor: MimiTheme.accentBlue)
                        InfoRow(label: "数据状态", value: "尚未接入实时行情", valueColor: MimiTheme.warnAmber)
                    }
                    .cardStyle()

                    // 今日精选状态卡片
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("今日精选")
                                .font(.headline)
                                .foregroundColor(.white)
                            Spacer()
                            Text("本地测试状态")
                                .font(.caption)
                                .foregroundColor(MimiTheme.warnAmber)
                        }
                        Text("当前处于阶段 1（本地算法迁移），暂未接入外部免费行情接口，因此不展示虚假股票推荐。目标规则：每日最多 5 只（3~5 只），不达标允许空仓。")
                            .font(.footnote)
                            .foregroundColor(MimiTheme.textMuted)
                    }
                    .cardStyle()

                    // 算法模块状态卡片
                    VStack(alignment: .leading, spacing: 10) {
                        Text("算法状态")
                            .font(.headline)
                            .foregroundColor(.white)

                        ForEach(completedModules, id: \.0) { name, desc in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(MimiTheme.statusGreen)
                                    .font(.footnote)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(name)
                                        .font(.footnote.bold())
                                        .foregroundColor(.white)
                                    Text(desc)
                                        .font(.caption)
                                        .foregroundColor(MimiTheme.textMuted)
                                }
                            }
                        }

                        Divider().background(MimiTheme.border)

                        Text("待迁移模块")
                            .font(.caption.bold())
                            .foregroundColor(MimiTheme.textMuted)

                        ForEach(pendingModules, id: \.self) { item in
                            HStack(spacing: 8) {
                                Image(systemName: "clock")
                                    .foregroundColor(MimiTheme.warnAmber)
                                    .font(.caption)
                                Text(item)
                                    .font(.caption)
                                    .foregroundColor(MimiTheme.textMuted)
                            }
                        }
                    }
                    .cardStyle()

                    // 保留阶段 0 SQLite 持久化测试卡片
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("SQLite 本地持久化测试（阶段 0 保留）")
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                            Spacer()
                            Text("共 \(store.records.count) 条")
                                .font(.caption.bold())
                                .foregroundColor(MimiTheme.accentBlue)
                        }
                        Text("状态：\(store.lastStatus)")
                            .font(.caption)
                            .foregroundColor(MimiTheme.statusGreen)

                        HStack(spacing: 12) {
                            Button {
                                store.insertTestRecord()
                            } label: {
                                Label("写入测试数据", systemImage: "plus.circle.fill")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(MimiTheme.accentBlue)
                                    .foregroundColor(.black)
                                    .cornerRadius(8)
                            }
                            Button {
                                store.loadRecords()
                            } label: {
                                Label("刷新读取", systemImage: "arrow.clockwise")
                                    .font(.caption.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(MimiTheme.border)
                                    .foregroundColor(.white)
                                    .cornerRadius(8)
                            }
                        }

                        ForEach(store.records.prefix(5)) { rec in
                            HStack {
                                Text("#\(rec.id)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundColor(MimiTheme.accentBlue)
                                Text(rec.label)
                                    .font(.caption)
                                    .foregroundColor(.white)
                                Spacer()
                                Text(rec.createdAt)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundColor(MimiTheme.textMuted)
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
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("风控与策略参数（只读）")
                            .font(.headline)
                            .foregroundColor(.white)
                        Divider().background(MimiTheme.border)
                        InfoRow(label: "初始模拟资金", value: "10,000 元")
                        InfoRow(label: "单笔计划风险", value: "2%（iOS 正式标准）", valueColor: MimiTheme.accentBlue)
                        InfoRow(label: "交易规则", value: "A股 T+1 · 100股整数倍")
                        InfoRow(label: "每日精选上限", value: "最多 5 只（允许空仓）")
                        InfoRow(label: "真实券商下单", value: "永久禁止", valueColor: MimiTheme.warnAmber)
                        InfoRow(label: "数据存储", value: "100% 本地 SQLite（不上传）")
                    }
                    .cardStyle()
                }
                .padding(16)
            }
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
        }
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
