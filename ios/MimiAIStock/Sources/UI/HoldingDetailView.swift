import Charts
import SwiftUI

struct HoldingDetailView: View {
    let item: UnifiedHoldingItem
    @ObservedObject var vm: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var showSellConfirm: Bool = false
    @State private var showDeleteConfirm: Bool = false
    @State private var showEditSheet: Bool = false
    @State private var showBatchSheet: Bool = false
    @State private var batchActionType: String = "add"
    @State private var showChart: Bool = true
    @State private var showPrivacySheet: Bool = false
    @State private var privacyPreview: String = ""
    @State private var sellMessage: String = ""

    @State private var editName: String = ""
    @State private var editPrice: String = ""
    @State private var editQty: String = ""
    @State private var editFees: String = ""
    @State private var editSL: String = ""
    @State private var editTP1: String = ""
    @State private var editTP2: String = ""
    @State private var editNotes: String = ""
    @State private var editDate: Date = Date()
    @State private var editTime: Date = Date()

    @State private var batchPrice: String = ""
    @State private var batchQty: String = ""
    @State private var batchFees: String = "0"
    @State private var batchReason: String = ""
    @State private var batchDate: Date = Date()
    @State private var batchTime: Date = Date()

    private var isLive: Bool { item.sourceKind != "paper" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerCard
                positionMetricsCard
                riskLevelsCard
                klineSection
                healthScoreCard
                aiDiagnosisCard
                operationsCard
                recentTradesCard
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("\(item.name) \(item.code)")
        .navigationBarTitleDisplayMode(.inline)
        .alert("确认手动模拟卖出？", isPresented: $showSellConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认卖出 \(item.availQty) 股", role: .destructive) {
                executeManualSell()
            }
        } message: {
            Text("严格执行 A 股 T+1、100 股整数倍、手续费、印花税与 0.1% 滑点规则，绝不自动真实下单。")
        }
        .alert("确认删除实盘持仓？", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认删除", role: .destructive) {
                vm.deleteLiveHolding(holdingId: item.holdingId)
                dismiss()
            }
        } message: {
            Text("股票：\(item.name)（\(item.code)）\n持仓数量：\(item.qty) 股\n\n删除后可随时在实盘列表恢复，不会生成虚假卖出记录。")
        }
        .sheet(isPresented: $showEditSheet) {
            editHoldingSheet
        }
        .sheet(isPresented: $showBatchSheet) {
            batchActionSheet
        }
        .sheet(isPresented: $showPrivacySheet) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 14) {
                    Text("将发送以下脱敏持仓参数至 DeepSeek 官方云端：")
                        .font(.footnote).foregroundColor(MimiTheme.textMuted)
                    ScrollView {
                        Text(privacyPreview)
                            .font(.caption.monospaced()).foregroundColor(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(MimiTheme.bgCard).cornerRadius(10)
                    }
                    HStack(spacing: 12) {
                        Button("取消") { showPrivacySheet = false }
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(MimiTheme.border).foregroundColor(.white).cornerRadius(8)
                        Button("确认诊断") {
                            showPrivacySheet = false
                            Task { await triggerDeepSeekDiagnosis() }
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(8)
                    }
                }
                .padding(16)
                .background(MimiTheme.bgMain.ignoresSafeArea())
                .navigationTitle("DeepSeek 隐私确认")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(item.name) \(item.code)")
                        .font(.title3.bold()).foregroundColor(.white)
                    Text("来源：\(item.dataSource) [\(item.dataStatus)] · \(item.updatedAt)")
                        .font(.caption2)
                        .foregroundColor(item.dataStatus == "实时" ? MimiTheme.okGreen : MimiTheme.warnAmber)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(item.isDataNormal ? String(format: "%.2f 元", item.currentPrice) : "--")
                        .font(.title3.bold().monospacedDigit())
                        .foregroundColor(MimiTheme.pnlColor(item.pctChg))
                    Text(item.isDataNormal ? String(format: "%+.2f%%", item.pctChg) : item.dataStatus)
                        .font(.caption.bold().monospacedDigit())
                        .foregroundColor(MimiTheme.pnlColor(item.pctChg))
                }
            }
            Text("买入时间：\(item.buyDate) \(item.buyTime) · 持有 \(item.holdDays) 天 · 账户：\(isLive ? "实盘账户" : "模拟账户")")
                .font(.caption2).foregroundColor(MimiTheme.textMuted)
        }
        .cardStyle()
    }

    private var positionMetricsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("仓位与盈亏明细")
                .font(.subheadline.bold()).foregroundColor(.white)
            Divider().background(MimiTheme.border)
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("成本均价：\(String(format: "%.3f", item.costPrice))")
                    Text("持仓数量：\(item.qty) 股 · 费用 \(String(format: "%.2f", item.fees))")
                    Text("可卖(T+1)：\(item.availQty) 股 · 冻结：\(item.frozenQty) 股")
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text(String(format: "浮动盈亏：%+.2f", item.floatingPnl))
                        .foregroundColor(MimiTheme.pnlColor(item.floatingPnl))
                    Text(String(format: "盈亏比例：%+.2f%%", item.floatingPnlPct))
                        .foregroundColor(MimiTheme.pnlColor(item.floatingPnlPct))
                    Text(String(format: "今日盈亏：%+.2f", item.todayPnl))
                        .foregroundColor(MimiTheme.pnlColor(item.todayPnl))
                }
            }
            .font(.caption.monospacedDigit()).foregroundColor(.white)
        }
        .cardStyle()
    }

    private var riskLevelsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("风控价格与持有理由")
                .font(.subheadline.bold()).foregroundColor(.white)
            Divider().background(MimiTheme.border)
            HStack {
                Text("止损：\(String(format: "%.2f", item.stopLoss)) (距 \(String(format: "%.1f%%", item.stopLossDistPct)))")
                    .foregroundColor(MimiTheme.stockDown)
                Spacer()
                Text("止盈1：\(String(format: "%.2f", item.takeProfit1)) (距 \(String(format: "%.1f%%", item.takeProfitDistPct)))")
                    .foregroundColor(MimiTheme.stockUp)
            }
            .font(.caption2.monospacedDigit())

            HStack {
                Text("支撑位：\(String(format: "%.2f", item.health.supportLevel))")
                Spacer()
                Text("压力位：\(String(format: "%.2f", item.health.resistanceLevel))")
                Spacer()
                Text("预计风险：¥\(String(format: "%.0f", item.estimatedRiskAmount))")
            }
            .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)

            Text("原始买入理由：\(item.buyReason)")
                .font(.caption2).foregroundColor(.white)
            Text("当前持有理由：\(item.currentReason)")
                .font(.caption2).foregroundColor(MimiTheme.accentBlue)
        }
        .cardStyle()
    }

    @ViewBuilder
    private var klineSection: some View {
        let bars = Array((vm.holdingKlines[item.code] ?? []).suffix(25))
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("近期日K收盘与成交量")
                    .font(.subheadline.bold()).foregroundColor(.white)
                Spacer()
                Button(showChart ? "收起" : "展开") { showChart.toggle() }
                    .font(.caption.bold()).foregroundColor(MimiTheme.accentBlue)
            }
            if showChart {
                if bars.isEmpty {
                    Text("暂无 K 线缓存，点击「刷新现价」将同步拉取近 60 日K线。")
                        .font(.caption2).foregroundColor(MimiTheme.textMuted)
                } else {
                    Chart(bars, id: \.date) { b in
                        LineMark(x: .value("日期", b.date), y: .value("收盘", b.close))
                            .foregroundStyle(MimiTheme.stockUp)
                    }
                    .frame(height: 120)

                    Chart(bars, id: \.date) { b in
                        BarMark(x: .value("日期", b.date), y: .value("成交量", b.volume / 10000.0))
                            .foregroundStyle((b.pctChg ?? 0) >= 0 ? MimiTheme.stockUp : MimiTheme.stockDown)
                    }
                    .frame(height: 70)
                }
            }
        }
        .cardStyle()
    }

    private var healthScoreCard: some View {
        let h = item.health
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("持仓健康评分（0~100）")
                    .font(.subheadline.bold()).foregroundColor(.white)
                Spacer()
                Text(String(format: "%.0f 分", h.totalScore))
                    .font(.headline.bold().monospacedDigit())
                    .foregroundColor(h.totalScore >= 70 ? MimiTheme.okGreen : MimiTheme.warnAmber)
            }
            HStack {
                Text("趋势 \(Int(h.trendScore))/25")
                Spacer()
                Text("量价 \(Int(h.volumePriceScore))/20")
                Spacer()
                Text("板块 \(Int(h.sectorScore))/20")
                Spacer()
                Text("资金 \(Int(h.capitalScore))/15")
                Spacer()
                Text("风险 \(Int(h.riskScore))/20")
            }
            .font(.caption2.monospacedDigit()).foregroundColor(.white)

            if !h.deductReasons.isEmpty {
                Text("扣分项：\(h.deductReasons.joined(separator: "；"))")
                    .font(.caption2).foregroundColor(MimiTheme.warnAmber)
            }
            Text("声明：持仓健康分仅用于评估当前持有状态，不等同于正式选股分，也不代表上涨概率。")
                .font(.caption2).foregroundColor(MimiTheme.textMuted)
        }
        .cardStyle()
    }

    private var aiDiagnosisCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("AI 持仓诊断：\(item.diagnosisTag.rawValue)")
                    .font(.subheadline.bold())
                    .foregroundColor(item.diagnosisTag == .stopLossRisk ? MimiTheme.stockUp : MimiTheme.accentBlue)
                Spacer()
                Button("DeepSeek 诊断") {
                    let rec = UserHoldingRecord(
                        id: item.holdingId, code: item.code, name: item.name,
                        buyPrice: item.costPrice, qty: item.qty, buyDate: item.buyDate,
                        costPrice: item.costPrice, fees: 0, stopLoss: item.stopLoss,
                        takeProfit1: item.takeProfit1, takeProfit2: item.takeProfit2, status: "open", notes: item.buyReason
                    )
                    let diag = PositionAdvisorService.diagnose(holding: rec, currentPrice: item.currentPrice, currentDate: vm.todayString)
                    privacyPreview = DeepSeekService.buildHoldingPromptPreview(holding: rec, currentPrice: item.currentPrice, diag: diag)
                    showPrivacySheet = true
                }
                .font(.caption2.bold())
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(MimiTheme.accentBlue.opacity(0.2)).foregroundColor(MimiTheme.accentBlue).cornerRadius(6)
            }
            Text("诊断理由：\(item.diagnosisReason)")
                .font(.caption).foregroundColor(.white)
            if !item.riskWarnings.isEmpty {
                Text("风险预警：\(item.riskWarnings.joined(separator: "；"))")
                    .font(.caption2).foregroundColor(MimiTheme.warnAmber)
            }
            Text("次日计划：\(item.nextDayPlan)")
                .font(.caption2).foregroundColor(MimiTheme.okGreen)

            if let aiTxt = vm.holdingAIResults[item.holdingId] {
                Text(aiTxt)
                    .font(.caption).foregroundColor(.white)
                    .padding(8).background(MimiTheme.bgElevated).cornerRadius(8)
            }
        }
        .cardStyle()
    }

    private var operationsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(isLive ? "实盘持仓管理（仅手动记录）" : "智能操作（仅手动确认 · 模拟账户）")
                .font(.subheadline.bold()).foregroundColor(.white)
            if isLive {
                HStack(spacing: 8) {
                    Button("加仓买入") {
                        batchActionType = "add"
                        batchPrice = item.isDataNormal ? String(format: "%.2f", item.currentPrice) : String(format: "%.2f", item.costPrice)
                        batchQty = "100"
                        batchFees = "5"
                        batchReason = ""
                        batchDate = Date()
                        batchTime = Date()
                        showBatchSheet = true
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(8)

                    Button("记录卖出 (\(item.availQty)股)") {
                        batchActionType = "sell"
                        batchPrice = item.isDataNormal ? String(format: "%.2f", item.currentPrice) : String(format: "%.2f", item.costPrice)
                        batchQty = "\(item.availQty)"
                        batchFees = "5"
                        batchReason = ""
                        batchDate = Date()
                        batchTime = Date()
                        showBatchSheet = true
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(item.availQty > 0 ? MimiTheme.stockDown : MimiTheme.border)
                    .foregroundColor(item.availQty > 0 ? .black : MimiTheme.textMuted)
                    .cornerRadius(8)
                    .disabled(item.availQty <= 0)

                    Button("编辑") {
                        prepareEditFields()
                        showEditSheet = true
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(MimiTheme.border).foregroundColor(.white).cornerRadius(8)

                    Button("删除") {
                        showDeleteConfirm = true
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(MimiTheme.stockUp.opacity(0.2)).foregroundColor(MimiTheme.stockUp).cornerRadius(8)
                }
            } else {
                HStack(spacing: 10) {
                    Button("模拟卖出 (\(item.availQty)股)") {
                        showSellConfirm = true
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(item.availQty >= 100 ? MimiTheme.stockDown : MimiTheme.border)
                    .foregroundColor(item.availQty >= 100 ? .black : MimiTheme.textMuted)
                    .cornerRadius(8)
                    .disabled(item.availQty < 100)

                    Button("设止损提醒") {
                        vm.addPriceAlert(code: item.code, name: item.name, type: .hitStopLoss, targetPrice: item.stopLoss, note: "持仓详情设置")
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(MimiTheme.border).foregroundColor(.white).cornerRadius(8)

                    NavigationLink {
                        SingleStockAnalysisView(vm: vm, initialCode: item.code)
                    } label: {
                        Text("深度分析")
                            .font(.caption.bold())
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(MimiTheme.accentBlue.opacity(0.25)).foregroundColor(MimiTheme.accentBlue).cornerRadius(8)
                    }
                }
            }
            if !sellMessage.isEmpty {
                Text(sellMessage).font(.caption2).foregroundColor(MimiTheme.accentBlue)
            }
        }
        .cardStyle()
    }

    private var recentTradesCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(isLive ? "该股实盘成交历史" : "该股最近模拟交易记录")
                .font(.subheadline.bold()).foregroundColor(.white)
            if isLive {
                let related = vm.userActions.filter { $0.holdingId == item.holdingId || $0.code == item.code }.prefix(10)
                if related.isEmpty {
                    Text("暂无该股实盘成交记录").font(.caption2).foregroundColor(MimiTheme.textMuted)
                } else {
                    ForEach(Array(related)) { act in
                        Text("\(act.tradeDate) \(act.tradeTime) \(act.actionType == "add" ? "买入" : "卖出") @ \(String(format: "%.2f", act.price)) · \(act.qty)股" + (act.realizedPnl.map { String(format: " (%+.2f)", $0) } ?? ""))
                            .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
                    }
                }
            } else {
                let related = vm.paperTrades.filter { $0.code == item.code }.prefix(5)
                if related.isEmpty {
                    Text("暂无该股模拟成交记录").font(.caption2).foregroundColor(MimiTheme.textMuted)
                } else {
                    ForEach(Array(related)) { tr in
                        Text("\(tr.buyDate) 买 @ \(String(format: "%.2f", tr.buyPrice)) · \(tr.qty)股 [\(tr.status)]")
                            .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
                    }
                }
            }
        }
        .cardStyle()
    }

    private var editHoldingSheet: some View {
        NavigationStack {
            Form {
                Section("修改实盘持仓") {
                    TextField("股票名称", text: $editName)
                    TextField("成本均价", text: $editPrice).keyboardType(.decimalPad)
                    TextField("持仓数量", text: $editQty).keyboardType(.numberPad)
                    DatePicker("买入日期", selection: $editDate, in: ...Date(), displayedComponents: .date)
                    DatePicker("买入时间", selection: $editTime, displayedComponents: .hourAndMinute)
                    TextField("手续费（元）", text: $editFees).keyboardType(.decimalPad)
                    TextField("止损价", text: $editSL).keyboardType(.decimalPad)
                    TextField("第一止盈价", text: $editTP1).keyboardType(.decimalPad)
                    TextField("第二止盈价", text: $editTP2).keyboardType(.decimalPad)
                    TextField("备注", text: $editNotes)
                }
            }
            .navigationTitle("编辑 \(item.code)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { showEditSheet = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if let p = Double(editPrice), let q = Int(editQty) {
                            let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"; df.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
                            let tf = DateFormatter(); tf.dateFormat = "HH:mm:ss"; tf.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
                            vm.updateLiveHolding(
                                holdingId: item.holdingId, name: editName, buyPrice: p, qty: q,
                                buyDate: df.string(from: editDate), buyTime: tf.string(from: editTime),
                                fees: Double(editFees) ?? 0.0,
                                stopLoss: Double(editSL) ?? item.stopLoss,
                                takeProfit1: Double(editTP1) ?? item.takeProfit1,
                                takeProfit2: Double(editTP2) ?? item.takeProfit2,
                                notes: editNotes
                            )
                            sellMessage = vm.liveActionMessage
                            showEditSheet = false
                        }
                    }
                }
            }
        }
    }

    private var batchActionSheet: some View {
        NavigationStack {
            Form {
                Section(batchActionType == "add" ? "记录实盘加仓买入" : "记录实盘卖出成交") {
                    TextField("成交价格", text: $batchPrice).keyboardType(.decimalPad)
                    TextField("成交股数", text: $batchQty).keyboardType(.numberPad)
                    DatePicker("成交日期", selection: $batchDate, in: ...Date(), displayedComponents: .date)
                    DatePicker("成交时间", selection: $batchTime, displayedComponents: .hourAndMinute)
                    TextField("手续费（元）", text: $batchFees).keyboardType(.decimalPad)
                    TextField("备注/理由", text: $batchReason)
                }
            }
            .navigationTitle(batchActionType == "add" ? "加仓 \(item.name)" : "卖出 \(item.name)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { showBatchSheet = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认记录") {
                        if let p = Double(batchPrice), let q = Int(batchQty) {
                            let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"; df.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
                            let tf = DateFormatter(); tf.dateFormat = "HH:mm:ss"; tf.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
                            vm.recordHoldingAction(
                                holdingId: item.holdingId, actionType: batchActionType,
                                price: p, qty: q,
                                tradeDate: df.string(from: batchDate), tradeTime: tf.string(from: batchTime),
                                fees: Double(batchFees) ?? 0.0, reason: batchReason
                            )
                            sellMessage = vm.liveActionMessage
                            showBatchSheet = false
                        }
                    }
                }
            }
        }
    }

    private func prepareEditFields() {
        editName = item.name
        editPrice = String(format: "%.3f", item.costPrice)
        editQty = "\(item.qty)"
        editFees = String(format: "%.2f", item.fees)
        editSL = String(format: "%.2f", item.stopLoss)
        editTP1 = String(format: "%.2f", item.takeProfit1)
        editTP2 = String(format: "%.2f", item.takeProfit2)
        editNotes = item.buyReason
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"; df.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        editDate = df.date(from: item.buyDate) ?? Date()
        let tf = DateFormatter(); tf.dateFormat = "HH:mm:ss"; tf.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        editTime = tf.date(from: item.buyTime) ?? Date()
    }

    private func executeManualSell() {
        if item.sourceKind == "paper" {
            vm.submitPaperSell(code: item.code, price: item.currentPrice)
            sellMessage = vm.paperActionMessage
        } else {
            vm.recordHoldingAction(holdingId: item.holdingId, actionType: "sell", price: item.currentPrice, qty: item.availQty)
            sellMessage = "已记录个人持仓卖出 \(item.availQty) 股 @ \(String(format: "%.2f", item.currentPrice))"
        }
    }

    private func triggerDeepSeekDiagnosis() async {
        let rec = UserHoldingRecord(
            id: item.holdingId, code: item.code, name: item.name,
            buyPrice: item.costPrice, qty: item.qty, buyDate: item.buyDate,
            costPrice: item.costPrice, fees: 0, stopLoss: item.stopLoss,
            takeProfit1: item.takeProfit1, takeProfit2: item.takeProfit2, status: "open", notes: item.buyReason
        )
        let diag = PositionAdvisorService.diagnose(holding: rec, currentPrice: item.currentPrice, currentDate: vm.todayString)
        await vm.diagnoseHoldingWithDeepSeek(holding: rec, currentPrice: item.currentPrice, diag: diag)
        vm.saveUnifiedDiagnosis(item, modelName: vm.deepSeekConfig.model)
    }
}
