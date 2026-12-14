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
                // 搜索与快捷添加
                VStack(alignment: .leading, spacing: 8) {
                    Text("自选股管理中心（底层单一实体，移出不删持仓/成交/研究）")
                        .font(.caption2)
                        .foregroundColor(MimiTheme.textMuted)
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
                            vm.addStockToWatchlist(code: c, name: "", source: "自选管理中心")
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

                // 分类筛选
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        categoryChip(title: "全部(\(vm.watchlistCenterItems.count))", isSelected: selectedCategory == nil) {
                            selectedCategory = nil
                        }
                        ForEach(WatchlistCategory.allCases) { cat in
                            categoryChip(title: cat.rawValue, isSelected: selectedCategory == cat) {
                                selectedCategory = cat
                            }
                        }
                    }
                }

                if items.isEmpty {
                    Text("当前分类暂无自选股，可从首页、AI选股、Top5、潜力池或个股研究中加入。")
                        .font(.caption)
                        .foregroundColor(MimiTheme.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardStyle()
                } else {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("\(item.code) \(item.name)")
                                    .font(.subheadline.bold())
                                    .foregroundColor(.white)
                                Spacer()
                                if item.lastQuantScore > 0 {
                                    Text(String(format: "量化 %.1f分", item.lastQuantScore))
                                        .font(.caption.bold().monospacedDigit())
                                        .foregroundColor(MimiTheme.accentBlue)
                                }
                            }
                            Text("来源：\(item.addedSource) · 加入：\(item.addedAt)")
                                .font(.caption2)
                                .foregroundColor(MimiTheme.textMuted)

                            // 分类标签（支持点击切换）
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(WatchlistCategory.allCases) { cat in
                                        let has = item.categories.contains(cat)
                                        Button {
                                            var updated = item.categories
                                            if has {
                                                updated.removeAll { $0 == cat }
                                            } else {
                                                updated.append(cat)
                                            }
                                            vm.updateWatchlistCategories(code: item.code, categories: updated)
                                        } label: {
                                            Text(cat.rawValue)
                                                .font(.system(size: 10, weight: .semibold))
                                                .padding(.horizontal, 7).padding(.vertical, 3)
                                                .background(has ? MimiTheme.accentBlue.opacity(0.25) : MimiTheme.bgMain)
                                                .foregroundColor(has ? MimiTheme.accentBlue : MimiTheme.textMuted)
                                                .cornerRadius(5)
                                        }
                                    }
                                }
                            }

                            HStack(spacing: 10) {
                                NavigationLink {
                                    SingleStockAnalysisView(vm: vm, initialCode: item.code)
                                } label: {
                                    Text("量化分析")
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
        .navigationTitle("自选股中心")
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

struct RefreshCenterView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("分类手动刷新中心（行情刷新绝不自动调用大模型；全部刷新按依赖顺序防重执行）")
                    .font(.caption2)
                    .foregroundColor(MimiTheme.textMuted)

                ForEach(RefreshChannel.allCases) { ch in
                    let st = vm.refreshStatuses[ch] ?? RefreshChannelStatus(channel: ch)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(ch.rawValue)
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                            Spacer()
                            Button {
                                Task { await vm.runRefresh(ch) }
                            } label: {
                                if st.status == .running {
                                    ProgressView().scaleEffect(0.8)
                                } else {
                                    Text("立即刷新")
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(ch == .all ? MimiTheme.okGreen : MimiTheme.accentBlue)
                                        .foregroundColor(.white)
                                        .cornerRadius(6)
                                }
                            }
                            .disabled(!vm.refreshManager.canStart(ch))
                        }

                        HStack(spacing: 10) {
                            Text("状态：\(st.status.rawValue)")
                                .foregroundColor(st.status == .failed ? MimiTheme.stockUp : (st.status == .success ? MimiTheme.okGreen : MimiTheme.textMuted))
                            Text("成功 \(st.successCount) / 失败 \(st.failCount)")
                                .foregroundColor(MimiTheme.textMuted)
                            Text(st.usedCache ? "缓存" : "直连")
                                .foregroundColor(MimiTheme.textMuted)
                            Text(st.isExpired ? "已过期" : "有效")
                                .foregroundColor(st.isExpired ? MimiTheme.warnAmber : MimiTheme.okGreen)
                        }
                        .font(.caption2.monospacedDigit())

                        Text("上次刷新：\(st.lastRefreshedAt) · 来源：\(st.dataSource)\(st.message.isEmpty ? "" : " · \(st.message)")")
                            .font(.caption2)
                            .foregroundColor(MimiTheme.textMuted)
                    }
                    .cardStyle()
                }
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("分类刷新中心")
        .navigationBarTitleDisplayMode(.inline)
    }
}
