import PhotosUI
import SwiftUI
import Vision

struct MyHoldingsView: View {
    @ObservedObject var vm: AppViewModel
    @State private var showAddSheet = false
    @State private var codeInput = ""
    @State private var nameInput = ""
    @State private var priceInput = ""
    @State private var qtyInput = ""
    @State private var notesInput = ""
    @State private var pasteText = ""
    @State private var selectedPhoto: PhotosPickerItem? = nil
    @State private var ocrStatus = ""

    // 隐私预览确认弹窗状态（DeepSeek 持仓诊断必须用户主动触发且确认发送内容）
    @State private var pendingDiagHolding: UserHoldingRecord? = nil
    @State private var pendingDiagPreview: String = ""
    @State private var pendingDiagLocal: HoldingDiagnosis? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 顶部说明与录入按钮
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("我的持仓")
                                .font(.headline)
                                .foregroundColor(.white)
                            Spacer()
                            Button {
                                Task { await vm.refreshHoldingQuotes(forceRefresh: true) }
                            } label: {
                                if vm.isRefreshingHoldings {
                                    ProgressView().scaleEffect(0.75)
                                } else {
                                    Label("刷新现价", systemImage: "arrow.clockwise")
                                        .font(.caption.bold())
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(MimiTheme.border)
                                        .foregroundColor(.white)
                                        .cornerRadius(8)
                                }
                            }
                            .disabled(vm.isRefreshingHoldings)

