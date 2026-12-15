import SwiftUI

struct LowLurkView: View {
    @ObservedObject var vm: AppViewModel
    @State private var selectedStage: LowLurkStage? = nil
    @State private var showArchived: Bool = false
    @State private var historyTarget: LowLurkItem? = nil
    @State private var manualAITarget: LowLurkItem? = nil

    var body: some View {
        let baseList = showArchived ? vm.lowLurkArchivedItems : vm.lowLurkItems
        let displayed = baseList.filter { selectedStage == nil || $0.stage == selectedStage! }

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // 顶部状态与扫描控制
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("低位潜伏策略（独立0~100分 · 不覆盖原量化分）")
                                    .font(.subheadline.bold())
                                    .foregroundColor(.white)
                                Text(vm.lowLurkStatusText)
                                    .font(.caption2)
                                    .foregroundColor(vm.isRunningDualScan ? MimiTheme.accentBlue : MimiTheme.textMuted)
                            }
                            Spacer()
                            Button {
                                Task { await vm.runDualStrategyRefresh(force: true) }
                            } label: {
                                if vm.isRunningDualScan {
                                    ProgressView().scaleEffect(0.85)
                                } else {
                                    Label("扫描更新", systemImage: "arrow.clockwise")
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 10).padding(.vertical, 6)
                                        .background(MimiTheme.accentBlue)
                                        .foregroundColor(.white)
                                        .cornerRadius(8)
                                }
                            }
                            .disabled(vm.isRunningDualScan)
                        }
                        if !vm.dualRefreshSummaryText.isEmpty {
                            Text(vm.dualRefreshSummaryText)
                                .font(.caption2)
                                .foregroundColor(MimiTheme.okGreen)
                        }
                        Text("注：App 后台关闭后全天候扫描需云端定时任务（当前未接入云端定时，仅支持冷启动/回前台自动检查与手动扫描；绝不自动调用大模型）。")
                            .font(.system(size: 10))
                            .foregroundColor(MimiTheme.textMuted)
                    }
                    .cardStyle()

                    // 阶段分类筛选 + 历史档案切换
                    HStack {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                stageChip("全部(\(baseList.count))", selected: selectedStage == nil) {
                                    selectedStage = nil
                                }
                                ForEach(LowLurkStage.allCases) { stg in
                                    let cnt = baseList.filter { $0.stage == stg }.count
                                    stageChip("\(stg.rawValue)(\(cnt))", selected: selectedStage == stg) {
                                        selectedStage = stg
                                    }
                                }
                            }
                        }
                        Button(showArchived ? "看有效池" : "档案(\(vm.lowLurkArchivedItems.count))") {
                            showArchived.toggle()
                            selectedStage = nil
                        }
                        .font(.caption2.bold())
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(showArchived ? MimiTheme.warnAmber.opacity(0.25) : MimiTheme.bgCard)
                        .foregroundColor(showArchived ? MimiTheme.warnAmber : MimiTheme.textMuted)
                        .cornerRadius(6)
                    }

                    if displayed.isEmpty {
                        Text(showArchived ? "历史档案为空。" : "当前低位潜伏观察池暂无股票，点击右上角「扫描更新」执行全市场低位启动扫描。")
                            .font(.caption)
                            .foregroundColor(MimiTheme.textMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .cardStyle()
                    } else {
                        ForEach(displayed) { item in
                            lowLurkCard(item)
                        }
                    }
                }
                .padding(16)
            }
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle("低位潜伏")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { vm.reloadLowLurkAndTHSFromDB() }
            .sheet(item: $historyTarget) { item in
                LowLurkHistorySheet(item: item, entries: vm.lowLurkHistory(code: item.code))
            }
            .sheet(item: $manualAITarget) { item in
                ManualModelPickerSheet(
                    title: "低位潜伏手动 AI 研究：\(item.code) \(item.name)",
                    vm: vm,
                    onConfirm: { models in
                        _ = await vm.runManualJointResearch(
                            code: item.code, name: item.name,
                            topic: "低位潜伏启动与催化深度分析",
                            selectedModels: models, forceRefresh: true
                        )
                    }
                )
            }
        }
    }

    private func lowLurkCard(_ item: LowLurkItem) -> some View {
        let isDual = vm.dualStrategyHitCodes.contains(item.code)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("\(item.code) \(item.name)")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                        if isDual {
                            Text("双策略命中")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(MimiTheme.stockUp.opacity(0.25))
                                .foregroundColor(MimiTheme.stockUp)
                                .cornerRadius(4)
                        }
                    }
                    Text("首次发现：\(item.firstFoundDate) @ ¥\(String(format: "%.2f", item.firstFoundPrice)) · 跟踪 \(item.trackingDays) 天")
                        .font(.system(size: 10))
                        .foregroundColor(MimiTheme.textMuted)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "¥%.2f (%+.2f%%)", item.latestPrice, item.latestPctChg))
                        .font(.caption.bold().monospacedDigit())
                        .foregroundColor(MimiTheme.pnlColor(item.latestPctChg))
                    Text(String(format: "潜伏 %.1f分 · %@", item.lurkScore, item.stage.rawValue))
                        .font(.caption2.bold())
                        .foregroundColor(stageColor(item.stage))
                }
            }

            // 相对位置与量价均线
            VStack(alignment: .leading, spacing: 3) {
                Text("历史相对位置：60日 \(item.relPos60.map { String(format: "%.1f%%", $0) } ?? "--") · 120日 \(item.relPos120.map { String(format: "%.1f%%", $0) } ?? "--") · 250日 \(item.relPos250.map { String(format: "%.1f%%", $0) } ?? "--")")
                    .font(.caption2.monospacedDigit()).foregroundColor(.white)
                Text("入选理由：\(item.reasons.joined(separator: "、"))")
                    .font(.caption2).foregroundColor(MimiTheme.accentBlue)
                Text("量价均线：\(item.volMaNote)")
                    .font(.caption2).foregroundColor(MimiTheme.textMuted)
                Text("板块资金：\(item.sectorFundNote)")
                    .font(.caption2).foregroundColor(MimiTheme.textMuted)
                Text(String(format: "支撑 %.2f · 压力 %.2f · 潜伏区间 %@ · 突破区间 %@", item.supportPrice, item.resistancePrice, item.entryLurkZone, item.entryBreakoutZone))
                    .font(.caption2.monospacedDigit()).foregroundColor(.white)
                Text(String(format: "止损 %.2f · 目标 %.2f/%.2f · 盈亏比 %.1f:1 · 建议 %d股", item.stopLoss, item.tp1, item.tp2, item.rewardRisk, item.suggestedQty))
                    .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.okGreen)
                Text("下一观察：\(item.nextSignal)")
                    .font(.caption2.bold()).foregroundColor(MimiTheme.warnAmber)
                Text("风险提示：\(item.riskHint)")
                    .font(.caption2).foregroundColor(MimiTheme.textMuted)
            }
            .padding(8)
            .background(MimiTheme.bgMain)
            .cornerRadius(8)

            HStack(spacing: 10) {
                Button("跟踪日志") {
                    historyTarget = item
                }
                .font(.caption2.bold())
                .foregroundColor(MimiTheme.accentBlue)

                Button("手动AI研究") {
                    manualAITarget = item
                }
                .font(.caption2.bold())
                .foregroundColor(.white)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(MimiTheme.accentBlue)
                .cornerRadius(6)

                Spacer()

                if item.status == "active" {
                    Button("移入档案") {
                        vm.archiveLowLurkStock(code: item.code, reason: "用户手动移入历史档案")
                    }
                    .font(.caption2)
                    .foregroundColor(MimiTheme.warnAmber)
                } else {
                    Button("恢复观察") {
                        vm.restoreLowLurkStock(code: item.code)
                    }
                    .font(.caption2.bold())
                    .foregroundColor(MimiTheme.okGreen)
                }
            }
        }
        .cardStyle()
    }

    private func stageColor(_ s: LowLurkStage) -> Color {
        switch s {
        case .launchConfirmed: return MimiTheme.stockUp
        case .launchWarning: return MimiTheme.warnAmber
        case .structureImproving: return MimiTheme.okGreen
        case .invalidated: return MimiTheme.textMuted
        default: return MimiTheme.accentBlue
        }
    }

    private func stageChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.bold())
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(selected ? MimiTheme.accentBlue : MimiTheme.bgCard)
                .foregroundColor(selected ? .white : MimiTheme.textMuted)
                .cornerRadius(7)
        }
    }
}

private struct LowLurkHistorySheet: View {
    let item: LowLurkItem
    let entries: [LowLurkHistoryEntry]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if entries.isEmpty {
                    Text("暂无历史跟踪日志").foregroundColor(MimiTheme.textMuted)
                } else {
                    ForEach(entries) { e in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(e.tradeDate).font(.caption.bold())
                                Spacer()
                                Text(String(format: "¥%.2f (%+.2f%%) · %.1f分", e.price, e.pctChg, e.lurkScore))
                                    .font(.caption.monospacedDigit())
                            }
                            Text("阶段：\(e.stage.rawValue) · 较首次回撤 \(String(format: "%.1f%%", e.drawdownFromFirstPct)) · \(e.note)")
                                .font(.caption2)
                                .foregroundColor(MimiTheme.textMuted)
                        }
                    }
                }
            }
            .navigationTitle("\(item.code) \(item.name) 跟踪日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
    }
}
