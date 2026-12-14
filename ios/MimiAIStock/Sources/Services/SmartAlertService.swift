import Foundation
#if canImport(UserNotifications)
import UserNotifications
#endif

public enum SmartAlertType: String, CaseIterable, Codable, Equatable {
    case idealEntryZone = "到达理想买入区间"
    case breakoutTrigger = "突破买入触发价"
    case hitStopLoss = "跌破止损价"
    case hitTP1 = "到达第一止盈位"
    case hitTP2 = "到达第二止盈位"
    case volumeBreakout = "放量突破"
    case volumeDrop = "放量下跌"
    case sectorWeak = "板块明显转弱"
    case dataSourceAbnormal = "行情源异常"
    case holdingRiskRising = "持仓风险上升"

    public var isBuyAlert: Bool {
        self == .idealEntryZone || self == .breakoutTrigger || self == .volumeBreakout
    }
}

public struct PriceAlertRule: Identifiable, Equatable {
    public let id: Int64
    public let code: String
    public let name: String
    public let alertType: SmartAlertType
    public let targetPrice: Double
    public let conditionNote: String
    public let isActive: Bool
    public let isPaused: Bool
    public let lastTriggeredAt: String
    public let createdAt: String
}

public struct PriceAlertHistoryRecord: Identifiable, Equatable {
    public let id: Int64
    public let alertId: Int64
    public let code: String
    public let name: String
    public let alertType: String
    public let triggerPrice: Double
    public let dataTime: String
    public let message: String
    public let triggeredAt: String
}

public protocol LocalNotificationDelivering {
    func requestAuthorization() async -> Bool
    func authorizationStatusText() async -> String
    func sendNotification(id: String, title: String, body: String) async
}

public final class SystemNotificationCenter: LocalNotificationDelivering {
    public init() {}

    public func requestAuthorization() async -> Bool {
        #if canImport(UserNotifications)
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        #else
        return false
        #endif
    }

    public func authorizationStatusText() async -> String {
        #if canImport(UserNotifications)
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return "已授权"
        case .denied: return "已拒绝（请在系统设置中开启）"
        case .notDetermined: return "未授权"
        @unknown default: return "未知"
        }
        #else
        return "非通知平台"
        #endif
    }

    public func sendNotification(id: String, title: String, body: String) async {
        #if canImport(UserNotifications)
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(req)
        #endif
    }
}

/// 阶段五：智能价格提醒系统（去重、防刷屏、行情过期不触发买入、UNUserNotificationCenter 集成）
public final class SmartAlertService {
    private let db: MimiDatabase
    private let notifier: LocalNotificationDelivering
    private let cooldownSeconds: TimeInterval

    public init(
        db: MimiDatabase,
        notifier: LocalNotificationDelivering = SystemNotificationCenter(),
        cooldownSeconds: TimeInterval = 1800
    ) {
        self.db = db
        self.notifier = notifier
        self.cooldownSeconds = cooldownSeconds
    }

    public func requestPermission() async -> Bool {
        await notifier.requestAuthorization()
    }

    public func permissionStatus() async -> String {
        await notifier.authorizationStatusText()
    }

    public func deliverSystemNotification(id: String, title: String, body: String) async {
        await notifier.sendNotification(id: id, title: title, body: body)
    }

    // MARK: CRUD
    @discardableResult
    public func addRule(
        code rawCode: String,
        name: String,
        alertType: SmartAlertType,
        targetPrice: Double,
        conditionNote: String = ""
    ) -> (ok: Bool, message: String) {
        let code = MarketRules.normalizeCode(rawCode)
        // 同股票同类型去重
        let existing = listRules().first { $0.code == code && $0.alertType == alertType && $0.isActive }
        if existing != nil {
            return (false, "\(code) 已存在「\(alertType.rawValue)」提醒，已自动去重")
        }
        let now = MimiDatabase.nowString()
        try? db.execute(
            "INSERT INTO price_alerts(code,name,alert_type,target_price,condition_note,is_active,is_paused,last_triggered_at,created_at,updated_at) VALUES(?,?,?,?,?,1,0,'',?,?)",
            params: [.text(code), .text(name), .text(alertType.rawValue), .double(targetPrice), .text(conditionNote), .text(now), .text(now)]
        )
        return (true, "已添加提醒：\(code) \(name) · \(alertType.rawValue)")
    }