                            Button {
                                showAddSheet = true
                            } label: {
                                Label("录入持仓", systemImage: "plus")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(MimiTheme.accentBlue)
                                    .foregroundColor(.white)
                                    .cornerRadius(8)
                            }
                        }
                        Text(vm.holdingQuoteStatusText)
                            .font(.caption2)
                            .foregroundColor(vm.holdingQuoteStatusText.contains("失败") ? MimiTheme.warnAmber : MimiTheme.accentBlue)
                        Text("采用不复权最新快照核算真实盈亏；DeepSeek 诊断仅在您确认后发送脱敏参数。")
                            .font(.caption2)
                            .foregroundColor(MimiTheme.textMuted)
                    }
                    .cardStyle()

                    if vm.holdingSmartReports.isEmpty {
                        Text("暂无持仓记录，点击右上角「录入持仓」或通过截图离线识别录入。")
                            .font(.footnote)
                            .foregroundColor(MimiTheme.textMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .cardStyle()
                    } else {
                        ForEach(vm.holdingSmartReports) { rep in
                            let h = rep.holding
                            let diag = rep.localDiagnosis
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("\(h.name) \(h.code)")
                                        .font(.headline)
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                    Spacer()
                                    Text(rep.status.rawValue)
                                        .font(.caption.bold())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(MimiTheme.accentBlue.opacity(0.2))
                                        .foregroundColor(MimiTheme.accentBlue)
                                        .cornerRadius(6)
                                }

                                // 数量、可卖、成本、现价、盈亏、今日盈亏、行情质量
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("持仓 \(h.qty)股 · 可卖 \(rep.availQty)股 · \(rep.holdDays)天")
                                        Text(rep.dataStatus == "待刷新" || rep.dataStatus == "缺失"
                                             ? "成本 \(String(format: "%.2f", h.costPrice)) · 现价 --"
                                             : "成本 \(String(format: "%.2f", h.costPrice)) · 现价 \(String(format: "%.2f", rep.currentPrice))")
                                        Text("行情：\(rep.dataSource) [\(rep.dataStatus)] · \(rep.updatedAt)")
                                            .foregroundColor(rep.dataStatus == "实时" ? MimiTheme.okGreen : MimiTheme.warnAmber)
                                    }
                                    .font(.caption2.monospacedDigit())
                                    .foregroundColor(MimiTheme.textMuted)

                                    Spacer()

                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text(String(format: "浮盈 %+.2f (%+.2f%%)", rep.floatingPnl, rep.floatingPnlPct))
                                            .foregroundColor(MimiTheme.pnlColor(rep.floatingPnl))
                                        Text(String(format: "今日 %+.2f (%+.2f%%)", rep.todayPnl, rep.todayPnlPct))
                                            .foregroundColor(MimiTheme.pnlColor(rep.todayPnl))
                                        Text(String(format: "距止损 %.1f%% · 距止盈 %.1f%%", rep.stopLossDistPct, rep.takeProfitDistPct))
                                            .foregroundColor(MimiTheme.textMuted)
                                    }
                                    .font(.caption2.bold().monospacedDigit())
                                }

                                // 止损止盈与次日操作计划
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text("止损：\(String(format: "%.2f", h.stopLoss))")
                                            .foregroundColor(MimiTheme.stockDown)
                                        Spacer()
                                        Text("止盈1：\(String(format: "%.2f", h.takeProfit1))")
                                            .foregroundColor(MimiTheme.stockUp)
                                        Spacer()
                                        Text("止盈2：\(String(format: "%.2f", h.takeProfit2))")
                                            .foregroundColor(MimiTheme.stockUp)
                                    }
                                    .font(.caption.monospacedDigit())

                                    Text("持仓诊断：\(diag.conclusion)")
                                        .font(.caption)
                                        .foregroundColor(MimiTheme.okGreen)
                                    Text("次日计划：\(rep.nextDayPlan)")
                                        .font(.caption2)
                                        .foregroundColor(MimiTheme.textMuted)
                                }
                                .padding(10)
                                .background(MimiTheme.bgMain)
                                .cornerRadius(8)

                                if let aiTxt = vm.holdingAIResults[h.id] {
                                    Text(aiTxt)
                                        .font(.caption)
                                        .foregroundColor(.white)
                                        .padding(10)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(MimiTheme.bgElevated)
                                        .cornerRadius(8)
                                }

                                HStack(spacing: 8) {
                                    Button {
                                        pendingDiagHolding = h
                                        pendingDiagLocal = diag
                                        pendingDiagPreview = DeepSeekService.buildHoldingPromptPreview(holding: h, currentPrice: rep.currentPrice, diag: diag)
                                    } label: {
                                        if vm.analyzingCodes.contains(h.code) {
                                            ProgressView().scaleEffect(0.75)
                                        } else {
                                            Label("DeepSeek 诊断", systemImage: "sparkles")
                                        }
                                    }
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(MimiTheme.accentBlue.opacity(0.2))
                                    .foregroundColor(MimiTheme.accentBlue)
                                    .cornerRadius(6)
                                    .disabled(vm.analyzingCodes.contains(h.code))

                                    Button("设止损提醒") {
                                        vm.addPriceAlert(code: h.code, name: h.name, type: .hitStopLoss, targetPrice: h.stopLoss, note: "持仓止损监控")
                                    }
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 8).padding(.vertical, 6)
                                    .background(MimiTheme.border)
                                    .foregroundColor(.white)
                                    .cornerRadius(6)

                                    Spacer()

                                    Button("止盈") {
                                        vm.recordHoldingAction(holdingId: h.id, actionType: "take_profit", price: h.takeProfit1, qty: h.qty)
                                    }
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 8).padding(.vertical, 6)
                                    .background(MimiTheme.stockUp.opacity(0.2)).foregroundColor(MimiTheme.stockUp).cornerRadius(6)

                                    Button("止损") {
                                        vm.recordHoldingAction(holdingId: h.id, actionType: "stop_loss", price: h.stopLoss, qty: h.qty)
                                    }
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 8).padding(.vertical, 6)
                                    .background(MimiTheme.stockDown.opacity(0.2)).foregroundColor(MimiTheme.stockDown).cornerRadius(6)
                                }
                            }
                            .cardStyle()
                        }
                    }

                    if !vm.userActions.isEmpty {
                        Text("最近个人操作记录")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                        ForEach(vm.userActions.prefix(15)) { act in
                            HStack {
                                Text("\(act.tradeDate) \(act.code) [\(act.actionType)]")
                                    .font(.caption)
                                    .foregroundColor(.white)
                                Spacer()
                                Text("\(act.qty)股 @ \(String(format: "%.2f", act.price))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(MimiTheme.textMuted)
                            }
                            .padding(10)
                            .background(MimiTheme.bgCard)
                            .cornerRadius(8)
                        }
                    }
                }
                .padding(16)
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
            .sheet(item: $pendingDiagHolding) { holding in
                DeepSeekPrivacyConfirmSheet(
                    title: "确认发送至 DeepSeek 官方云端",
                    previewText: pendingDiagPreview,
                    onCancel: { pendingDiagHolding = nil },
                    onConfirm: {
                        let localDiag = pendingDiagLocal ?? PositionAdvisorService.diagnose(holding: holding, currentPrice: holding.costPrice, currentDate: vm.todayString)
                        pendingDiagHolding = nil
                        Task {
                            await vm.diagnoseHoldingWithDeepSeek(holding: holding, currentPrice: holding.costPrice, diag: localDiag)
                        }
                    }
                )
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
                    TextField("6位股票代码（如 000001）", text: $codeInput)
                        .keyboardType(.numberPad)
                    TextField("股票名称（可选）", text: $nameInput)
                    TextField("买入/成本价", text: $priceInput)
                        .keyboardType(.decimalPad)
                    TextField("持仓股数（如 200）", text: $qtyInput)
                        .keyboardType(.numberPad)
                    TextField("备注", text: $notesInput)
                }
            }
            .navigationTitle("录入个人持仓")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showAddSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认保存") {
                        if let p = Double(priceInput), let q = Int(qtyInput) {
                            vm.addUserHolding(code: codeInput, name: nameInput, price: p, qty: q, notes: notesInput)
                            showAddSheet = false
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

private struct DeepSeekPrivacyConfirmSheet: View {
    let title: String
    let previewText: String
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("调用 DeepSeek 持仓诊断时，仅将以下必要脱敏行情与仓位参数发送至 DeepSeek 官方云端（api.deepseek.com）：")
                    .font(.footnote)
                    .foregroundColor(MimiTheme.textMuted)

                ScrollView {
                    Text(previewText)
                        .font(.caption.monospaced())
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(MimiTheme.bgCard)
                        .cornerRadius(10)
                }

                HStack(spacing: 12) {
                    Button("取消", action: onCancel)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(MimiTheme.border)
                        .foregroundColor(.white)
                        .cornerRadius(8)

                    Button("确认发送诊断", action: onConfirm)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(MimiTheme.accentBlue)
                        .foregroundColor(.white)
                        .cornerRadius(8)
                }
            }
            .padding(16)
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
