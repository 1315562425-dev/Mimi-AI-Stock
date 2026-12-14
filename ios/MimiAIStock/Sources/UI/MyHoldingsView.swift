import PhotosUI
import SwiftUI
import Vision

struct MyHoldingsView: View {
    @ObservedObject var vm: AppViewModel
    @State private var subTab: Int = 0
    @State private var showAddSheet = false
    @State private var showCapitalSheet = false
    @State private var showDeletedSection = false
    @State private var showLedgerBuy = false
    @State private var showLedgerSell = false
    @State private var showTodayPnlDetail = false
    @State private var pendingDeleteHolding: UnifiedHoldingItem? = nil

    @State private var codeInput = ""
    @State private var nameInput = ""
    @State private var priceInput = ""
    @State private var qtyInput = ""
    @State private var feesInput = "0"
    @State private var buyDate = Date()
    @State private var buyTime = Date()
    @State private var notesInput = ""
    @State private var pasteText = ""
    @State private var selectedPhoto: PhotosPickerItem? = nil
    @State private var ocrStatus = ""

    @State private var initCapInput = ""
    @State private var availCashInput = ""

    private var isLiveTab: Bool { vm.selectedHoldingAccountTab != "paper" }
    private var activeHoldings: [UnifiedHoldingItem] { isLiveTab ? vm.liveUnifiedHoldings : vm.paperUnifiedHoldings }
    private var activeOverview: HoldingAccountOverview? { isLiveTab ? vm.liveAccountOverview : vm.paperAccountOverview }
    private var activeDiagHistory: [HoldingDiagnosisRecord] { isLiveTab ? vm.liveDiagnosisHistory : vm.paperDiagnosisHistory }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                accountTabBar
                Picker("持仓视图", selection: $subTab) {
                    Text("持仓与强弱榜").tag(0)
                    Text("交易复盘(左滑删)").tag(1)
                    Text("成交记录(左滑删)").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(MimiTheme.bgCard)

                if subTab == 1 {
                    TradeReviewsSwipeListView(vm: vm, accountType: isLiveTab ? .live : .paper)
                } else if subTab == 2 {
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            Button("录入\(isLiveTab ? "实盘" : "模拟")买入") { showLedgerBuy = true }
                                .font(.caption.bold())
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(MimiTheme.stockUp).foregroundColor(.white).cornerRadius(6)
                            Button("录入\(isLiveTab ? "实盘" : "模拟")卖出") { showLedgerSell = true }
                                .font(.caption.bold())
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(MimiTheme.okGreen).foregroundColor(.white).cornerRadius(6)
                            Spacer()
                            Button("刷新重算") { vm.refreshTradeLedgers() }
                                .font(.caption2.bold())
                                .foregroundColor(MimiTheme.accentBlue)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(MimiTheme.bgCard)

                        TradeRecordsSwipeListView(vm: vm, accountType: isLiveTab ? .live : .paper)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            headerControlCard
                            if isLiveTab, let deleted = vm.lastDeletedHolding {
                                undoDeleteBanner(deleted)
                            }
                            if isLiveTab && !vm.liveActionMessage.isEmpty {
                                Text(vm.liveActionMessage)
                                    .font(.caption2)
                                    .foregroundColor(MimiTheme.accentBlue)
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(MimiTheme.bgCard).cornerRadius(8)
                            }
                            if let ov = activeOverview {
                                accountOverviewCard(ov)
                            }
                            if subTab == 0 {
                                holdingsRankSection
                            } else {
                                tradeReviewSection
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle("我的持仓")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { vm.refreshTradeLedgers() }
            .task {
                await vm.refreshHoldingQuotes(forceRefresh: false)
            }
            .sheet(isPresented: $showAddSheet) {
                addHoldingSheet
            }
            .sheet(isPresented: $showCapitalSheet) {
                liveCapitalSheet
            }
            .sheet(isPresented: $showLedgerBuy) {
                LedgerBuySheet(vm: vm, accountType: isLiveTab ? .live : .paper)
            }
            .sheet(isPresented: $showLedgerSell) {
                LedgerSellSheet(vm: vm, accountType: isLiveTab ? .live : .paper)
            }
            .sheet(isPresented: $showTodayPnlDetail) {
                let acct: TradeAccountType = isLiveTab ? .live : .paper
                let bd = isLiveTab ? vm.liveLedgerOutcome?.dashboard.todayPnlDetail : vm.paperLedgerOutcome?.dashboard.todayPnlDetail
                TodayPnlDetailSheet(accountType: acct, breakdown: bd)
            }
            .alert("确认删除实盘持仓？", isPresented: Binding(
                get: { pendingDeleteHolding != nil },
                set: { if !$0 { pendingDeleteHolding = nil } }
            )) {
                Button("取消", role: .cancel) { pendingDeleteHolding = nil }
                Button("确认删除", role: .destructive) {
                    if let target = pendingDeleteHolding {
                        vm.deleteLiveHolding(holdingId: target.holdingId)
                        pendingDeleteHolding = nil
                    }
                }
            } message: {
                if let target = pendingDeleteHolding {
                    Text("股票：\(target.name)（\(target.code)）\n持仓数量：\(target.qty) 股\n\n删除后将移入回收列表，支持随时恢复，不会生成虚假卖出记录。")
                }
            }
        }
    }

    private var accountTabBar: some View {
        VStack(spacing: 6) {
            Picker("账户类型", selection: Binding(
                get: { vm.selectedHoldingAccountTab },
                set: { vm.setHoldingAccountTab($0) }
            )) {
                Text("实盘持仓").tag("live")
                Text("模拟持仓").tag("paper")
            }
            .pickerStyle(.segmented)

            HStack {
                Text(isLiveTab ? "真实账户 · 手动录入管理（独立隔离）" : "模拟账户 · 10,000元本金 · 严格 T+1 风控")
                    .font(.caption2.bold())
                    .foregroundColor(isLiveTab ? MimiTheme.warnAmber : MimiTheme.accentBlue)
                Spacer()
                if isLiveTab {
                    Button("设置资金") {
                        initCapInput = vm.liveInitialCapital.map { String(format: "%.2f", $0) } ?? ""
                        availCashInput = vm.liveAvailableCash.map { String(format: "%.2f", $0) } ?? ""
                        showCapitalSheet = true
                    }
                    .font(.caption2.bold())
                    .foregroundColor(MimiTheme.accentBlue)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(MimiTheme.bgCard)
    }

    private func undoDeleteBanner(_ h: UserHoldingRecord) -> some View {
        HStack {
            Text("已删除 \(h.name)（\(h.code)）")
                .font(.caption).foregroundColor(.white)
            Spacer()
            Button("撤销恢复") {
                vm.restoreLiveHolding(holdingId: h.id)
            }
            .font(.caption.bold())
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(6)
        }
        .padding(10)
        .background(MimiTheme.warnAmber.opacity(0.2))
        .cornerRadius(8)
    }

    private var headerControlCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(isLiveTab ? "实盘持仓管理" : "模拟持仓管理")
                    .font(.headline).foregroundColor(.white)
                Spacer()
                Button {
                    Task { await vm.refreshHoldingQuotes(forceRefresh: true) }
                } label: {
                    if vm.isRefreshingHoldings {
                        ProgressView().scaleEffect(0.75)
                    } else {
                        Label("刷新现价", systemImage: "arrow.clockwise")
                            .font(.caption.bold())
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(MimiTheme.border).foregroundColor(.white).cornerRadius(8)
                    }
                }
                .disabled(vm.isRefreshingHoldings)

                if isLiveTab {
                    Button {
                        buyDate = Date()
                        buyTime = Date()
                        showAddSheet = true
                    } label: {
                        Label("添加实盘", systemImage: "plus")
                            .font(.caption.bold())
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(8)
                    }
                }
            }
            Text(vm.holdingQuoteStatusText)
                .font(.caption2)
                .foregroundColor(vm.holdingQuoteStatusText.contains("失败") ? MimiTheme.warnAmber : MimiTheme.accentBlue)
        }
        .cardStyle()
    }

    private func accountOverviewCard(_ ov: HoldingAccountOverview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(ov.accountType == "live" ? "实盘账户总览" : "模拟账户总览")
                    .font(.subheadline.bold()).foregroundColor(.white)
                Spacer()
                let posTxt = ov.hasCapitalConfigured ? String(format: "仓位 %.1f%%", ov.positionRatioPct) : "仓位 未设置资金"
                Text("\(posTxt) · 盈\(ov.winningCount)/亏\(ov.losingCount)")
                    .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
            }
            Divider().background(MimiTheme.border)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("总资产").font(.caption2).foregroundColor(MimiTheme.textMuted)
                    Text(ov.hasCapitalConfigured ? String(format: "¥%.2f", ov.totalAssets) : "未设置资金")
                        .font(.headline.bold().monospacedDigit())
                        .foregroundColor(ov.hasCapitalConfigured ? .white : MimiTheme.textMuted)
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
                        Text(String(format: "%+.2f", ov.todayPnl)).font(.subheadline.bold().monospacedDigit()).foregroundColor(MimiTheme.pnlColor(ov.todayPnl))
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("总收益率").font(.caption2).foregroundColor(MimiTheme.textMuted)
                    Text(ov.hasCapitalConfigured ? String(format: "%+.2f%%", ov.totalReturnPct) : "--")
                        .font(.headline.bold().monospacedDigit())
                        .foregroundColor(ov.hasCapitalConfigured ? MimiTheme.pnlColor(ov.totalReturnPct) : MimiTheme.textMuted)
                }
            }
            HStack {
                Text(String(format: "市值 %.0f", ov.marketValue))
                Spacer()
                Text(ov.hasCapitalConfigured ? String(format: "可用 %.0f", ov.availableCash) : "可用 未设置")
                Spacer()
                Text(String(format: "浮盈 %+.0f", ov.totalFloatingPnl))
                    .foregroundColor(MimiTheme.pnlColor(ov.totalFloatingPnl))
                Spacer()
                Text(String(format: "已实现 %+.0f", ov.realizedPnl))
                    .foregroundColor(MimiTheme.pnlColor(ov.realizedPnl))
            }
            .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
        }
        .cardStyle()
    }

    @ViewBuilder
    private var holdingsRankSection: some View {
        if activeHoldings.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(isLiveTab ? "实盘当前空仓" : "模拟当前空仓")
                    .font(.subheadline.bold()).foregroundColor(MimiTheme.warnAmber)
                Text(isLiveTab
                     ? "暂无实盘持仓记录。点击下方按钮手动录入您真实买入的 A 股持仓，支持选择历史买入日期与时间。"
                     : "暂无模拟持仓。请在「AI选股」或「模拟交易」中买入 ≥80 分精选标的，严守 T+1 与 100 股整数倍规则。")
                    .font(.caption).foregroundColor(MimiTheme.textMuted)
                if isLiveTab {
                    Button {
                        buyDate = Date()
                        buyTime = Date()
                        showAddSheet = true
                    } label: {
                        Label("添加实盘持仓", systemImage: "plus.circle.fill")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(8)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
        } else {
            HStack {
                Text("持仓强弱榜（点击查看详情）")
                    .font(.caption.bold()).foregroundColor(.white)
                Spacer()
                Picker("排序", selection: $vm.holdingRankMode) {
                    ForEach(HoldingRankMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.menu)
                .onChange(of: vm.holdingRankMode) { _ in
                    vm.rebuildHoldingCenterState()
                }
            }

            ForEach(activeHoldings) { item in
                HStack(spacing: 8) {
                    NavigationLink {
                        HoldingDetailView(item: item, vm: vm)
                    } label: {
                        HoldingRowCard(item: item)
                    }
                    .buttonStyle(.plain)

                    if isLiveTab {
                        Button {
                            pendingDeleteHolding = item
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption.bold())
                                .foregroundColor(MimiTheme.stockUp)
                                .padding(10)
                                .background(MimiTheme.bgCard)
                                .cornerRadius(8)
                        }
                        .accessibilityLabel("删除 \(item.name)")
                    }
                }
            }
        }

        if isLiveTab && !vm.deletedLiveHoldings.isEmpty {
            DisclosureGroup("已删除实盘持仓恢复（\(vm.deletedLiveHoldings.count)）", isExpanded: $showDeletedSection) {
                VStack(spacing: 8) {
                    ForEach(vm.deletedLiveHoldings) { h in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(h.name) \(h.code) · \(h.qty)股")
                                    .font(.caption.bold()).foregroundColor(.white)
                                Text("买入 \(h.buyDate) \(h.buyTime) · 成本 \(String(format: "%.2f", h.costPrice))")
                                    .font(.caption2).foregroundColor(MimiTheme.textMuted)
                            }
                            Spacer()
                            Button("恢复") {
                                vm.restoreLiveHolding(holdingId: h.id)
                            }
                            .font(.caption2.bold())
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(6)
                        }
                        .padding(8).background(MimiTheme.bgElevated).cornerRadius(8)
                    }
                }
                .padding(.top, 6)
            }
            .font(.caption.bold())
            .foregroundColor(MimiTheme.textMuted)
            .cardStyle()
        }
    }

    @ViewBuilder
    private var tradeReviewSection: some View {
        if isLiveTab {
            Text("实盘买卖成交记录")
                .font(.subheadline.bold()).foregroundColor(.white)
            if vm.userActions.isEmpty {
                Text("暂无实盘成交记录").font(.caption).foregroundColor(MimiTheme.textMuted).cardStyle()
            } else {
                ForEach(vm.userActions.prefix(20)) { act in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("\(act.name) \(act.code) · \(act.actionType == "add" ? "买入/加仓" : "卖出") \(act.qty)股")
                                .font(.caption.bold()).foregroundColor(.white)
                            Spacer()
                            if let p = act.realizedPnl {
                                Text(String(format: "%+.2f", p))
                                    .font(.caption.bold().monospacedDigit()).foregroundColor(MimiTheme.pnlColor(p))
                            }
                        }
                        Text("\(act.tradeDate) \(act.tradeTime) @ \(String(format: "%.2f", act.price)) · 手续费 \(String(format: "%.2f", act.fees)) · \(act.reason)")
                            .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
                    }
                    .padding(10).background(MimiTheme.bgCard).cornerRadius(8)
                }
            }
        } else {
            if let rev = vm.holdingTradeReview {
                VStack(alignment: .leading, spacing: 8) {
                    Text("模拟账户盈亏与复盘统计")
                        .font(.subheadline.bold()).foregroundColor(.white)
                    Divider().background(MimiTheme.border)
                    HStack {
                        Text(String(format: "已实现：%+.2f", rev.realizedPnl))
                            .foregroundColor(MimiTheme.pnlColor(rev.realizedPnl))
                        Spacer()
                        Text(String(format: "未实现：%+.2f", rev.unrealizedPnl))
                            .foregroundColor(MimiTheme.pnlColor(rev.unrealizedPnl))
                        Spacer()
                        Text("盈\(rev.winCount) / 亏\(rev.lossCount)")
                            .foregroundColor(.white)
                    }
                    .font(.caption.bold().monospacedDigit())

                    Text(String(format: "信号持仓均表现：T+1 %+.2f%% | T+3 %+.2f%% | T+5 %+.2f%%",
                                rev.horizon1dAvgPct, rev.horizon3dAvgPct, rev.horizon5dAvgPct))
                        .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)

                    if !rev.topContributors.isEmpty {
                        Divider().background(MimiTheme.border)
                        Text("盈利贡献榜：")
                            .font(.caption2.bold()).foregroundColor(.white)
                        ForEach(rev.topContributors, id: \.code) { c in
                            HStack {
                                Text("\(c.code) \(c.name)").font(.caption2).foregroundColor(.white)
                                Spacer()
                                Text(String(format: "%+.2f 元", c.pnl))
                                    .font(.caption2.bold().monospacedDigit())
                                    .foregroundColor(MimiTheme.pnlColor(c.pnl))
                            }
                        }
                    }
                }
                .cardStyle()
            }

            Text("模拟成交明细（不可删除，严格留痕）")
                .font(.subheadline.bold()).foregroundColor(.white)
            if vm.paperTrades.isEmpty {
                Text("暂无模拟成交记录").font(.caption).foregroundColor(MimiTheme.textMuted).cardStyle()
            } else {
                ForEach(vm.paperTrades.prefix(15)) { tr in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("\(tr.name) \(tr.code) · \(tr.qty)股 [\(tr.status)]")
                                .font(.caption.bold()).foregroundColor(.white)
                            Spacer()
                            if let p = tr.pnl {
                                Text(String(format: "%+.2f", p))
                                    .font(.caption.bold().monospacedDigit()).foregroundColor(MimiTheme.pnlColor(p))
                            }
                        }
                        Text("买理由：\(tr.buyReason.isEmpty ? "量化信号" : tr.buyReason)" + (tr.sellReason.isEmpty ? "" : " | 卖理由：\(tr.sellReason)"))
                            .font(.caption2).foregroundColor(MimiTheme.textMuted)
                    }
                    .padding(10).background(MimiTheme.bgCard).cornerRadius(8)
                }
            }
        }

        if !activeDiagHistory.isEmpty {
            Text(isLiveTab ? "实盘 AI 诊断历史" : "模拟 AI 诊断历史")
                .font(.subheadline.bold()).foregroundColor(.white)
            ForEach(activeDiagHistory.prefix(10)) { d in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("\(d.code) \(d.name) · \(d.tag.rawValue)")
                            .font(.caption.bold()).foregroundColor(MimiTheme.accentBlue)
                        Spacer()
                        Text(String(format: "健康分 %.0f", d.healthScore))
                            .font(.caption2).foregroundColor(.white)
                    }
                    Text("\(d.reason)（\(d.modelName) · \(d.analyzedAt)）")
                        .font(.caption2).foregroundColor(MimiTheme.textMuted)
                }
                .padding(10).background(MimiTheme.bgCard).cornerRadius(8)
            }
        }
    }

    private var addHoldingSheet: some View {
        NavigationStack {
            Form {
                Section("截图离线 OCR / 文本快速识别") {
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        Label("选择持仓截图（本地离线 Vision OCR）", systemImage: "photo.on.rectangle")
                    }
                    .onChange(of: selectedPhoto) { item in
                        Task { await recognizeScreenshot(item) }
                    }
                    if !ocrStatus.isEmpty {
                        Text(ocrStatus).font(.caption).foregroundColor(MimiTheme.accentBlue)
                    }
                    TextField("或粘贴持仓文本（如：000001 成本10.50 300股）", text: $pasteText)
                    Button("解析文本填充") {
                        let parsed = PositionAdvisorService.parseHoldingText(pasteText)
                        if let c = parsed.code { codeInput = c }
                        if let p = parsed.price { priceInput = String(format: "%.2f", p) }
                        if let q = parsed.qty { qtyInput = String(q) }
                    }
                }
                Section("实盘持仓明细（支持历史日期时间）") {
                    StockCodeAutoMatchField(vm: vm, code: $codeInput, name: $nameInput)
                    TextField("买入价格", text: $priceInput).keyboardType(.decimalPad)
                    TextField("买入股数（如 200）", text: $qtyInput).keyboardType(.numberPad)
                    DatePicker("买入日期", selection: $buyDate, in: ...Date(), displayedComponents: .date)
                    DatePicker("买入时间", selection: $buyTime, displayedComponents: .hourAndMinute)
                    TextField("实际手续费（元，默认0）", text: $feesInput).keyboardType(.decimalPad)
                    TextField("买入理由/备注", text: $notesInput)
                }
            }
            .navigationTitle("录入实盘持仓")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { showAddSheet = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认保存") {
                        if let p = Double(priceInput), let q = Int(qtyInput) {
                            let df = DateFormatter()
                            df.dateFormat = "yyyy-MM-dd"
                            df.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
                            let tf = DateFormatter()
                            tf.dateFormat = "HH:mm:ss"
                            tf.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
                            vm.addUserHolding(
                                code: codeInput, name: nameInput, price: p, qty: q,
                                buyDate: df.string(from: buyDate), buyTime: tf.string(from: buyTime),
                                fees: Double(feesInput) ?? 0.0, notes: notesInput
                            )
                            codeInput = ""; nameInput = ""; priceInput = ""; qtyInput = ""; feesInput = "0"; notesInput = ""
                            showAddSheet = false
                            Task { await vm.refreshHoldingQuotes(forceRefresh: true) }
                        }
                    }
                }
            }
        }
    }

    private var liveCapitalSheet: some View {
        NavigationStack {
            Form {
                Section("实盘账户资金设置（可选，不虚构）") {
                    TextField("初始资金（元，留空则不显示总资产）", text: $initCapInput).keyboardType(.decimalPad)
                    TextField("当前可用资金（元，留空则不显示可用）", text: $availCashInput).keyboardType(.decimalPad)
                }
            }
            .navigationTitle("实盘资金配置")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { showCapitalSheet = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        vm.saveLiveCapital(
                            initialCapital: Double(initCapInput),
                            availableCash: Double(availCashInput)
                        )
                        showCapitalSheet = false
                    }
                }
            }
        }
    }

    private func recognizeScreenshot(_ item: PhotosPickerItem?) async {
        guard let item, let data = try? await item.loadTransferable(type: Data.self),
              let uiImage = UIImage(data: data), let cgImage = uiImage.cgImage else {
            ocrStatus = "无法读取图片"
            return
        }
        ocrStatus = "正在离线识别..."
        let req = VNRecognizeTextRequest { request, _ in
            let texts = (request.results as? [VNRecognizedTextObservation])?
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: " ") ?? ""
            DispatchQueue.main.async {
                pasteText = texts
                let parsed = PositionAdvisorService.parseHoldingText(texts)
                if let c = parsed.code { codeInput = c }
                if let p = parsed.price { priceInput = String(format: "%.2f", p) }
                if let q = parsed.qty { qtyInput = String(q) }
                ocrStatus = texts.isEmpty ? "未识别到文字" : "离线识别完成，请核对后保存"
            }
        }
        req.recognitionLanguages = ["zh-Hans", "en-US"]
        req.recognitionLevel = .accurate
        try? VNImageRequestHandler(cgImage: cgImage).perform([req])
    }
}

