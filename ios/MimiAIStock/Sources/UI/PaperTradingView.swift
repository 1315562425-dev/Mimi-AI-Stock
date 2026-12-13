import Charts
import SwiftUI

struct PaperTradingView: View {
    @ObservedObject var vm: AppViewModel
    @State private var showResetAlert = false
    @State private var buyCode = "000001"
    @State private var buyName = "平安银行"
    @State private var buyPrice = "10.00"
    @State private var showSimBuy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let s = vm.paperSummary {
                        // 1. 账户总览卡片
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("10,000 元模拟账户")
                                    .font(.headline)
                                    .foregroundColor(.white)
                                Spacer()
                                Text("纯模拟 · 禁止实盘")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(MimiTheme.accentBlue.opacity(0.2))
                                    .foregroundColor(MimiTheme.accentBlue)
                                    .cornerRadius(5)
                            }
                            Divider().background(MimiTheme.border)
                            HStack {
                                VStack(alignment: .leading) {
                                    Text("总资产").font(.caption).foregroundColor(MimiTheme.textMuted)
                                    Text(String(format: "¥%.2f", s.total)).font(.title3.bold().monospacedDigit()).foregroundColor(.white)
                                }
                                Spacer()
                                VStack(alignment: .trailing) {
                                    Text("累计收益率").font(.caption).foregroundColor(MimiTheme.textMuted)
                                    Text(String(format: "%+.2f%%", s.cumReturnPct)).font(.title3.bold().monospacedDigit()).foregroundColor(MimiTheme.pnlColor(s.cumReturnPct))
                                }
                            }
                            HStack {
                                Text(String(format: "可用 %.2f", s.cash))
                                Spacer()
                                Text(String(format: "市值 %.2f", s.marketValue))
                                Spacer()
                                Text(String(format: "胜率 %.1f%%", s.winRatePct))
                            }
                            .font(.caption.monospacedDigit())
                            .foregroundColor(MimiTheme.textMuted)

                            HStack(spacing: 10) {
                                Button("模拟买入演练") { showSimBuy = true }
                                    .font(.caption.bold())
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(MimiTheme.accentBlue).foregroundColor(.black).cornerRadius(6)
                                Button("推进T+1日") { vm.rollPaperTradingDay() }
                                    .font(.caption.bold())
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(MimiTheme.border).foregroundColor(.white).cornerRadius(6)
                                Spacer()
                                Button("重置账户") { showResetAlert = true }
                                    .font(.caption.bold())
                                    .foregroundColor(MimiTheme.warnAmber)
                            }
                        }
                        .padding(16)
                        .background(MimiTheme.bgCard)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(MimiTheme.border, lineWidth: 1))
                        .cornerRadius(12)
                    }

                    if !vm.paperActionMessage.isEmpty {
                        Text(vm.paperActionMessage)
                            .font(.caption)
                            .foregroundColor(MimiTheme.accentBlue)
                    }

                    // 2. 资金曲线（Swift Charts）
                    if !vm.equityCurve.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("模拟资金曲线")
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                            Chart(vm.equityCurve) { pt in
                                LineMark(
                                    x: .value("日期", pt.date),
                                    y: .value("总资产", pt.total)
                                )
                                .foregroundStyle(MimiTheme.stockUp)
                            }
                            .frame(height: 160)
                        }
                        .padding(16)
                        .background(MimiTheme.bgCard)
                        .cornerRadius(12)
                    }

                    // 3. 模拟持仓（含 T+1 可卖数量）
                    Text("模拟持仓（\(vm.paperPositions.count)/3）")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                    if vm.paperPositions.isEmpty {
                        Text("当前空仓").font(.footnote).foregroundColor(MimiTheme.textMuted)
                            .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(MimiTheme.bgCard).cornerRadius(10)
                    } else {
                        ForEach(vm.paperPositions) { p in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(p.code) \(p.name)")
                                        .font(.subheadline.bold()).foregroundColor(.white)
                                    Text("持仓 \(p.qty)股 · 可卖 \(p.availQty)股(T+1) · 成本 \(String(format: "%.2f", p.costPrice))")
                                        .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
                                }
                                Spacer()
                                Button("卖出") {
                                    vm.submitPaperSell(code: p.code, price: p.lastPrice)
                                }
                                .font(.caption.bold())
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(p.availQty > 0 ? MimiTheme.stockDown : MimiTheme.border)
                                .foregroundColor(p.availQty > 0 ? .black : MimiTheme.textMuted)
                                .cornerRadius(6)
                            }
                            .padding(12)
                            .background(MimiTheme.bgCard)
                            .cornerRadius(10)
                        }
                    }

                    // 4. 模拟成交记录
                    Text("模拟成交流水（最近 \(vm.paperTrades.count) 笔）")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                    ForEach(vm.paperTrades.prefix(20)) { tr in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(tr.code) \(tr.name) · \(tr.qty)股 [\(tr.status)]")
                                    .font(.caption.bold()).foregroundColor(.white)
                                Text("买 \(tr.buyDate) @ \(String(format: "%.2f", tr.buyPrice))" + (tr.sellPrice != nil ? " → 卖 \(tr.sellDate) @ \(String(format: "%.2f", tr.sellPrice!))" : ""))
                                    .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
                            }
                            Spacer()
                            if let pnl = tr.pnl {
                                Text(String(format: "%+.2f", pnl))
                                    .font(.caption.bold().monospacedDigit())
                                    .foregroundColor(MimiTheme.pnlColor(pnl))
                            }
                        }
                        .padding(10)
                        .background(MimiTheme.bgCard)
                        .cornerRadius(8)
                    }
                }
                .padding(16)
            }
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle("交易记录")
            .navigationBarTitleDisplayMode(.inline)
            .alert("确认重置模拟账户？", isPresented: $showResetAlert) {
                Button("取消", role: .cancel) {}
                Button("确认重置(自动备份)", role: .destructive) { vm.resetPaperAccount() }
            }
            .sheet(isPresented: $showSimBuy) {
                NavigationStack {
                    Form {
                        TextField("代码", text: $buyCode)
                        TextField("名称", text: $buyName)
                        TextField("模拟价格", text: $buyPrice).keyboardType(.decimalPad)
                    }
                    .navigationTitle("模拟买入（2%风控/T+1）")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { showSimBuy = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("提交模拟买单") {
                                if let p = Double(buyPrice) {
                                    vm.submitPaperBuy(code: buyCode, name: buyName, price: p)
                                    showSimBuy = false
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
