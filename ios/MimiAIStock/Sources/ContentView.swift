import SwiftUI

struct ContentView: View {
    @StateObject private var store = Stage0SQLiteStore()

    private let bgMain = Color(red: 13/255, green: 17/255, blue: 23/255)      // #0d1117
    private let bgCard = Color(red: 22/255, green: 27/255, blue: 34/255)      // #161b22
    private let borderColor = Color(red: 48/255, green: 54/255, blue: 61/255) // #30363d
    private let accentBlue = Color(red: 88/255, green: 166/255, blue: 255/255)// #58a6ff
    private let statusGreen = Color(red: 63/255, green: 185/255, blue: 80/255)// #3fb950
    private let textMuted = Color(red: 139/255, green: 148/255, blue: 158/255)// #8b949e

    private var appVersion: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "v\(ver) (Build \(build))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 头部状态卡片
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("咪咪 AI 选股系统")
                                    .font(.title2.bold())
                                    .foregroundColor(.white)
                                Text("iOS 原生端 · \(appVersion)")
                                    .font(.subheadline)
                                    .foregroundColor(accentBlue)
                            }
                            Spacer()
                            Label("运行正常", systemImage: "checkmark.seal.fill")
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(statusGreen.opacity(0.18))
                                .foregroundColor(statusGreen)
                                .clipShape(Capsule())
                        }

                        Divider().background(borderColor)

                        HStack {
                            Text("当前阶段")
                                .foregroundColor(textMuted)
                            Spacer()
                            Text("阶段 0（真机链路验证）")
                                .foregroundColor(.white)
                        }
                        .font(.footnote)

                        HStack {
                            Text("运行模式")
                                .foregroundColor(textMuted)
                            Spacer()
                            Text("纯本地离线 · 暂未接入行情与选股")
                                .foregroundColor(.white)
                        }
                        .font(.footnote)

                        HStack {
                            Text("目标系统")
                                .foregroundColor(textMuted)
                            Spacer()
                            Text("iOS \(UIDevice.current.systemVersion) · \(UIDevice.current.model)")
                                .foregroundColor(.white)
                        }
                        .font(.footnote)
                    }
                    .padding(16)
                    .background(bgCard)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(borderColor, lineWidth: 1))
                    .cornerRadius(12)

                    // SQLite 持久化测试卡片
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("SQLite 本地持久化测试")
                                .font(.headline)
                                .foregroundColor(.white)
                            Spacer()
                            Text("共 \(store.records.count) 条")
                                .font(.caption.bold())
                                .foregroundColor(accentBlue)
                        }

                        Text("状态：\(store.lastStatus)")
                            .font(.caption)
                            .foregroundColor(statusGreen)

                        Text("库文件：mimi_stage0_test.db（独立沙盒，与电脑版隔离）")
                            .font(.caption2)
                            .foregroundColor(textMuted)

                        HStack(spacing: 12) {
                            Button {
                                store.insertTestRecord()
                            } label: {
                                Label("写入测试数据", systemImage: "plus.circle.fill")
                                    .font(.subheadline.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(accentBlue)
                                    .foregroundColor(.black)
                                    .cornerRadius(8)
                            }

                            Button {
                                store.loadRecords()
                            } label: {
                                Label("刷新读取", systemImage: "arrow.clockwise")
                                    .font(.subheadline.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(borderColor)
                                    .foregroundColor(.white)
                                    .cornerRadius(8)
                            }
                        }

                        Divider().background(borderColor)

                        if store.records.isEmpty {
                            Text("暂无记录")
                                .font(.footnote)
                                .foregroundColor(textMuted)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(store.records) { rec in
                                    HStack {
                                        Text("#\(rec.id)")
                                            .font(.caption.monospacedDigit())
                                            .foregroundColor(accentBlue)
                                        Text(rec.label)
                                            .font(.footnote)
                                            .foregroundColor(.white)
                                        Spacer()
                                        Text(rec.createdAt)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundColor(textMuted)
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                        }
                    }
                    .padding(16)
                    .background(bgCard)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(borderColor, lineWidth: 1))
                    .cornerRadius(12)
                }
                .padding(16)
            }
            .background(bgMain.ignoresSafeArea())
            .navigationTitle("咪咪 AI 选股")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
