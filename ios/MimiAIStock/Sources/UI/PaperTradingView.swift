import Charts
import SwiftUI

struct PaperTradingView: View {
    @ObservedObject var vm: AppViewModel
    @State private var bottomTab: Int = 0 // 0=持仓与曲线, 1=成交记录(左滑删除), 2=交易统计, 3=交易复盘
    @State private var showBuySheet = false
    @State private var showSellSheet = false
    @State private var showCapitalSheet = false
    @State private var showCopyLiveSheet = false
    @State private var showTodayPnlDetail = false
    @State private var showResetAlert = false
    @State private var initCapInput = ""

    private var outcome: AccountReplayOutcome? { vm.paperLedgerOutcome }
    private var dash: LedgerAccountDashboard? { outcome?.dashboard }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 顶部：账户标识 + 核心资产概览
                topAccountHeader

                // 主内容区（成交记录与复盘均使用 List 保证微信式 .swipeActions 流畅触发）
                if bottomTab == 1 {
                    TradeRecordsSwipeListView(vm: vm, accountType: .paper)
                } else if bottomTab == 3 {
                    TradeReviewsSwipeListView(vm: vm, accountType: .paper)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if !vm.ledgerActionMessage.isEmpty {
                                Text(vm.ledgerActionMessage)
                                    .font(.caption2)
                                    .foregroundColor(MimiTheme.accentBlue)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(MimiTheme.bgCard).cornerRadius(8)
                            }
                            if !vm.ledgerErrorMessage.isEmpty {
                                Text(vm.ledgerErrorMessage)
                                    .font(.caption2.bold())
                                    .foregroundColor(MimiTheme.stockUp)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(MimiTheme.stockUp.opacity(0.12)).cornerRadius(8)
                            }

                            if bottomTab == 0 {
                                overviewAndCurveSection
                                positionsSection
                            } else {
                                TradeStatisticsAndCurveView(outcome: outcome)
                            }
                        }
                        .padding(16)
                    }
                }

                // 底部：买入 / 卖出 / 成交记录 / 交易统计 / 交易复盘
                bottomActionBar
            }
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle("模拟交易")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { vm.refreshTradeLedgers() }
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    NavigationLink {
                        UnifiedTrashView(vm: vm)
                    } label: {
                        Image(systemName: "trash")
                    }
                    Menu {
                        Button("复制实盘持仓到模拟账户") { showCopyLiveSheet = true }
                        Button("修改初始模拟资金") {
                            initCapInput = String(format: "%.0f", dash?.initialCapital ?? 10000)
                            showCapitalSheet = true
                        }
                        Button("重新计算持仓") { vm.recalculatePaperPositions() }
                        Button("重置旧模拟引擎", role: .destructive) { showResetAlert = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showCopyLiveSheet) {
                CopyLiveToPaperSheet(vm: vm)
            }
            .sheet(isPresented: $showTodayPnlDetail) {
                TodayPnlDetailSheet(accountType: .paper, breakdown: dash?.todayPnlDetail)
            }
            .sheet(isPresented: $showBuySheet) {
                LedgerBuySheet(vm: vm, accountType: .paper)
            }
            .sheet(isPresented: $showSellSheet) {
                LedgerSellSheet(vm: vm, accountType: .paper)
            }
            .sheet(isPresented: $showCapitalSheet) {
                NavigationStack {
                    Form {
                        Section("修改模拟账户初始资金") {
                            TextField("初始资金（元）", text: $initCapInput)
                                .keyboardType(.decimalPad)
                            Text("说明：修改初始资金仅重新计算当前可用现金、总资产、累计收益率与最大回撤，绝不篡改任何历史成交记录。")
                                .font(.caption2)
                                .foregroundColor(MimiTheme.warnAmber)
                        }
                        Section {
                            Button("确认修改") {
                                if let v = Double(initCapInput), v > 0 {
                                    vm.updateLedgerInitialCapital(accountType: .paper, newCapital: v)
                                    showCapitalSheet = false
                                }
                            }
                            .foregroundColor(MimiTheme.accentBlue)
                        }
                    }
                    .navigationTitle("初始资金设置")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("取消") { showCapitalSheet = false }
                        }
                    }
                }
            }
            .alert("确认重置旧模拟账户？", isPresented: $showResetAlert) {
                Button("取消", role: .cancel) {}
                Button("重置为 10,000 元", role: .destructive) { vm.resetPaperAccount() }
            } message: {
                Text("重置前将自动备份 SQLite 数据库。")
            }
        }
    }

    private var topAccountHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("模拟账户（虚拟资金 · 与实盘严格隔离）")
                    .font(.caption2.bold())
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(MimiTheme.accentBlue.opacity(0.2))
                    .foregroundColor(MimiTheme.accentBlue)
                    .cornerRadius(5)
                Spacer()
                Text("T+1 · 100股整手")
                    .font(.caption2)
                    .foregroundColor(MimiTheme.textMuted)
            }
            if let d = dash {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("总资产").font(.caption2).foregroundColor(MimiTheme.textMuted)
                        Text(String(format: "¥%.2f", d.totalAssets))
                            .font(.title3.bold().monospacedDigit())
                            .foregroundColor(.white)
                    }
                    Spacer()
                    VStack(alignment: .center, spacing: 2) {
                        Text("可用资金").font(.caption2).foregroundColor(MimiTheme.textMuted)
                        Text(String(format: "¥%.2f", d.availableCash))
                            .font(.subheadline.bold().monospacedDigit())
                            .foregroundColor(.white)
                    }
                    Spacer()
                    Button {
                        showTodayPnlDetail = true
                    } label: {
                        VStack(alignment: .center, spacing: 2) {
                            HStack(spacing: 2) {
                                Text("今日盈亏").font(.caption2).foregroundColor(MimiTheme.textMuted)
                                Image(systemName: "info.circle").font(.caption2).foregroundColor(MimiTheme.accentBlue)
                            }
                            let valid = d.todayPnlDetail?.isDataValid ?? true
                            Text(valid ? String(format: "%+.2f", d.todayPnl) : "数据不足")
                                .font(.subheadline.bold().monospacedDigit())
                                .foregroundColor(valid ? MimiTheme.pnlColor(d.todayPnl) : MimiTheme.warnAmber)
                        }
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("累计收益").font(.caption2).foregroundColor(MimiTheme.textMuted)
                        Text(String(format: "%+.2f%%", d.totalReturnPct))
                            .font(.subheadline.bold().monospacedDigit())
                            .foregroundColor(MimiTheme.pnlColor(d.totalReturnPct))
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(MimiTheme.bgCard)
    }

    @ViewBuilder
    private var overviewAndCurveSection: some View {
        if let d = dash {
            VStack(alignment: .leading, spacing: 8) {
                Text("模拟账户核心指标（本金 ¥\(String(format: "%.0f", d.initialCapital))）")
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    miniMetric("持仓市值", String(format: "¥%.2f", d.marketValue))
                    miniMetric("累计收益额", String(format: "%+.2f", d.cumulativePnl))
                    miniMetric("已实现盈亏", String(format: "%+.2f", d.realizedPnl))
                    miniMetric("未实现盈亏", String(format: "%+.2f", d.unrealizedPnl))
                    miniMetric("最大回撤", String(format: "%.2f%%", d.maxDrawdownPct))
                    miniMetric("胜率 / 盈亏比", String(format: "%.0f%% / %.2f", d.winRatePct, d.profitFactor))
                    miniMetric("交易次数", "\(d.tradeCount) 笔")
                    miniMetric("连胜 / 连亏", "\(d.maxWinStreak) / \(d.maxLossStreak)")
                    miniMetric("仓位 / 使用率", String(format: "%.0f%% / %.0f%%", d.positionRatioPct, d.cashUtilizationPct))
                }
            }
            .cardStyle()
        }

        if let st = vm.paperSyncStatus {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("模拟持仓同步状态")
                        .font(.caption.bold())
                        .foregroundColor(.white)
                    Spacer()
                    Text(st.isConsistent ? "账实一致" : "需要重算")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background((st.isConsistent ? MimiTheme.okGreen : MimiTheme.stockUp).opacity(0.2))
                        .foregroundColor(st.isConsistent ? MimiTheme.okGreen : MimiTheme.stockUp)
                        .cornerRadius(4)
                }
                Text("有效成交 \(st.validTradeCount) 笔 · 期初库存 \(st.openingPositionCount) 只 · 当前持仓 \(st.currentPositionCount) 只")
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(MimiTheme.textMuted)
                HStack {
                    Text("计算时间：\(st.calculatedAt)")
                        .font(.caption2)
                        .foregroundColor(MimiTheme.textMuted)
                    Spacer()
                    Button("重新计算持仓") { vm.recalculatePaperPositions() }
                        .font(.caption2.bold())
                        .foregroundColor(MimiTheme.accentBlue)
                }
            }
            .cardStyle()
        }

        if let curve = outcome?.statistics.dailyCurve, !curve.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("资产收益曲线")
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                Chart(curve) { pt in
                    LineMark(x: .value("日期", pt.date), y: .value("累计%", pt.cumReturnPct))
                        .foregroundStyle(MimiTheme.accentBlue)
                }
                .frame(height: 130)
            }
            .cardStyle()
        }
    }

    @ViewBuilder
    private var positionsSection: some View {
        let positions = outcome?.positions ?? []
        Text("当前模拟持仓（\(positions.count) 只）")
            .font(.subheadline.bold())
            .foregroundColor(.white)

        if positions.isEmpty {
            Text("当前空仓，可点击底部「买入」录入模拟交易或关联选股信号。")
                .font(.caption)
                .foregroundColor(MimiTheme.textMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()
        } else {
            ForEach(positions) { p in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(p.name) \(p.code)")
                                .font(.subheadline.bold()).foregroundColor(.white)
                            Text("持仓 \(p.qty)股 · 可卖 \(p.availQty)股(T+1) · 持仓 \(p.holdDays)天")
                                .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(String(format: "%+.2f (%+.2f%%)", p.floatingPnl, p.floatingPnlPct))
                                .font(.subheadline.bold().monospacedDigit())
                                .foregroundColor(MimiTheme.pnlColor(p.floatingPnl))
                            Text(String(format: "仓位 %.1f%% · 今日 %+.2f%%", p.weightPct, p.todayChangePct))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(MimiTheme.textMuted)
                        }
                    }
                    HStack(spacing: 12) {
                        Text(String(format: "成本 %.2f", p.costPrice))
                        Text(String(format: "现价 %.2f", p.lastPrice))
                        Text(String(format: "市值 ¥%.2f", p.marketValue))
                    }
                    .font(.caption2.monospacedDigit()).foregroundColor(.white)
                    if p.stopLoss > 0 || p.takeProfit > 0 {
                        Text(String(format: "止损 %.2f · 止盈 %.2f", p.stopLoss, p.takeProfit))
                            .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.warnAmber)
                    }
                    if !p.buyReason.isEmpty {
                        Text("买入理由：\(p.buyReason)")
                            .font(.caption2).foregroundColor(MimiTheme.textMuted)
                    }
                    Text("提示：\(p.riskHint)")
                        .font(.caption2).foregroundColor(p.availQty == 0 ? MimiTheme.warnAmber : MimiTheme.okGreen)
                }
                .cardStyle()
            }
        }
    }

    @ViewBuilder
    private var tradeReviewsSection: some View {
        let records = outcome?.records ?? []
        Text("交易复盘记录（点击成交记录可补充复盘）")
            .font(.subheadline.bold())
            .foregroundColor(.white)

        if records.isEmpty {
            Text("暂无成交复盘记录").font(.caption).foregroundColor(MimiTheme.textMuted).cardStyle()
        } else {
            ForEach(records.prefix(20)) { r in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(r.side.displayName) · \(r.name)(\(r.code))")
                            .font(.caption.bold()).foregroundColor(.white)
                        Spacer()
                        Text(r.tradeDate).font(.caption2).foregroundColor(MimiTheme.textMuted)
                    }
                    if !r.reason.isEmpty {
                        Text("买卖理由：\(r.reason)").font(.caption2).foregroundColor(MimiTheme.accentBlue)
                    }
                    if !r.reviewAIOpinion.isEmpty {
                        Text("AI当时判断：\(r.reviewAIOpinion)").font(.caption2).foregroundColor(.white)
                    }
                    if !r.reviewActualTrend.isEmpty {
                        Text("实际走势：\(r.reviewActualTrend)").font(.caption2).foregroundColor(MimiTheme.textMuted)
                    }
                    HStack(spacing: 10) {
                        Text(r.reviewFollowedPlan ? "✓ 按计划执行" : "✗ 未按计划")
                            .foregroundColor(r.reviewFollowedPlan ? MimiTheme.okGreen : MimiTheme.stockUp)
                        Text(r.reviewViolatedSL ? "✗ 违反止损" : "✓ 严守止损")
                            .foregroundColor(r.reviewViolatedSL ? MimiTheme.stockUp : MimiTheme.okGreen)
                        Text(r.reviewMatchedStrategy ? "✓ 符合策略" : "✗ 偏离策略")
                            .foregroundColor(r.reviewMatchedStrategy ? MimiTheme.okGreen : MimiTheme.warnAmber)
                    }
                    .font(.caption2.bold())
                }
                .cardStyle()
            }
        }
    }

    private var bottomActionBar: some View {
        HStack(spacing: 6) {
            Button {
                showBuySheet = true
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "plus.circle.fill")
                    Text("买入").font(.caption2.bold())
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(MimiTheme.stockUp.opacity(0.2))
                .foregroundColor(MimiTheme.stockUp)
                .cornerRadius(8)
            }

            Button {
                showSellSheet = true
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "minus.circle.fill")
                    Text("卖出").font(.caption2.bold())
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(MimiTheme.okGreen.opacity(0.2))
                .foregroundColor(MimiTheme.okGreen)
                .cornerRadius(8)
            }

            tabBtn("持仓", icon: "chart.pie.fill", tag: 0)
            tabBtn("成交记录", icon: "list.bullet.rectangle", tag: 1)
            tabBtn("统计", icon: "chart.bar.fill", tag: 2)
            tabBtn("复盘", icon: "doc.text.magnifyingglass", tag: 3)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(MimiTheme.bgCard)
    }

    private func tabBtn(_ title: String, icon: String, tag: Int) -> some View {
        Button {
            bottomTab = tag
        } label: {
            VStack(spacing: 2) {
                Image(systemName: icon)
                Text(title).font(.caption2.bold())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(bottomTab == tag ? MimiTheme.accentBlue.opacity(0.25) : Color.clear)
            .foregroundColor(bottomTab == tag ? MimiTheme.accentBlue : MimiTheme.textMuted)
            .cornerRadius(8)
        }
    }

    private func miniMetric(_ title: String, _ val: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundColor(MimiTheme.textMuted)
            Text(val).font(.caption2.bold().monospacedDigit()).foregroundColor(.white).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(7)
        .background(MimiTheme.bgMain)
        .cornerRadius(7)
    }
}
