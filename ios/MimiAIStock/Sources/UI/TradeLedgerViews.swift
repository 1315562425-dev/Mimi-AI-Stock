import Charts
import SwiftUI

// MARK: - 1. 微信式左滑删除成交记录列表（支持模拟与实盘双账户独立使用）

struct TradeRecordsSwipeListView: View {
    @ObservedObject var vm: AppViewModel
    let accountType: TradeAccountType

    @State private var sideFilter: Int = 0 // 0=全部, 1=买入, 2=卖出
    @State private var pnlFilter: Int = 0  // 0=全部, 1=盈利, 2=亏损
    @State private var searchText: String = ""
    @State private var dateFilter: String = ""
    @State private var pendingDelete: TradeLedgerRecord? = nil
    @State private var selectedRecord: TradeLedgerRecord? = nil

    private var outcome: AccountReplayOutcome? {
        accountType == .paper ? vm.paperLedgerOutcome : vm.liveLedgerOutcome
    }

    private var lastDeleted: TradeLedgerRecord? {
        accountType == .paper ? vm.lastDeletedPaperRecord : vm.lastDeletedLiveRecord
    }

    private var filteredRecords: [TradeLedgerRecord] {
        let base = outcome?.records ?? []
        return base.filter { rec in
            if sideFilter == 1 && rec.side != .buy { return false }
            if sideFilter == 2 && rec.side != .sell { return false }
            if pnlFilter == 1 && !(rec.side == .sell && rec.realizedPnl > 0) { return false }
            if pnlFilter == 2 && !(rec.side == .sell && rec.realizedPnl <= 0) { return false }
            if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                let q = searchText.trimmingCharacters(in: .whitespaces).uppercased()
                if !rec.code.uppercased().contains(q) && !rec.name.uppercased().contains(q) { return false }
            }
            if !dateFilter.trimmingCharacters(in: .whitespaces).isEmpty {
                if !rec.tradeDate.contains(dateFilter.trimmingCharacters(in: .whitespaces)) { return false }
            }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 账户隔离标识栏
            HStack {
                Text(accountType.badgeDescription)
                    .font(.caption2.bold())
                    .foregroundColor(accountType == .paper ? MimiTheme.accentBlue : MimiTheme.warnAmber)
                Spacer()
                Text("\(filteredRecords.count) 笔")
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(MimiTheme.textMuted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(MimiTheme.bgCard)

            // 筛选栏
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    TextField("代码/名称", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    TextField("日期(如2026-12)", text: $dateFilter)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                }
                HStack(spacing: 8) {
                    Picker("方向", selection: $sideFilter) {
                        Text("全部").tag(0)
                        Text("买入").tag(1)
                        Text("卖出").tag(2)
                    }
                    .pickerStyle(.segmented)

                    Picker("盈亏", selection: $pnlFilter) {
                        Text("不限").tag(0)
                        Text("盈利").tag(1)
                        Text("亏损").tag(2)
                    }
                    .pickerStyle(.segmented)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(MimiTheme.bgMain)

            if let del = lastDeleted {
                HStack {
                    Text("已删除 \(del.name)(\(del.code)) \(del.side.displayName)记录")
                        .font(.caption2)
                        .foregroundColor(.white)
                    Spacer()
                    Button("撤销删除") {
                        vm.restoreLedgerTrade(del)
                    }
                    .font(.caption2.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(MimiTheme.accentBlue)
                    .foregroundColor(.white)
                    .cornerRadius(6)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(MimiTheme.warnAmber.opacity(0.22))
            }

            if !vm.ledgerErrorMessage.isEmpty {
                Text(vm.ledgerErrorMessage)
                    .font(.caption2.bold())
                    .foregroundColor(MimiTheme.stockUp)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(MimiTheme.stockUp.opacity(0.12))
            }

            if filteredRecords.isEmpty {
                Spacer()
                Text("暂无符合条件的成交记录\n（提示：在记录上向左滑动可弹出红色「删除」操作）")
                    .font(.caption)
                    .foregroundColor(MimiTheme.textMuted)
                    .multilineTextAlignment(.center)
                    .padding()
                Spacer()
            } else {
                List {
                    ForEach(filteredRecords) { rec in
                        Button {
                            selectedRecord = rec
                        } label: {
                            tradeRowView(rec)
                        }
                        .listRowBackground(MimiTheme.bgCard)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDelete = rec
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                            .tint(MimiTheme.stockUp)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(MimiTheme.bgMain)
            }
        }
        .background(MimiTheme.bgMain)
        .confirmationDialog(
            "确认删除该笔成交记录？",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("确认删除并重算账户", role: .destructive) {
                if let target = pendingDelete {
                    vm.softDeleteLedgerTrade(target)
                    pendingDelete = nil
                }
            }
            Button("取消", role: .cancel) {
                pendingDelete = nil
            }
        } message: {
            if let t = pendingDelete {
                let extra = t.accountType == .live ? "\n注意：实盘记录删除仅影响本软件内部账本，不代表券商真实成交被撤销。" : ""
                Text("\(t.accountType.displayName) · \(t.name)(\(t.code))\n\(t.side.displayName) \(t.qty)股 @ \(String(format: "%.2f", t.price))（\(t.tradeDate)）\n删除后将重新计算持仓、现金、成本与盈亏。\(extra)")
            }
        }
        .sheet(item: $selectedRecord) { rec in
            TradeRecordDetailAndReviewSheet(vm: vm, record: rec)
        }
    }

    private func tradeRowView(_ rec: TradeLedgerRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(rec.side.displayName)
                    .font(.caption2.bold())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background((rec.side == .buy ? MimiTheme.stockUp : MimiTheme.okGreen).opacity(0.2))
                    .foregroundColor(rec.side == .buy ? MimiTheme.stockUp : MimiTheme.okGreen)
                    .cornerRadius(4)
                Text("\(rec.name) \(rec.code)")
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                Spacer()
                Text("\(rec.tradeDate) \(String(rec.tradeTime.prefix(5)))")
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(MimiTheme.textMuted)
            }
            HStack {
                Text(String(format: "成交 %.2f × %d股 = ¥%.2f", rec.price, rec.qty, rec.amount))
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.white)
                Spacer()
                Text(String(format: "费 ¥%.2f", rec.totalFees))
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(MimiTheme.textMuted)
            }
            HStack {
                if !rec.reason.isEmpty {
                    Text("理由：\(rec.reason)")
                        .font(.caption2)
                        .foregroundColor(MimiTheme.textMuted)
                        .lineLimit(1)
                }
                Spacer()
                if rec.side == .sell {
                    Text(String(format: "实现盈亏 %+.2f (%+.2f%%)", rec.realizedPnl, rec.realizedPnlPct))
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundColor(MimiTheme.pnlColor(rec.realizedPnl))
                }
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 2. 成交详情 + 编辑 + 交易复盘弹窗

struct TradeRecordDetailAndReviewSheet: View {
    @ObservedObject var vm: AppViewModel
    let record: TradeLedgerRecord
    @Environment(\.dismiss) private var dismiss

    @State private var isEditing = false
    @State private var priceStr: String
    @State private var qtyStr: String
    @State private var dateStr: String
    @State private var timeStr: String
    @State private var reasonStr: String
    @State private var notesStr: String
    @State private var aiOpinion: String
    @State private var actualTrend: String
    @State private var followedPlan: Bool
    @State private var violatedSL: Bool
    @State private var matchedStrategy: Bool
    @State private var reviewNotes: String

    init(vm: AppViewModel, record: TradeLedgerRecord) {
        self.vm = vm
        self.record = record
        _priceStr = State(initialValue: String(format: "%.2f", record.price))
        _qtyStr = State(initialValue: "\(record.qty)")
        _dateStr = State(initialValue: record.tradeDate)
        _timeStr = State(initialValue: record.tradeTime)
        _reasonStr = State(initialValue: record.reason)
        _notesStr = State(initialValue: record.notes)
        _aiOpinion = State(initialValue: record.reviewAIOpinion)
        _actualTrend = State(initialValue: record.reviewActualTrend)
        _followedPlan = State(initialValue: record.reviewFollowedPlan)
        _violatedSL = State(initialValue: record.reviewViolatedSL)
        _matchedStrategy = State(initialValue: record.reviewMatchedStrategy)
        _reviewNotes = State(initialValue: record.reviewNotes)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("\(record.accountType.displayName) · 成交明细") {
                    LabeledContent("股票", value: "\(record.name) (\(record.code))")
                    LabeledContent("方向", value: record.side.displayName)
                    if isEditing {
                        TextField("日期 yyyy-MM-dd", text: $dateStr)
                        TextField("时间 HH:mm:ss", text: $timeStr)
                        TextField("价格", text: $priceStr).keyboardType(.decimalPad)
                        TextField("数量（100整数倍）", text: $qtyStr).keyboardType(.numberPad)
                        TextField("交易理由", text: $reasonStr)
                        TextField("交易备注", text: $notesStr)
                    } else {
                        LabeledContent("日期时间", value: "\(record.tradeDate) \(record.tradeTime)")
                        LabeledContent("成交价/数量", value: String(format: "%.2f × %d股", record.price, record.qty))
                        LabeledContent("成交金额", value: String(format: "¥%.2f", record.amount))
                        LabeledContent("费用明细", value: String(format: "佣金%.2f + 印花税%.2f + 其他%.2f = ¥%.2f", record.commission, record.stampTax, record.otherFees, record.totalFees))
                        if record.side == .sell {
                            LabeledContent("实现盈亏", value: String(format: "%+.2f (%+.2f%%)", record.realizedPnl, record.realizedPnlPct))
                        }
                        if !record.reason.isEmpty { LabeledContent("交易理由", value: record.reason) }
                        if !record.notes.isEmpty { LabeledContent("备注", value: record.notes) }
                        if !record.linkedSignalId.isEmpty { LabeledContent("关联AI信号", value: record.linkedSignalId) }
                        if !record.linkedSafeBuyId.isEmpty { LabeledContent("关联安心买", value: record.linkedSafeBuyId) }
                    }
                }

                Section("交易复盘") {
                    TextField("买入时AI判断是什么？", text: $aiOpinion)
                    TextField("实际走势如何？", text: $actualTrend)
                    Toggle("是否按照原计划执行", isOn: $followedPlan)
                    Toggle("是否违反止损纪律", isOn: $violatedSL)
                    Toggle("交易最终是否符合策略", isOn: $matchedStrategy)
                    TextField("复盘总结备注", text: $reviewNotes, axis: .vertical)
                        .lineLimit(2...5)
                }

                if !vm.ledgerErrorMessage.isEmpty {
                    Section {
                        Text(vm.ledgerErrorMessage)
                            .font(.caption)
                            .foregroundColor(MimiTheme.stockUp)
                    }
                }

                Section {
                    Button("保存修改与复盘并重算账户") {
                        let p = Double(priceStr) ?? record.price
                        let q = Int(qtyStr) ?? record.qty
                        let updated = TradeLedgerRecord(
                            id: record.id, accountType: record.accountType,
                            code: record.code, name: record.name, side: record.side,
                            tradeDate: dateStr, tradeTime: timeStr, price: p, qty: q,
                            amount: p * Double(q), commission: record.commission,
                            stampTax: record.stampTax, otherFees: record.otherFees,
                            totalFees: record.totalFees, realizedPnl: record.realizedPnl,
                            realizedPnlPct: record.realizedPnlPct, reason: reasonStr, notes: notesStr,
                            linkedSignalId: record.linkedSignalId, linkedSafeBuyId: record.linkedSafeBuyId,
                            stopLoss: record.stopLoss, takeProfit: record.takeProfit,
                            reviewAIOpinion: aiOpinion, reviewActualTrend: actualTrend,
                            reviewFollowedPlan: followedPlan, reviewViolatedSL: violatedSL,
                            reviewMatchedStrategy: matchedStrategy, reviewNotes: reviewNotes,
                            isDeleted: record.isDeleted, deletedAt: record.deletedAt,
                            createdAt: record.createdAt, updatedAt: record.updatedAt
                        )
                        if vm.updateLedgerTrade(updated) {
                            dismiss()
                        }
                    }
                    .foregroundColor(MimiTheme.accentBlue)
                }
            }
            .navigationTitle("成交详情与复盘")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(isEditing ? "完成编辑" : "编辑记录") { isEditing.toggle() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 3. 买入委托弹窗（支持选股信号/安心买关联与历史日期补录）

struct LedgerBuySheet: View {
    @ObservedObject var vm: AppViewModel
    let accountType: TradeAccountType
    @Environment(\.dismiss) private var dismiss

    @State private var code = ""
    @State private var name = ""
    @State private var priceStr = ""
    @State private var qty = 100
    @State private var tradeDate = Date()
    @State private var tradeTime = Date()
    @State private var reason = ""
    @State private var notes = ""
    @State private var linkedSignal = ""
    @State private var linkedSafeBuy = ""
    @State private var stopLossStr = ""
    @State private var takeProfitStr = ""

    private var estimatedAmount: Double {
        (Double(priceStr) ?? 0) * Double(qty)
    }

    private var estimatedFee: Double {
        let decAmt = Decimal(string: String(format: "%.2f", estimatedAmount)) ?? 0
        return NSDecimalNumber(decimal: TradeLedgerService.calculateFees(side: .buy, amount: decAmt).total).doubleValue
    }

    var body: some View {
        NavigationStack {
            Form {
                if !vm.watchlist.isEmpty {
                    Section("快捷关联咪咪AI选股 / 安心买入") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(vm.watchlist.prefix(6)) { item in
                                    Button("\(item.code) \(item.name)") {
                                        code = item.code
                                        name = item.name
                                        priceStr = String(format: "%.2f", item.price)
                                        stopLossStr = String(format: "%.2f", item.evaluation.stopLoss)
                                        takeProfitStr = String(format: "%.2f", item.evaluation.takeProfit)
                                        linkedSignal = "\(item.code) 评分\(String(format: "%.0f", item.score))"
                                        if let sb = vm.safeBuyAssessments.first(where: { $0.code == item.code }) {
                                            linkedSafeBuy = "安心买 \(sb.rating)级(\(sb.buyMode))"
                                        }
                                        reason = item.reasons
                                    }
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 8).padding(.vertical, 5)
                                    .background(MimiTheme.accentBlue.opacity(0.2))
                                    .foregroundColor(MimiTheme.accentBlue)
                                    .cornerRadius(6)
                                }
                            }
                        }
                    }
                }

                Section("\(accountType.displayName) · 买入信息") {
                    TextField("股票代码（如 600519）", text: $code)
                    TextField("股票名称", text: $name)
                    TextField("买入价格", text: $priceStr).keyboardType(.decimalPad)
                    Stepper("买入数量：\(qty) 股", value: $qty, in: 100...1_000_000, step: 100)
                    DatePicker("买入日期（支持历史补录）", selection: $tradeDate, displayedComponents: .date)
                    DatePicker("买入时间", selection: $tradeTime, displayedComponents: .hourAndMinute)
                }

                Section("费用与风控") {
                    LabeledContent("预计成交金额", value: String(format: "¥%.2f", estimatedAmount))
                    LabeledContent("预计佣金与规费", value: String(format: "¥%.2f", estimatedFee))
                    TextField("止损价格（选填）", text: $stopLossStr).keyboardType(.decimalPad)
                    TextField("止盈目标（选填）", text: $takeProfitStr).keyboardType(.decimalPad)
                }

                Section("买入理由与关联") {
                    TextField("买入理由", text: $reason)
                    TextField("关联AI选股信号", text: $linkedSignal)
                    TextField("关联安心买入报告", text: $linkedSafeBuy)
                    TextField("交易备注", text: $notes)
                }

                if !vm.ledgerErrorMessage.isEmpty {
                    Section {
                        Text(vm.ledgerErrorMessage).font(.caption).foregroundColor(MimiTheme.stockUp)
                    }
                }

                Section {
                    Button("确认\(accountType.displayName)买入") {
                        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
                        let tf = DateFormatter(); tf.dateFormat = "HH:mm:ss"
                        let p = Double(priceStr) ?? 0
                        let sl = Double(stopLossStr) ?? 0
                        let tp = Double(takeProfitStr) ?? 0
                        if vm.addLedgerTrade(
                            accountType: accountType, code: code, name: name, side: .buy,
                            tradeDate: df.string(from: tradeDate), tradeTime: tf.string(from: tradeTime),
                            price: p, qty: qty, reason: reason, notes: notes,
                            linkedSignalId: linkedSignal, linkedSafeBuyId: linkedSafeBuy,
                            stopLoss: sl, takeProfit: tp
                        ) {
                            dismiss()
                        }
                    }
                    .foregroundColor(MimiTheme.stockUp)
                }
            }
            .navigationTitle("\(accountType.displayName)买入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 4. 卖出委托弹窗（含T+1可卖提示、全部卖出、部分卖出与历史卖出）

struct LedgerSellSheet: View {
    @ObservedObject var vm: AppViewModel
    let accountType: TradeAccountType
    @Environment(\.dismiss) private var dismiss

    @State private var selectedCode: String = ""
    @State private var priceStr: String = ""
    @State private var qty: Int = 100
    @State private var tradeDate = Date()
    @State private var tradeTime = Date()
    @State private var reason: String = "止盈"
    @State private var notes: String = ""

    private let reasonPresets = ["止盈", "止损", "策略失效", "分批减仓", "手动卖出"]

    private var positions: [LedgerPosition] {
        (accountType == .paper ? vm.paperLedgerOutcome?.positions : vm.liveLedgerOutcome?.positions) ?? []
    }

    private var currentPos: LedgerPosition? {
        positions.first { $0.code == selectedCode } ?? positions.first
    }

    private var estimatedAmount: Double {
        (Double(priceStr) ?? 0) * Double(qty)
    }

    private var estimatedFee: Double {
        let decAmt = Decimal(string: String(format: "%.2f", estimatedAmount)) ?? 0
        return NSDecimalNumber(decimal: TradeLedgerService.calculateFees(side: .sell, amount: decAmt).total).doubleValue
    }

    private var estimatedPnl: Double {
        guard let pos = currentPos else { return 0 }
        return (estimatedAmount - estimatedFee) - (pos.costPrice * Double(qty))
    }

    var body: some View {
        NavigationStack {
            Form {
                if positions.isEmpty {
                    Text("当前无持仓可卖").foregroundColor(MimiTheme.textMuted)
                } else {
                    Section("选择持仓") {
                        Picker("持仓股票", selection: $selectedCode) {
                            ForEach(positions) { p in
                                Text("\(p.name)(\(p.code)) · 持\(p.qty)/可卖\(p.availQty)").tag(p.code)
                            }
                        }
                        if let pos = currentPos {
                            LabeledContent("当前持仓数量", value: "\(pos.qty) 股")
                            LabeledContent("T+1 可卖数量", value: "\(pos.availQty) 股")
                            LabeledContent("持仓成本", value: String(format: "%.2f", pos.costPrice))
                        }
                    }

                    Section("卖出委托") {
                        TextField("卖出价格", text: $priceStr).keyboardType(.decimalPad)
                        HStack {
                            Stepper("卖出数量：\(qty) 股", value: $qty, in: 100...max(100, currentPos?.qty ?? 100), step: 100)
                            if let pos = currentPos, pos.availQty >= 100 {
                                Button("全部卖出") { qty = pos.availQty }
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(MimiTheme.okGreen.opacity(0.2))
                                    .foregroundColor(MimiTheme.okGreen)
                                    .cornerRadius(6)
                            }
                        }
                        DatePicker("卖出日期（支持历史日期）", selection: $tradeDate, displayedComponents: .date)
                        DatePicker("卖出时间", selection: $tradeTime, displayedComponents: .hourAndMinute)
                    }

                    Section("预计费用与实现盈亏") {
                        LabeledContent("预计卖出金额", value: String(format: "¥%.2f", estimatedAmount))
                        LabeledContent("预计手续费+印花税", value: String(format: "¥%.2f", estimatedFee))
                        LabeledContent("预计实现盈亏", value: String(format: "%+.2f", estimatedPnl))
                    }

                    Section("卖出原因与备注") {
                        Picker("卖出原因", selection: $reason) {
                            ForEach(reasonPresets, id: \.self) { r in Text(r).tag(r) }
                        }
                        TextField("自定义补充理由/备注", text: $notes)
                    }

                    if !vm.ledgerErrorMessage.isEmpty {
                        Section {
                            Text(vm.ledgerErrorMessage).font(.caption).foregroundColor(MimiTheme.stockUp)
                        }
                    }

                    Section {
                        Button("确认\(accountType.displayName)卖出") {
                            guard let pos = currentPos else { return }
                            let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
                            let tf = DateFormatter(); tf.dateFormat = "HH:mm:ss"
                            let p = Double(priceStr) ?? pos.lastPrice
                            if vm.addLedgerTrade(
                                accountType: accountType, code: pos.code, name: pos.name, side: .sell,
                                tradeDate: df.string(from: tradeDate), tradeTime: tf.string(from: tradeTime),
                                price: p, qty: qty, reason: reason, notes: notes
                            ) {
                                dismiss()
                            }
                        }
                        .foregroundColor(MimiTheme.okGreen)
                    }
                }
            }
            .navigationTitle("\(accountType.displayName)卖出")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if let first = positions.first {
                    selectedCode = first.code
                    priceStr = String(format: "%.2f", first.lastPrice)
                    qty = max(100, first.availQty > 0 ? first.availQty : first.qty)
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 5. 交易统计与收益曲线

struct TradeStatisticsAndCurveView: View {
    let outcome: AccountReplayOutcome?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let st = outcome?.statistics {
                if !st.dailyCurve.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("资产与累计收益曲线")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                        Chart(st.dailyCurve) { pt in
                            LineMark(
                                x: .value("日期", pt.date),
                                y: .value("累计收益率%", pt.cumReturnPct)
                            )
                            .foregroundStyle(MimiTheme.accentBlue)
                        }
                        .frame(height: 150)
                    }
                    .cardStyle()
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("核心交易统计")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        statCell("买入 / 卖出次数", "\(st.buyCount) / \(st.sellCount)")
                        statCell("盈利交易比例", String(format: "%.1f%%", st.winTradeRatioPct))
                        statCell("平均盈利金额", String(format: "¥%.2f", st.avgWinAmount))
                        statCell("平均亏损金额", String(format: "¥%.2f", st.avgLossAmount))
                        statCell("最大单笔盈利", String(format: "¥%.2f", st.maxSingleWin))
                        statCell("最大单笔亏损", String(format: "¥%.2f", st.maxSingleLoss))
                        statCell("平均持仓天数", String(format: "%.1f 天", st.avgHoldDays))
                        statCell("盈亏比 / 最大回撤", String(format: "%.2f / %.2f%%", st.profitFactor, st.maxDrawdownPct))
                        statCell("最大连胜 / 连亏", "\(st.maxWinStreak) / \(st.maxLossStreak)")
                    }
                }
                .cardStyle()

                if !st.monthlyReturns.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("月度收益统计")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                        ForEach(st.monthlyReturns) { m in
                            HStack {
                                Text(m.month).font(.caption).foregroundColor(.white)
                                Spacer()
                                Text("\(m.tradeCount)笔(胜\(m.winCount))")
                                    .font(.caption2).foregroundColor(MimiTheme.textMuted)
                                Text(String(format: "%+.2f", m.realizedPnl))
                                    .font(.caption.bold().monospacedDigit())
                                    .foregroundColor(MimiTheme.pnlColor(m.realizedPnl))
                            }
                        }
                    }
                    .cardStyle()
                }

                if !st.perStockStats.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("个股盈亏统计")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                        ForEach(st.perStockStats) { p in
                            HStack {
                                Text("\(p.name) \(p.code)").font(.caption).foregroundColor(.white)
                                Spacer()
                                Text("买\(p.buyCount)/卖\(p.sellCount)")
                                    .font(.caption2).foregroundColor(MimiTheme.textMuted)
                                Text(String(format: "%+.2f", p.realizedPnl))
                                    .font(.caption.bold().monospacedDigit())
                                    .foregroundColor(MimiTheme.pnlColor(p.realizedPnl))
                            }
                        }
                    }
                    .cardStyle()
                }
            } else {
                Text("暂无交易统计数据").font(.caption).foregroundColor(MimiTheme.textMuted).cardStyle()
            }
        }
    }

    private func statCell(_ title: String, _ val: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundColor(MimiTheme.textMuted)
            Text(val).font(.caption.bold().monospacedDigit()).foregroundColor(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(MimiTheme.bgMain)
        .cornerRadius(8)
    }
}
