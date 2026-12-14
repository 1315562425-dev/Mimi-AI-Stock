import SwiftUI

// MARK: - 1. 统一垃圾桶（支持实盘/模拟筛选、类型筛选、单条/批量恢复、单条/批量彻底删除、一键清空）

struct UnifiedTrashView: View {
    @ObservedObject var vm: AppViewModel
    @State private var accountFilter: Int = 0 // 0=全部, 1=实盘, 2=模拟
    @State private var kindFilter: TrashItemKind? = nil
    @State private var selectedIds: Set<String> = []
    @State private var isSelecting: Bool = false
    @State private var pendingHardDelete: UnifiedTrashItem? = nil
    @State private var showBatchHardDeleteConfirm = false
    @State private var showEmptyConfirm = false

    private var filteredItems: [UnifiedTrashItem] {
        vm.unifiedTrashItems.filter { item in
            if accountFilter == 1 && item.accountType != .live { return false }
            if accountFilter == 2 && item.accountType != .paper { return false }
            if let kf = kindFilter, item.kind != kf { return false }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Picker("账户分类", selection: $accountFilter) {
                    Text("全部").tag(0)
                    Text("实盘").tag(1)
                    Text("模拟").tag(2)
                }
                .pickerStyle(.segmented)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        kindChip("全部类型", kind: nil)
                        ForEach(TrashItemKind.allCases) { k in
                            kindChip(k.rawValue, kind: k)
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(MimiTheme.bgCard)

            if !vm.ledgerActionMessage.isEmpty {
                Text(vm.ledgerActionMessage)
                    .font(.caption2)
                    .foregroundColor(MimiTheme.accentBlue)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(MimiTheme.bgMain)
            }

            if filteredItems.isEmpty {
                Spacer()
                Text("垃圾桶为空\n软删除的持仓、成交记录与复盘会集中保存在这里")
                    .font(.caption)
                    .foregroundColor(MimiTheme.textMuted)
                    .multilineTextAlignment(.center)
                    .padding()
                Spacer()
            } else {
                List {
                    ForEach(filteredItems) { item in
                        HStack(spacing: 10) {
                            if isSelecting {
                                Image(systemName: selectedIds.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(selectedIds.contains(item.id) ? MimiTheme.accentBlue : MimiTheme.textMuted)
                                    .onTapGesture {
                                        if selectedIds.contains(item.id) { selectedIds.remove(item.id) }
                                        else { selectedIds.insert(item.id) }
                                    }
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(item.accountType.displayName)
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 5).padding(.vertical, 2)
                                        .background((item.accountType == .live ? MimiTheme.warnAmber : MimiTheme.accentBlue).opacity(0.2))
                                        .foregroundColor(item.accountType == .live ? MimiTheme.warnAmber : MimiTheme.accentBlue)
                                        .cornerRadius(4)
                                    Text(item.kind.rawValue)
                                        .font(.caption2.bold())
                                        .foregroundColor(MimiTheme.textMuted)
                                    Text("\(item.name) \(item.code)")
                                        .font(.subheadline.bold())
                                        .foregroundColor(.white)
                                    Spacer()
                                }
                                Text(item.summary)
                                    .font(.caption2)
                                    .foregroundColor(.white)
                                Text("删除时间：\(item.deletedAt.isEmpty ? "未知" : item.deletedAt)")
                                    .font(.caption2)
                                    .foregroundColor(MimiTheme.textMuted)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if isSelecting {
                                if selectedIds.contains(item.id) { selectedIds.remove(item.id) }
                                else { selectedIds.insert(item.id) }
                            }
                        }
                        .listRowBackground(MimiTheme.bgCard)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingHardDelete = item
                            } label: {
                                Label("彻底删除", systemImage: "trash.slash")
                            }
                            .tint(MimiTheme.stockUp)

                            Button {
                                vm.restoreTrashItem(item)
                            } label: {
                                Label("恢复", systemImage: "arrow.uturn.backward")
                            }
                            .tint(MimiTheme.okGreen)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(MimiTheme.bgMain)

                if isSelecting && !selectedIds.isEmpty {
                    HStack(spacing: 12) {
                        Button("批量恢复(\(selectedIds.count))") {
                            let targets = filteredItems.filter { selectedIds.contains($0.id) }
                            vm.batchRestoreTrashItems(targets)
                            selectedIds.removeAll()
                            isSelecting = false
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(MimiTheme.okGreen).foregroundColor(.white).cornerRadius(8)

                        Spacer()

                        Button("批量彻底删除(\(selectedIds.count))") {
                            showBatchHardDeleteConfirm = true
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(MimiTheme.stockUp).foregroundColor(.white).cornerRadius(8)
                    }
                    .padding()
                    .background(MimiTheme.bgCard)
                }
            }
        }
        .background(MimiTheme.bgMain)
        .navigationTitle("统一垃圾桶")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { vm.refreshTradeLedgers() }
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button(isSelecting ? "完成" : "多选") {
                    isSelecting.toggle()
                    if !isSelecting { selectedIds.removeAll() }
                }
                if !filteredItems.isEmpty {
                    Button("清空", role: .destructive) {
                        showEmptyConfirm = true
                    }
                    .foregroundColor(MimiTheme.stockUp)
                }
            }
        }
        .confirmationDialog(
            "彻底删除该条记录？",
            isPresented: Binding(get: { pendingHardDelete != nil }, set: { if !$0 { pendingHardDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("彻底删除（不可恢复）", role: .destructive) {
                if let t = pendingHardDelete {
                    vm.hardDeleteTrashItem(t)
                    pendingHardDelete = nil
                }
            }
            Button("取消", role: .cancel) { pendingHardDelete = nil }
        } message: {
            Text("彻底删除后将从数据库永久移除，无法恢复。")
        }
        .confirmationDialog("确认批量彻底删除选中记录？", isPresented: $showBatchHardDeleteConfirm, titleVisibility: .visible) {
            Button("确认永久删除(\(selectedIds.count)条)", role: .destructive) {
                let targets = filteredItems.filter { selectedIds.contains($0.id) }
                vm.batchHardDeleteTrashItems(targets)
                selectedIds.removeAll()
                isSelecting = false
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("确认清空当前垃圾桶？", isPresented: $showEmptyConfirm, titleVisibility: .visible) {
            Button("清空垃圾桶（不可恢复）", role: .destructive) {
                let af: TradeAccountType? = accountFilter == 1 ? .live : (accountFilter == 2 ? .paper : nil)
                vm.emptyUnifiedTrash(accountFilter: af)
                selectedIds.removeAll()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func kindChip(_ title: String, kind: TrashItemKind?) -> some View {
        Button {
            kindFilter = kind
        } label: {
            Text(title)
                .font(.caption2.bold())
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(kindFilter == kind ? MimiTheme.accentBlue : MimiTheme.bgMain)
                .foregroundColor(kindFilter == kind ? .white : MimiTheme.textMuted)
                .cornerRadius(12)
        }
    }
}

// MARK: - 2. 复制实盘持仓到模拟账户弹窗

struct CopyLiveToPaperSheet: View {
    @ObservedObject var vm: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedCodes: Set<String> = []
    @State private var customQty: [String: Int] = [:]
    @State private var customCost: [String: String] = [:]
    @State private var conflictMode: CopyConflictMode = .onlyNew
    @State private var capitalMode: CopyCapitalMode = .keepExisting

    private var liveSourceHoldings: [(code: String, name: String, qty: Int, cost: Double, sl: Double, tp: Double)] {
        var map: [String: (code: String, name: String, qty: Int, cost: Double, sl: Double, tp: Double)] = [:]
        for p in vm.liveLedgerOutcome?.positions ?? [] {
            map[p.code] = (p.code, p.name, p.qty, p.costPrice, p.stopLoss, p.takeProfit)
        }
        for h in vm.userHoldings where map[h.code] == nil {
            map[h.code] = (h.code, h.name, h.qty, h.costPrice, h.stopLoss, h.takeProfit1)
        }
        return map.values.sorted { $0.code < $1.code }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("同步选项（仅导入为模拟期初库存，不影响实盘）") {
                    Picker("冲突处理", selection: $conflictMode) {
                        ForEach(CopyConflictMode.allCases) { m in Text(m.rawValue).tag(m) }
                    }
                    Picker("初始资金处理", selection: $capitalMode) {
                        ForEach(CopyCapitalMode.allCases) { m in Text(m.rawValue).tag(m) }
                    }
                }

                Section("选择要复制的实盘持仓") {
                    if liveSourceHoldings.isEmpty {
                        Text("当前无实盘持仓可复制").foregroundColor(MimiTheme.textMuted)
                    } else {
                        Button("全选 / 取消全选") {
                            if selectedCodes.count == liveSourceHoldings.count {
                                selectedCodes.removeAll()
                            } else {
                                selectedCodes = Set(liveSourceHoldings.map { $0.code })
                            }
                        }
                        .font(.caption.bold())
                        .foregroundColor(MimiTheme.accentBlue)

                        ForEach(liveSourceHoldings, id: \.code) { h in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Image(systemName: selectedCodes.contains(h.code) ? "checkmark.circle.fill" : "circle")
                                        .foregroundColor(selectedCodes.contains(h.code) ? MimiTheme.accentBlue : MimiTheme.textMuted)
                                    Text("\(h.name) (\(h.code))")
                                        .font(.subheadline.bold())
                                    Spacer()
                                    Text("实盘 \(h.qty)股 · 成本 \(String(format: "%.2f", h.cost))")
                                        .font(.caption2)
                                        .foregroundColor(MimiTheme.textMuted)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if selectedCodes.contains(h.code) { selectedCodes.remove(h.code) }
                                    else { selectedCodes.insert(h.code) }
                                }

                                if selectedCodes.contains(h.code) {
                                    HStack {
                                        Stepper("数量：\(customQty[h.code] ?? h.qty)股",
                                                value: Binding(
                                                    get: { customQty[h.code] ?? h.qty },
                                                    set: { customQty[h.code] = $0 }
                                                ),
                                                in: 100...1_000_000, step: 100)
                                    }
                                    .font(.caption2)
                                    HStack {
                                        Text("复制成本：").font(.caption2)
                                        TextField("成本价", text: Binding(
                                            get: { customCost[h.code] ?? String(format: "%.2f", h.cost) },
                                            set: { customCost[h.code] = $0 }
                                        ))
                                        .keyboardType(.decimalPad)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.caption2)
                                    }
                                }
                            }
                        }
                    }
                }

                Section {
                    Button("确认复制到模拟账户（期初持仓）") {
                        let reqs = liveSourceHoldings
                            .filter { selectedCodes.contains($0.code) }
                            .map { h in
                                CopyHoldingRequest(
                                    code: h.code,
                                    name: h.name,
                                    qty: customQty[h.code] ?? h.qty,
                                    costPrice: Double(customCost[h.code] ?? "") ?? h.cost,
                                    entryDate: vm.todayString,
                                    stopLoss: h.sl,
                                    takeProfit: h.tp
                                )
                            }
                        vm.copyLiveHoldingsToPaper(items: reqs, conflictMode: conflictMode, capitalMode: capitalMode)
                        dismiss()
                    }
                    .disabled(selectedCodes.isEmpty)
                    .foregroundColor(MimiTheme.accentBlue)
                }
            }
            .navigationTitle("复制实盘持仓到模拟")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                selectedCodes = Set(liveSourceHoldings.map { $0.code })
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}
