import PhotosUI
import SwiftUI
import Vision

struct MyHoldingsView: View {
    @ObservedObject var vm: AppViewModel
    @State private var subTab: Int = 0
    @State private var showAddSheet = false
    @State private var codeInput = ""
    @State private var nameInput = ""
    @State private var priceInput = ""
    @State private var qtyInput = ""
    @State private var notesInput = ""
    @State private var pasteText = ""
    @State private var selectedPhoto: PhotosPickerItem? = nil
    @State private var ocrStatus = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("持仓视图", selection: $subTab) {
                    Text("持仓与强弱榜").tag(0)
                    Text("交易历史与复盘").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(MimiTheme.bgCard)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        headerControlCard
                        if let ov = vm.holdingAccountOverview {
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
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle("我的持仓")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                await vm.refreshHoldingQuotes(forceRefresh: false)
            }
            .sheet(isPresented: $showAddSheet) {
                addHoldingSheet
            }
        }
    }

    private var headerControlCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("AI 智能持仓管理中心")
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

                Button { showAddSheet = true } label: {
                    Label("录入", systemImage: "plus")
                        .font(.caption.bold())
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(8)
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
                Text("账户总览")
                    .font(.subheadline.bold()).foregroundColor(.white)
                Spacer()
                Text("仓位 \(String(format: "%.1f%%", ov.positionRatioPct)) · 盈\(ov.winningCount)/亏\(ov.losingCount)")
                    .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
            }
            Divider().background(MimiTheme.border)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("总资产").font(.caption2).foregroundColor(MimiTheme.textMuted)
                    Text(String(format: "¥%.2f", ov.totalAssets)).font(.headline.bold().monospacedDigit()).foregroundColor(.white)
                }
                Spacer()
                VStack(alignment: .center, spacing: 2) {
                    Text("今日盈亏").font(.caption2).foregroundColor(MimiTheme.textMuted)
                    Text(String(format: "%+.2f", ov.todayPnl)).font(.subheadline.bold().monospacedDigit()).foregroundColor(MimiTheme.pnlColor(ov.todayPnl))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("总收益率").font(.caption2).foregroundColor(MimiTheme.textMuted)
                    Text(String(format: "%+.2f%%", ov.totalReturnPct)).font(.headline.bold().monospacedDigit()).foregroundColor(MimiTheme.pnlColor(ov.totalReturnPct))
                }
            }
            HStack {
                Text(String(format: "市值 %.0f", ov.marketValue))
                Spacer()
                Text(String(format: "可用 %.0f", ov.availableCash))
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
        if vm.unifiedHoldings.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("当前空仓")
                    .font(.subheadline.bold()).foregroundColor(MimiTheme.warnAmber)
                Text("暂无模拟或个人持仓记录。您可在「AI选股」查看 ≥80 分正式精选，或点击右上角「录入」添加个人持仓。")
                    .font(.caption).foregroundColor(MimiTheme.textMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
        } else {
            // 排行榜排序切换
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

            ForEach(vm.unifiedHoldings) { item in
                NavigationLink {
                    HoldingDetailView(item: item, vm: vm)
                } label: {
                    HoldingRowCard(item: item)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var tradeReviewSection: some View {
        if let rev = vm.holdingTradeReview {
            VStack(alignment: .leading, spacing: 8) {
                Text("盈亏与复盘统计")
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

        Text("成交明细（含买卖理由）")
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

        if !vm.holdingDiagnosisHistory.isEmpty {
            Text("历史持仓诊断记录")
                .font(.subheadline.bold()).foregroundColor(.white)
            ForEach(vm.holdingDiagnosisHistory.prefix(10)) { d in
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
                Section("持仓明细确认") {
                    TextField("6位股票代码（如 000001）", text: $codeInput).keyboardType(.numberPad)
                    TextField("股票名称（可选）", text: $nameInput)
                    TextField("买入/成本价", text: $priceInput).keyboardType(.decimalPad)
                    TextField("持仓股数（如 200）", text: $qtyInput).keyboardType(.numberPad)
                    TextField("买入理由/备注", text: $notesInput)
                }
            }
            .navigationTitle("录入个人持仓")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { showAddSheet = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认保存") {
                        if let p = Double(priceInput), let q = Int(qtyInput) {
                            vm.addUserHolding(code: codeInput, name: nameInput, price: p, qty: q, notes: notesInput)
                            showAddSheet = false
                            Task { await vm.refreshHoldingQuotes(forceRefresh: true) }
                        }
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
