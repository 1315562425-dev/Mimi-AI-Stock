import SwiftUI

struct QuantLabView: View {
    @ObservedObject var vm: AppViewModel
    @ObservedObject var stage0Store: Stage0SQLiteStore
    @State private var section: Int = 0
    @State private var simIntraday = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("量化功能", selection: $section) {
                    Text("盘中").tag(0)
                    Text("龙虎榜").tag(1)
                    Text("回测ABC").tag(2)
                    Text("复盘评估").tag(3)
                    Text("设置").tag(4)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(MimiTheme.bgCard)

                if section == 4 {
                    SettingsBodyView(vm: vm, auto: vm.automation, stage0Store: stage0Store)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if section == 0 { intradayTab }
                            else if section == 1 { lhbTab }
                            else if section == 2 { backtestTab }
                            else { reviewEvalTab }
                        }
                        .padding(16)
                    }
                }
            }
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle("量化工具与设置")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    private var intradayTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("盘中异动监控")
                    .font(.headline).foregroundColor(.white)
                Spacer()
                Button {
                    Task { await vm.runIntradayScan(simTest: simIntraday) }
                } label: {
                    Label("立即扫描", systemImage: "waveform.path.ecg")
                        .font(.caption.bold())
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(MimiTheme.accentBlue).foregroundColor(.black).cornerRadius(6)
                }
            }
            Toggle("休市模拟演练模式（不入库）", isOn: $simIntraday)
                .font(.caption).foregroundColor(MimiTheme.textMuted)
            if !vm.intradayMessage.isEmpty {
                Text(vm.intradayMessage).font(.caption).foregroundColor(MimiTheme.warnAmber)
            }
        }
        .padding(14).background(MimiTheme.bgCard).cornerRadius(12)

        ForEach(vm.intradayAlerts) { a in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(a.code) \(a.name) · \(a.alertType)")
                        .font(.subheadline.bold()).foregroundColor(.white)
                    Text("\(a.reason) · \(a.dataStatus)")
                        .font(.caption2).foregroundColor(MimiTheme.textMuted)
                }
                Spacer()
                Text(String(format: "%+.2f%%", a.pctChg))
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundColor(MimiTheme.pnlColor(a.pctChg))
            }
            .padding(12).background(MimiTheme.bgCard).cornerRadius(10)
        }
    }

    @ViewBuilder
    private var lhbTab: some View {
        HStack {
            Text("龙虎榜与资金流（\(vm.lhbRecords.count) 条）")
                .font(.headline).foregroundColor(.white)
            Spacer()
            Button {
                Task { await vm.fetchLHB() }
            } label: {
                Label("拉取最新", systemImage: "arrow.clockwise")
                    .font(.caption.bold())
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(MimiTheme.accentBlue).foregroundColor(.black).cornerRadius(6)
            }
        }
        if !vm.lhbError.isEmpty {
            Text(vm.lhbError).font(.caption).foregroundColor(MimiTheme.warnAmber)
        }
        ForEach(vm.lhbRecords.prefix(25)) { r in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("\(r.code) \(r.name)")
                        .font(.subheadline.bold()).foregroundColor(.white)
                    Spacer()
                    Text("\(r.tradeDate) · \(r.conclusion)")
                        .font(.caption.bold())
                        .foregroundColor(r.conclusion == "偏积极" ? MimiTheme.stockUp : MimiTheme.textMuted)
                }
                HStack {
                    Text(String(format: "净买 %.1f万", r.netBuy / 10000.0))
                        .foregroundColor(MimiTheme.pnlColor(r.netBuy))
                    Spacer()
                    Text(String(format: "%+.2f%%", r.pctChg))
                        .foregroundColor(MimiTheme.pnlColor(r.pctChg))
                }
                .font(.caption.monospacedDigit())
                if !r.reason.isEmpty {
                    Text(r.reason).font(.caption2).foregroundColor(MimiTheme.textMuted)
                }
            }
            .padding(12).background(MimiTheme.bgCard).cornerRadius(10)
        }
    }

    @ViewBuilder
    private var backtestTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("一年无未来函数回测（ABC 对比）")
                    .font(.headline).foregroundColor(.white)
                Spacer()
                Button {
                    Task { await vm.runABCBacktest() }
                } label: {
                    if vm.isBacktesting {
                        ProgressView().scaleEffect(0.85)
                    } else {
                        Label("运行对比", systemImage: "play.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(MimiTheme.accentBlue).foregroundColor(.black).cornerRadius(6)
                    }
                }
                .disabled(vm.isBacktesting)
            }
            Text("严格遵循：T日收盘产生信号 → T+1开盘买入 → T+2最早可卖；含 T+1、涨跌停、停牌、100股整手、万2.5佣金、印花税与0.1%滑点。")
                .font(.caption2).foregroundColor(MimiTheme.textMuted)
        }
        .padding(14).background(MimiTheme.bgCard).cornerRadius(12)

        ForEach(vm.abcOutcomes, id: \.metrics.strategyKey) { out in
            let m = out.metrics
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("策略 \(m.strategyKey)" + (m.strategyKey == "A" ? "（原版综合评分）" : m.strategyKey == "B" ? "（高胜率精选）" : "（板块龙头回踩）"))
                        .font(.subheadline.bold()).foregroundColor(.white)
                    Spacer()
                    Text(String(format: "%+.2f%%", m.totalReturnPct))
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundColor(MimiTheme.pnlColor(m.totalReturnPct))
                }
                HStack {
                    Text("终值 ¥\(String(format: "%.0f", m.finalEquity))")
                    Spacer()
                    Text("胜率 \(String(format: "%.1f%%", m.winRatePct))")
                    Spacer()
                    Text("最大回撤 \(String(format: "%.2f%%", m.maxDrawdownPct))")
                    Spacer()
                    Text("\(m.tradeCount)笔")
                }
                .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
            }
            .padding(12).background(MimiTheme.bgCard).cornerRadius(10)
        }
    }

    @ViewBuilder
    private var reviewEvalTab: some View {
        if let ev = vm.evalReport {
            VStack(alignment: .leading, spacing: 8) {
                Text("三轨分离策略评估")
                    .font(.headline).foregroundColor(.white)
                Divider().background(MimiTheme.border)
                Text("1. 理论信号：共 \(ev.theoretical.total) 条 · 已追踪 \(ev.theoretical.tracked) · 上涨率 \(String(format: "%.1f%%", ev.theoretical.upRatioPct)) · 均收益 \(String(format: "%+.2f%%", ev.theoretical.avgRetPct))")
                Text("2. 计划模拟：合格 \(ev.plannedSim.eligible) 条 · 胜率 \(String(format: "%.1f%%", ev.plannedSim.winRatePct)) · 扣费均收益 \(String(format: "%+.2f%%", ev.plannedSim.avgNetRetPct))")
                Text("3. 模拟实盘：\(ev.actualPaper.tradeCount) 笔成交 · 胜率 \(String(format: "%.1f%%", ev.actualPaper.winRatePct)) · 累计 \(String(format: "%+.2f%%", ev.actualPaper.cumReturnPct))")
            }
            .font(.caption).foregroundColor(MimiTheme.textMuted)
            .padding(14).background(MimiTheme.bgCard).cornerRadius(12)
        }

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("每日复盘与本地规则 AI")
                    .font(.headline).foregroundColor(.white)
                Spacer()
                Button("生成今日复盘") { vm.generateDailyReview() }
                    .font(.caption.bold())
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(MimiTheme.accentBlue).foregroundColor(.black).cornerRadius(6)
            }
            if !vm.dailyReviewMarkdown.isEmpty {
                Text(vm.dailyReviewMarkdown)
                    .font(.caption.monospaced())
                    .foregroundColor(.white)
            } else {
                Text("点击「生成今日复盘」自动汇总大盘、热点板块、强势候选、模拟成交与规则 AI 总结，并保存至 reports 表。")
                    .font(.caption).foregroundColor(MimiTheme.textMuted)
            }
        }
        .padding(14).background(MimiTheme.bgCard).cornerRadius(12)
    }
}
