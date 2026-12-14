import SwiftUI

struct WatchlistCenterView: View {
    @ObservedObject var vm: AppViewModel
    @State private var searchText: String = ""
    @State private var selectedCategory: WatchlistCategory? = nil
    @State private var sortMode: WatchlistSortMode = .addedDesc
    @State private var addCodeInput: String = ""
    @State private var manualAITarget: WatchlistCenterItem? = nil

    var body: some View {
        let items = vm.watchlistCenter?.filter(
            query: searchText,
            category: selectedCategory,
            sortBy: sortMode
        ) ?? vm.watchlistCenterItems

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // 顶部：唯一「刷新分类」按钮 + 刷新结果摘要
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自选股自动分类")
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                            Text("仅执行行情获取与量化分类，绝不自动调用任何大模型")
                                .font(.caption2)
                                .foregroundColor(MimiTheme.textMuted)
                        }
                        Spacer()
                        Button {
                            Task { await vm.refreshWatchlistClassification() }
                        } label: {
                            if vm.isRefreshingWatchlist {
                                ProgressView().scaleEffect(0.85)
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                            } else {
                                Label("刷新分类", systemImage: "arrow.clockwise")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(MimiTheme.accentBlue)
                                    .foregroundColor(.white)
                                    .cornerRadius(8)
                            }
                        }
                        .disabled(vm.isRefreshingWatchlist)
                    }

                    if let sum = vm.watchlistRefreshSummary {
                        Divider().background(MimiTheme.border)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("最近刷新：\(sum.refreshedAt) · 来源：\(sum.dataSource) · \(sum.isDataExpired ? "数据已过期" : "数据有效")")
                                .font(.caption2)
                                .foregroundColor(sum.isDataExpired ? MimiTheme.warnAmber : MimiTheme.okGreen)
                            Text("成功 \(sum.successCount) 只 · 失败 \(sum.failCount) 只 · 分类变化 \(sum.changedCount) 只")
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.white)
                            if !sum.failReasons.isEmpty {
                                Text("失败原因：\(sum.failReasons.joined(separator: "；"))")
                                    .font(.caption2)
                                    .foregroundColor(MimiTheme.stockUp)
                            }
                        }
                    }
                }
                .cardStyle()

                // 搜索与快捷添加
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("搜索自选（代码/名称）", text: $searchText)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                        Picker("排序", selection: $sortMode) {
                            ForEach(WatchlistSortMode.allCases) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                    HStack(spacing: 8) {
                        TextField("输入代码加入自选（如 600519）", text: $addCodeInput)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                        Button("加入自选") {
                            let c = addCodeInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !c.isEmpty else { return }
                            vm.addStockToWatchlist(code: c, name: "", source: "自选股页面")
                            addCodeInput = ""
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(MimiTheme.accentBlue)
                        .foregroundColor(.white)
                        .cornerRadius(8)
                    }
                }
                .cardStyle()

                // 6 大单一主分类筛选
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        categoryChip(title: "全部(\(vm.watchlistCenterItems.count))", isSelected: selectedCategory == nil) {
                            selectedCategory = nil
                        }
                        ForEach(WatchlistCategory.allCases) { cat in
                            let cnt = vm.watchlistCenterItems.filter { $0.primaryCategory == cat }.count
                            categoryChip(title: "\(cat.rawValue)(\(cnt))", isSelected: selectedCategory == cat) {
                                selectedCategory = cat
                            }
                        }
                    }
                }

                if items.isEmpty {
                    Text("当前分类暂无自选股。可点击「加入自选」或从首页、选股、持仓加入；刷新分类不会删除已添加的股票。")
                        .font(.caption)
                        .foregroundColor(MimiTheme.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardStyle()
                } else {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(item.code) \(item.name)")
                                        .font(.subheadline.bold())
                                        .foregroundColor(.white)
                                    Text("来源：\(item.addedSource) · 数据时间：\(item.dataUpdatedAt.isEmpty ? item.updatedAt : item.dataUpdatedAt)")
                                        .font(.system(size: 10))
                                        .foregroundColor(MimiTheme.textMuted)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(item.lastPrice > 0 ? String(format: "%.2f (%+.2f%%)", item.lastPrice, item.lastPctChg) : "待刷新行情")
                                        .font(.caption.bold().monospacedDigit())
                                        .foregroundColor(MimiTheme.pnlColor(item.lastPctChg))
                                    Text(item.lastQuantScore > 0 ? String(format: "量化 %.1f分", item.lastQuantScore) : "未评分")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundColor(MimiTheme.accentBlue)
                                }
                            }

                            HStack(spacing: 6) {
                                Text(item.primaryCategory.rawValue)
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(categoryColor(item.primaryCategory).opacity(0.22))
                                    .foregroundColor(categoryColor(item.primaryCategory))
                                    .cornerRadius(6)
                                if let prev = item.previousCategory {
                                    Text("变化：\(prev.rawValue) → \(item.primaryCategory.rawValue)")
                                        .font(.caption2.bold())
                                        .foregroundColor(MimiTheme.warnAmber)
                                }
                                Spacer()
                                Menu("手动改类") {
                                    ForEach(WatchlistCategory.allCases) { cat in
                                        Button(cat.rawValue) {
                                            vm.updateWatchlistCategory(code: item.code, category: cat)
                                        }
                                    }
                                }
                                .font(.caption2)
                                .foregroundColor(MimiTheme.textMuted)
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text("分类理由：\(item.classificationReason)")
                                    .font(.caption2).foregroundColor(.white)
                                if !item.keyCondition.isEmpty {
                                    Text("关键条件：\(item.keyCondition)")
                                        .font(.caption2).foregroundColor(MimiTheme.accentBlue)
                                }
                                if !item.riskHint.isEmpty {
                                    Text("风险提示：\(item.riskHint)")
                                        .font(.caption2).foregroundColor(MimiTheme.warnAmber)
                                }
                            }
                            .padding(8)
                            .background(MimiTheme.bgMain)
                            .cornerRadius(8)

                            HStack(spacing: 10) {
                                NavigationLink {
                                    SingleStockAnalysisView(vm: vm, initialCode: item.code)
                                } label: {
                                    Text("个股研究")
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 8).padding(.vertical, 5)
                                        .background(MimiTheme.bgElevated)
                                        .foregroundColor(.white)
                                        .cornerRadius(6)
                                }

                                Button("手动AI研究") {
                                    manualAITarget = item
                                }
                                .font(.caption2.bold())
                                .padding(.horizontal, 8).padding(.vertical, 5)
                                .background(MimiTheme.accentBlue)
                                .foregroundColor(.white)
                                .cornerRadius(6)

                                Spacer()

                                Button("移出自选") {
                                    vm.removeStockFromWatchlist(code: item.code)
                                }
                                .font(.caption2.bold())
                                .foregroundColor(MimiTheme.stockUp)
                            }
                        }
                        .cardStyle()
                    }
                }
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("自选股")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { vm.refreshWatchlistCenter() }
        .sheet(item: $manualAITarget) { item in
            ManualModelPickerSheet(
                title: "自选股手动 AI 研究：\(item.code) \(item.name)",
                vm: vm,
                onConfirm: { models in
                    _ = await vm.runManualJointResearch(
                        code: item.code, name: item.name,
                        topic: "自选股手动深度研究",
                        selectedModels: models, forceRefresh: true
                    )
                }
            )
        }
    }

    private func categoryColor(_ cat: WatchlistCategory) -> Color {
        switch cat {
        case .safeBuy: return MimiTheme.okGreen
        case .waitPullback: return MimiTheme.warnAmber
        case .breakoutWatch: return MimiTheme.accentBlue
        case .potentialWatch: return Color.purple
        case .riskWarning: return MimiTheme.stockUp
        case .otherWatch: return MimiTheme.textMuted
        }
    }

    private func categoryChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.bold())
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(isSelected ? MimiTheme.accentBlue : MimiTheme.bgCard)
                .foregroundColor(isSelected ? .white : MimiTheme.textMuted)
                .cornerRadius(8)
        }
    }
}