private struct HoldingRowCard: View {
    let item: UnifiedHoldingItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(item.sourceKind == "paper" ? "模拟" : "实盘")
                    .font(.caption2.bold())
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(MimiTheme.accentBlue.opacity(0.2))
                    .foregroundColor(MimiTheme.accentBlue)
                    .cornerRadius(4)

                Text("\(item.name) \(item.code)")
                    .font(.subheadline.bold()).foregroundColor(.white)
                    .lineLimit(1).minimumScaleFactor(0.85)

                Spacer()

                Text(item.diagnosisTag.rawValue)
                    .font(.caption2.bold())
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background((item.diagnosisTag == .stopLossRisk ? MimiTheme.stockUp : MimiTheme.okGreen).opacity(0.2))
                    .foregroundColor(item.diagnosisTag == .stopLossRisk ? MimiTheme.stockUp : MimiTheme.okGreen)
                    .cornerRadius(5)
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.isDataNormal
                         ? String(format: "现价 %.2f (%+.2f%%) · 成本 %.2f", item.currentPrice, item.pctChg, item.costPrice)
                         : String(format: "现价 -- [%@] · 成本 %.2f", item.dataStatus, item.costPrice))
                        .foregroundColor(.white)
                    Text("持仓 \(item.qty)股 · 可卖 \(item.availQty)股 · 健康分 \(Int(item.health.totalScore))")
                        .foregroundColor(MimiTheme.textMuted)
                }
                .font(.caption2.monospacedDigit())

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "%+.2f (%+.2f%%)", item.floatingPnl, item.floatingPnlPct))
                        .foregroundColor(MimiTheme.pnlColor(item.floatingPnl))
                    Text(String(format: "今日 %+.2f", item.todayPnl))
                        .foregroundColor(MimiTheme.pnlColor(item.todayPnl))
                }
                .font(.caption2.bold().monospacedDigit())
            }

            if let warn = item.riskWarnings.first {
                Text("⚠️ \(warn)")
                    .font(.caption2).foregroundColor(MimiTheme.warnAmber)
            }
        }
        .cardStyle()
    }
}
