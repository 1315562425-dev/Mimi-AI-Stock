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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 顶部说明与操作按钮
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("我的持仓顾问（实盘记录）")
                                .font(.headline)
                                .foregroundColor(.white)
                            Spacer()
                            Button {
                                showAddSheet = true
                            } label: {
                                Label("录入持仓", systemImage: "plus.circle.fill")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(MimiTheme.accentBlue)
                                    .foregroundColor(.black)
                                    .cornerRadius(8)
                            }
                        }
                        Text("本页面仅记录您手动录入或截图识别确认的个人持仓，与历史选股信号、模拟账户严格隔离，绝不连接真实券商。")
                            .font(.caption2)
                            .foregroundColor(MimiTheme.textMuted)
                    }
                    .padding(16)
                    .background(MimiTheme.bgCard)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(MimiTheme.border, lineWidth: 1))
                    .cornerRadius(12)

                    if vm.userHoldings.isEmpty {
                        Text("暂无个人持仓记录，点击右上角「录入持仓」或通过截图离线识别录入。")
                            .font(.footnote)
                            .foregroundColor(MimiTheme.textMuted)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(MimiTheme.bgCard)
                            .cornerRadius(12)
                    } else {
                        ForEach(vm.userHoldings) { h in
                            let diag = PositionAdvisorService.diagnose(holding: h, currentPrice: h.costPrice, currentDate: vm.todayString)
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("\(h.code) \(h.name)")
                                        .font(.headline)
                                        .foregroundColor(.white)
                                    Spacer()
                                    Text(diag.actionLabel)
                                        .font(.caption.bold())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(MimiTheme.accentBlue.opacity(0.2))
                                        .foregroundColor(MimiTheme.accentBlue)
                                        .cornerRadius(5)
                                }
                                HStack {
                                    Text("成本 \(String(format: "%.2f", h.costPrice)) · \(h.qty)股")
                                    Spacer()
                                    Text("建仓 \(h.buyDate)")
                                }
                                .font(.caption.monospacedDigit())
                                .foregroundColor(.white)

                                Text("止损 \(String(format: "%.2f", h.stopLoss)) | 止盈1 \(String(format: "%.2f", h.takeProfit1)) | 止盈2 \(String(format: "%.2f", h.takeProfit2))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundColor(MimiTheme.textMuted)

                                Text("顾问建议：\(diag.conclusion)")
                                    .font(.caption)
                                    .foregroundColor(MimiTheme.okGreen)

                                HStack(spacing: 10) {
                                    Button("止盈卖出全部") {
                                        vm.recordHoldingAction(holdingId: h.id, actionType: "take_profit", price: h.takeProfit1, qty: h.qty)
                                    }
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 8).padding(.vertical, 5)
                                    .background(MimiTheme.stockUp.opacity(0.2)).foregroundColor(MimiTheme.stockUp).cornerRadius(6)

                                    Button("止损清仓") {
                                        vm.recordHoldingAction(holdingId: h.id, actionType: "stop_loss", price: h.stopLoss, qty: h.qty)
                                    }
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 8).padding(.vertical, 5)
                                    .background(MimiTheme.stockDown.opacity(0.2)).foregroundColor(MimiTheme.stockDown).cornerRadius(6)
                                }
                            }
                            .padding(14)
                            .background(MimiTheme.bgCard)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(MimiTheme.border, lineWidth: 1))
                            .cornerRadius(12)
                        }
                    }

                    if !vm.userActions.isEmpty {
                        Text("最近个人操作流水")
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
            .sheet(isPresented: $showAddSheet) {
                addHoldingSheet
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