    public func togglePause(id: Int64) {
        guard let rule = listRules().first(where: { $0.id == id }) else { return }
        let next = rule.isPaused ? 0 : 1
        try? db.execute("UPDATE price_alerts SET is_paused=?, updated_at=? WHERE id=?", params: [.int(Int64(next)), .text(MimiDatabase.nowString()), .int(id)])
    }

    public func updateRule(id: Int64, targetPrice: Double, conditionNote: String) {
        try? db.execute(
            "UPDATE price_alerts SET target_price=?, condition_note=?, updated_at=? WHERE id=?",
            params: [.double(targetPrice), .text(conditionNote), .text(MimiDatabase.nowString()), .int(id)]
        )
    }

    public func deleteRule(id: Int64) {
        try? db.execute("DELETE FROM price_alerts WHERE id=?", params: [.int(id)])
    }

    public func listRules() -> [PriceAlertRule] {
        let rows = (try? db.query("SELECT * FROM price_alerts WHERE is_active=1 ORDER BY id DESC")) ?? []
        return rows.map { r in
            let typeStr = (r["alert_type"] as? String) ?? SmartAlertType.idealEntryZone.rawValue
            return PriceAlertRule(
                id: (r["id"] as? Int64) ?? 0,
                code: (r["code"] as? String) ?? "",
                name: (r["name"] as? String) ?? "",
                alertType: SmartAlertType(rawValue: typeStr) ?? .idealEntryZone,
                targetPrice: (r["target_price"] as? Double) ?? 0.0,
                conditionNote: (r["condition_note"] as? String) ?? "",
                isActive: ((r["is_active"] as? Int64) ?? 1) == 1,
                isPaused: ((r["is_paused"] as? Int64) ?? 0) == 1,
                lastTriggeredAt: (r["last_triggered_at"] as? String) ?? "",
                createdAt: (r["created_at"] as? String) ?? ""
            )
        }
    }

    public func listHistory(limit: Int = 50) -> [PriceAlertHistoryRecord] {
        let rows = (try? db.query("SELECT * FROM price_alert_history ORDER BY id DESC LIMIT ?", params: [.int(Int64(limit))])) ?? []
        return rows.map { r in
            PriceAlertHistoryRecord(
                id: (r["id"] as? Int64) ?? 0,
                alertId: (r["alert_id"] as? Int64) ?? 0,
                code: (r["code"] as? String) ?? "",
                name: (r["name"] as? String) ?? "",
                alertType: (r["alert_type"] as? String) ?? "",
                triggerPrice: (r["trigger_price"] as? Double) ?? 0.0,
                dataTime: (r["data_time"] as? String) ?? "",
                message: (r["message"] as? String) ?? "",
                triggeredAt: (r["triggered_at"] as? String) ?? ""
            )
        }
    }

