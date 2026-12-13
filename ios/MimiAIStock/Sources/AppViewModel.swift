import Foundation
import SwiftUI

@MainActor
final class AppViewModel: ObservableObject {
    let db: MimiDatabase?
    let repo: MarketRepository?
    let healthService: HealthCheckService?

    @Published var initError: String = ""
    @Published var indices: [IndexQuote] = []
    @Published var marketSource: String = "未请求"
    @Published var marketStatusLabel: String = "未加载"
    @Published var marketUpdatedAt: String = "--"
    @Published var marketRespMs: Int = 0
    @Published var marketError: String = ""
    @Published var isLoadingMarket: Bool = false

    @Published var healthItems: [HealthCheckItem] = []
    @Published var tableCounts: [(name: String, count: Int)] = []
    @Published var backups: [URL] = []
    @Published var telemetry: ProviderTelemetry = ProviderTelemetry()
    @Published var backupMessage: String = ""

    init() {
        do {
            let database = try MimiDatabase()
            let repository = MarketRepository(db: database)
            let checker = HealthCheckService(db: database, repo: repository)
            self.db = database
            self.repo = repository
            self.healthService = checker
            refreshLocalDiagnostics()
        } catch {
            self.db = nil
            self.repo = nil
            self.healthService = nil
            self.initError = error.localizedDescription
        }
    }

    func refreshLocalDiagnostics() {
        if let healthService {
            healthItems = healthService.runLocalChecks()
        }
        if let db {
            tableCounts = (try? db.tableRowCounts()) ?? []
            backups = (try? db.listBackups()) ?? []
        }
        if let repo {
            telemetry = repo.provider.getTelemetry()
        }
    }

    func refreshMarket() async {
        guard let repo, let healthService else { return }
        isLoadingMarket = true
        defer { isLoadingMarket = false }

        let res = await repo.indexSpot(ttl: 0)
        if res.ok {
            indices = res.items
            marketSource = res.source
            marketStatusLabel = res.statusLabel
            marketUpdatedAt = res.recvTime
            marketRespMs = res.respMs
            marketError = ""
        } else {
            marketSource = res.source
            marketStatusLabel = "缺失"
            marketUpdatedAt = res.recvTime
            marketError = res.error
        }

        let netItem = await healthService.checkMarketConnectivity()
        var local = healthService.runLocalChecks()
        local.append(netItem)
        healthItems = local
        refreshLocalDiagnostics()
    }

    func createBackup() {
        guard let db else { return }
        do {
            if let url = try db.backup(tag: "manual") {
                backupMessage = "备份成功：\(url.lastPathComponent)"
            }
            refreshLocalDiagnostics()
        } catch {
            backupMessage = "备份失败：\(error.localizedDescription)"
        }
    }
}
