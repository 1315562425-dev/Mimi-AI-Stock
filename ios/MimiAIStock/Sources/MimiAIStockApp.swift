import BackgroundTasks
import SwiftUI

@main
struct MimiAIStockApp: App {
    static let bgRefreshTaskId = "com.mimistock.MimiAIStock.refresh"

    @StateObject private var vm = AppViewModel()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.bgRefreshTaskId, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Self.handleBackgroundRefresh(task: refreshTask)
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView(vm: vm)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { newPhase in
                    switch newPhase {
                    case .active:
                        vm.onForegroundResumed()
                        Task { await vm.automation?.onAppBecameActive() }
                    case .background:
                        vm.onBackgroundEntered()
                        vm.automation?.onAppEnteredBackground()
                        Self.scheduleBackgroundRefresh()
                    default:
                        break
                    }
                }
        }
    }

    private static func scheduleBackgroundRefresh() {
        let req = BGAppRefreshTaskRequest(identifier: bgRefreshTaskId)
        req.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(req)
    }

    private static func handleBackgroundRefresh(task: BGAppRefreshTask) {
        scheduleBackgroundRefresh()
        let work = Task {
            if let db = try? MimiDatabase() {
                let repo = MarketRepository(db: db)
                let res = await repo.indexSpot(ttl: 60)
                task.setTaskCompleted(success: res.ok)
            } else {
                task.setTaskCompleted(success: false)
            }
        }
        task.expirationHandler = {
            work.cancel()
            task.setTaskCompleted(success: false)
        }
    }
}