    // MARK: 触发评估（去重 + 冷却 + 过期拦截 + 停牌涨跌停特殊处理）
    public func evaluate(
        quotes: [String: SpotQuote],
        isDataFresh: Bool,
        dataTime: String,
        now: Date = Date()
    ) async -> [PriceAlertHistoryRecord] {
        let rules = listRules().filter { !$0.isPaused }
        var triggered: [PriceAlertHistoryRecord] = []

        for rule in rules {
            if rule.alertType == .dataSourceAbnormal {
                if !isDataFresh, !isInCooldown(rule.lastTriggeredAt, now: now) {
                    let rec = await recordAndNotify(rule: rule, price: 0, dataTime: dataTime, msg: "行情源异常或数据过期（\(dataTime)），请暂停追买。", now: now)
                    triggered.append(rec)
                }
                continue
            }

            // 行情过期严禁触发买入提醒
            if !isDataFresh && rule.alertType.isBuyAlert {
                continue
            }

            guard let q = quotes[rule.code], q.price > 0 else { continue }
            // 停牌/涨跌停特殊处理：停牌不触发买入，涨停不触发买入追高
            if q.volume <= 0 && rule.alertType.isBuyAlert { continue }
            if q.pctChg >= 9.8 && rule.alertType.isBuyAlert { continue }

            var hit = false
            var msg = ""
            switch rule.alertType {
            case .idealEntryZone:
                if q.price <= rule.targetPrice && q.price >= rule.targetPrice * 0.96 {
                    hit = true
                    msg = String(format: "%@ %@ 现价 %.2f 进入理想买入区间（参考 %.2f）· 数据时间 %@", rule.code, rule.name, q.price, rule.targetPrice, dataTime)
                }
            case .breakoutTrigger:
                if q.price >= rule.targetPrice {
                    hit = true
                    msg = String(format: "%@ %@ 现价 %.2f 突破触发价 %.2f · 数据时间 %@", rule.code, rule.name, q.price, rule.targetPrice, dataTime)
                }
            case .hitStopLoss:
                if q.price <= rule.targetPrice {
                    hit = true
                    msg = String(format: "⚠️ %@ %@ 现价 %.2f 跌破止损价 %.2f · 请严守风控", rule.code, rule.name, q.price, rule.targetPrice)
                }
            case .hitTP1, .hitTP2:
                if q.price >= rule.targetPrice {
                    hit = true
                    msg = String(format: "🎯 %@ %@ 现价 %.2f 到达%@ %.2f", rule.code, rule.name, q.price, rule.alertType.rawValue, rule.targetPrice)
                }
            case .volumeBreakout:
                if (q.volumeRatio ?? 0) >= 1.8 && q.pctChg >= 3.0 {
                    hit = true
                    msg = String(format: "%@ %@ 放量突破（涨幅 %+.2f%%）· 数据时间 %@", rule.code, rule.name, q.pctChg, dataTime)
                }
            case .volumeDrop:
                if (q.volumeRatio ?? 0) >= 1.8 && q.pctChg <= -3.0 {
                    hit = true
                    msg = String(format: "⚠️ %@ %@ 放量下跌（%+.2f%%），注意风险", rule.code, rule.name, q.pctChg)
                }
            case .holdingRiskRising:
                if q.pctChg <= -4.0 || q.price <= rule.targetPrice {
                    hit = true
                    msg = String(format: "⚠️ %@ %@ 持仓风险上升（现价 %.2f, %+.2f%%）", rule.code, rule.name, q.price, q.pctChg)
                }
            case .sectorWeak, .dataSourceAbnormal:
                break
            }

            if hit && !isInCooldown(rule.lastTriggeredAt, now: now) {
                let rec = await recordAndNotify(rule: rule, price: q.price, dataTime: dataTime, msg: msg, now: now)
                triggered.append(rec)
            }
        }
        return triggered
    }

    private func isInCooldown(_ lastStr: String, now: Date) -> Bool {
        guard !lastStr.isEmpty else { return false }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        guard let lastDate = f.date(from: lastStr) else { return false }
        return now.timeIntervalSince(lastDate) < cooldownSeconds
    }

    private func recordAndNotify(rule: PriceAlertRule, price: Double, dataTime: String, msg: String, now: Date) async -> PriceAlertHistoryRecord {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let nowStr = f.string(from: now)

        try? db.execute("UPDATE price_alerts SET last_triggered_at=?, updated_at=? WHERE id=?", params: [.text(nowStr), .text(nowStr), .int(rule.id)])
        try? db.execute(
            "INSERT INTO price_alert_history(alert_id,code,name,alert_type,trigger_price,data_time,message,triggered_at) VALUES(?,?,?,?,?,?,?,?)",
            params: [.int(rule.id), .text(rule.code), .text(rule.name), .text(rule.alertType.rawValue), .double(price), .text(dataTime), .text(msg), .text(nowStr)]
        )
        await notifier.sendNotification(id: "mimi_alert_\(rule.id)_\(Int(now.timeIntervalSince1970))", title: "咪咪提醒 · \(rule.alertType.rawValue)", body: msg)
        return PriceAlertHistoryRecord(id: 0, alertId: rule.id, code: rule.code, name: rule.name, alertType: rule.alertType.rawValue, triggerPrice: price, dataTime: dataTime, message: msg, triggeredAt: nowStr)
    }
}
