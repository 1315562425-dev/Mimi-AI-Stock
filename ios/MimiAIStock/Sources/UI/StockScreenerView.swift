import SwiftUI

struct StockScreenerView: View {
    @ObservedObject var vm: AppViewModel
    @State private var subTab: Int = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("选股视图", selection: $subTab) {
                    Text("精选推荐").tag(0)
                    Text("热点板块").tag(1)
                    Text("历史信号").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(MimiTheme.bgCard)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if subTab == 0 {
                            screenerTab
                        } else if subTab == 1 {
                            sectorsTab
                        } else {
                            signalHistoryTab
                        }
                    }
                    .padding(16)
                }
            }
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle("股票推荐")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    private var screenerTab: some View {
        // 扫描控制与大盘环境卡片
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("全市场两阶段选股")
                        .font(.headline)
                        .foregroundColor(.white)
                    Text(vm.screenerStatusText)
                        .font(.caption)
                        .foregroundColor(MimiTheme.textMuted)
                }
                Spacer()
                Button {
                    Task { await vm.runFullScreener() }
                } label: {
                    if vm.isScreening {
                        ProgressView().scaleEffect(0.85)
                    } else {
                        Label("全市场扫描", systemImage: "magnifyingglass.circle.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(MimiTheme.accentBlue)
                            .foregroundColor(.black)
                            .cornerRadius(8)
                    }
                }
                .disabled(vm.isScreening)
            }

            if !vm.screenProgressText.isEmpty {
                Text(vm.screenProgressText)
                    .font(.caption2)
                    .foregroundColor(MimiTheme.accentBlue)
            }

            if let reg = vm.lastRegime {
                Divider().background(MimiTheme.border)
                HStack {
                    Text("大盘环境：\(reg.advice)（风险：\(reg.riskLevel)）")
                        .font(.caption.bold())
                        .foregroundColor(reg.allowTrade ? MimiTheme.okGreen : MimiTheme.warnAmber)
                    Spacer()
                }
                Text(reg.reason)
                    .font(.caption)
                    .foregroundColor(MimiTheme.textMuted)
            }

            Text("注：综合评分仅代表量价趋势质量，不代表上涨概率；最多精选 5 只，不达标允许空仓。")
                .font(.caption2)
                .foregroundColor(MimiTheme.textMuted)
        }
        .padding(16)
        .background(MimiTheme.bgCard)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(MimiTheme.border, lineWidth: 1))
        .cornerRadius(12)

        // 自动驾驶精选观察名单
        if vm.watchlist.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("今日观察名单")
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                Text(vm.watchlistMessage)
                    .font(.footnote)
                    .foregroundColor(MimiTheme.warnAmber)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(MimiTheme.bgCard)
            .cornerRadius(12)
        } else {
            ForEach(vm.watchlist) { item in
                WatchlistCard(item: item)
            }
        }
    }

    @ViewBuilder
    private var sectorsTab: some View {
        if vm.hotSectors.isEmpty {
            Text("请先在「精选推荐」点击「全市场扫描」，系统将同步拉取并评分行业板块热度。")
                .font(.footnote)
                .foregroundColor(MimiTheme.textMuted)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MimiTheme.bgCard)
                .cornerRadius(12)
        } else {
            ForEach(vm.hotSectors.prefix(20)) { sec in
                HStack {
                    Text("#\(sec.rank)")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundColor(sec.rank <= 5 ? MimiTheme.stockUp : MimiTheme.textMuted)
                        .frame(width: 30, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sec.name)
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                        Text("领涨：\(sec.leader.isEmpty ? "--" : sec.leader) · 强度 \(String(format: "%.1f", sec.strength))")
                            .font(.caption2)
                            .foregroundColor(MimiTheme.textMuted)
                    }
                    Spacer()
                    Text(String(format: "%+.2f%%", sec.pctChg))
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundColor(MimiTheme.pnlColor(sec.pctChg))
                }
                .padding(12)
                .background(MimiTheme.bgCard)
                .cornerRadius(10)
            }
        }
    }

    @ViewBuilder
    private var signalHistoryTab: some View {
        HStack {
            Text("历史信号独立台账（共 \(vm.signalHistory.count) 条）")
                .font(.subheadline.bold())
                .foregroundColor(.white)
            Spacer()
            Button {
                Task { await vm.trackPendingSignals() }
            } label: {
                Label("追踪收益", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(MimiTheme.border)
                    .foregroundColor(.white)
                    .cornerRadius(6)
            }
        }

        if vm.signalHistory.isEmpty {
            Text("暂无历史信号。执行全市场扫描后，系统将自动保存前 20 候选信号至此表，与模拟交易/实际持仓严格分离。")
                .font(.footnote)
                .foregroundColor(MimiTheme.textMuted)
                .padding(16)
                .background(MimiTheme.bgCard)
                .cornerRadius(12)
        } else {
            ForEach(vm.signalHistory.prefix(30)) { sig in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(sig.code) \(sig.name)")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                        Spacer()
                        Text("\(sig.tradeDate) · \(String(format: "%.1f", sig.score))分")
                            .font(.caption)
                            .foregroundColor(MimiTheme.accentBlue)
                    }
                    HStack(spacing: 12) {
                        Text(String(format: "信号价 %.2f", sig.price))
                        Text("T+1: \(sig.ret1d.map { String(format: "%+.2f%%", $0) } ?? "--")")
                            .foregroundColor(sig.ret1d.map { MimiTheme.pnlColor($0) } ?? MimiTheme.textMuted)
                        Text("T+5: \(sig.ret5d.map { String(format: "%+.2f%%", $0) } ?? "--")")
                            .foregroundColor(sig.ret5d.map { MimiTheme.pnlColor($0) } ?? MimiTheme.textMuted)
                        Spacer()
                        Text(sig.trackStatus)
                            .foregroundColor(MimiTheme.textMuted)
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(MimiTheme.textMuted)
                }
                .padding(12)
                .background(MimiTheme.bgCard)
                .cornerRadius(10)
            }
        }
    }
}

private struct WatchlistCard: View {
    let item: WatchlistItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(item.code) \(item.name)")
                    .font(.headline)
                    .foregroundColor(.white)
                Spacer()
                Text(String(format: "%.1f分", item.score))
                    .font(.subheadline.bold())
                    .foregroundColor(MimiTheme.stockUp)
            }

            HStack {
                Text("状态 \(item.evaluation.stateCode.rawValue): \(item.evaluation.stateLabel)")
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(MimiTheme.accentBlue.opacity(0.2))
                    .foregroundColor(MimiTheme.accentBlue)
                    .cornerRadius(5)
                Spacer()
                Text(String(format: "现价 %.2f · 建议 %d 股", item.price, item.evaluation.qty))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.white)
            }

            Text(item.evaluation.conclusion)
                .font(.caption.bold())
                .foregroundColor(MimiTheme.okGreen)

            VStack(alignment: .leading, spacing: 3) {
                Text("买入区间：\(item.evaluation.entryZone) | 止损：\(String(format: "%.2f", item.evaluation.stopLoss)) | 止盈(2R)：\(String(format: "%.2f", item.evaluation.takeProfit))")
                Text("触发条件：\(item.evaluation.triggerCond)")
                Text("失效条件：\(item.evaluation.invalidCond)")
                Text("风险提示：\(item.evaluation.riskHint)")
            }
            .font(.caption2)
            .foregroundColor(MimiTheme.textMuted)
        }
        .padding(14)
        .background(MimiTheme.bgCard)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(MimiTheme.border, lineWidth: 1))
        .cornerRadius(12)
    }
}
