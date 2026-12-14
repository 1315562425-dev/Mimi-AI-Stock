import Foundation

public enum RadarSignalCategory: String, Codable, Equatable {
    case opportunity = "机会雷达"
    case risk = "风险雷达"
}

public enum RadarSignalType: String, Codable, Equatable {
    case suddenVolumeUp = "突然放量拉升"
    case keyBreakout = "关键位置突破"
    case shrinkPullback = "缩量回踩买点"
    case sectorLeaderSync = "板块联动走强"
    case volumeDrop = "放量下跌风险"
    case highPullback = "冲高回落风险"
    case breakMA20 = "跌破20日均线"
    case hitStopLoss = "跌破止损位"
    case planDeviation = "大幅偏离计划"
}

public struct RadarTarget: Equatable {
    public let code: String
    public let name: String
    public let sourceLabel: String // "Top5观察" / "实盘持仓" / "模拟持仓" / "自选"
    public let entryLow: Double
    public let entryHigh: Double
    public let breakoutPrice: Double
    public let stopLoss: Double
    public let ma20: Double?

    public init(
        code: String, name: String, sourceLabel: String,
        entryLow: Double = 0, entryHigh: Double = 0,
        breakoutPrice: Double = 0, stopLoss: Double = 0, ma20: Double? = nil
    ) {
        self.code = code; self.name = name; self.sourceLabel = sourceLabel
        self.entryLow = entryLow; self.entryHigh = entryHigh
        self.breakoutPrice = breakoutPrice; self.stopLoss = stopLoss; self.ma20 = ma20
    }
}

public struct RadarEvent: Identifiable, Codable, Equatable {
    public var id: String { "\(code)_\(signalType.rawValue)_\(triggeredAt)" }
    public let code: String
    public let name: String
    public let sourceLabel: String
    public let category: RadarSignalCategory
    public let signalType: RadarSignalType
    public let price: Double
    public let pctChg: Double
    public let reason: String
    public let dataSource: String
    public let dataStatus: String
    public let triggeredAt: String
}

/// 第三阶段：盘中智能雷达（机会发现 + 风险预警 + 冷却去重 + 明确区分前台与iOS后台调度限制）
public final class IntradayRadarService {
    private static let cooldownKVKey = "intraday_radar_cooldown_v1"
    private let db: MimiDatabase
    private let alertService: SmartAlertService?
    private let lock = NSLock()

    public static let capabilityDisclaimer = "监控模式说明：前台激活时支持定时扫描与本地提醒；iOS 后台受系统 BGAppRefreshTask 调度限制，锁屏后不保证固定每30秒扫描，将在系统唤醒或下次打开 App 时补检。"

    public init(db: MimiDatabase, alertService: SmartAlertService? = nil) {
        self.db = db
        self.alertService = alertService
    }

    public func evaluateTargets(
        targets: [RadarTarget],
        quotes: [String: SpotQuote],
        dataSource: String,
        dataStatus: String,
        cooldownMinutes: Int = 30,
        now: Date = Date()
    ) async -> [RadarEvent] {
        var events: [RadarEvent] = []
        let nowStr = MimiDatabase.nowString()

        for t in targets {
            guard let q = quotes[t.code], q.price > 0, q.volume > 0 else { continue }
            let vr = q.volumeRatio ?? 1.0
            var matched: [(RadarSignalCategory, RadarSignalType, String)] = []

            // 风险信号优先检查
            if t.stopLoss > 0 && q.price <= t.stopLoss {
                matched.append((.risk, .hitStopLoss, String(format: "现价 %.2f 跌破止损位 %.2f", q.price, t.stopLoss)))
            }
            if let m20 = t.ma20, m20 > 0 && q.price < m20 && q.pctChg < -1.0 {
                matched.append((.risk, .breakMA20, String(format: "现价 %.2f 跌破20日均线 %.2f", q.price, m20)))
            }
            if vr >= 1.6 && q.pctChg <= -2.5 {
                matched.append((.risk, .volumeDrop, String(format: "放量 %.1f倍 下跌 %+.2f%%", vr, q.pctChg)))
            }
            if q.prevClose > 0 && q.high > q.prevClose * 1.04 && q.price < q.high * 0.975 {
                matched.append((.risk, .highPullback, String(format: "冲高 %.2f 后回落至 %.2f", q.high, q.price)))
            }
            if t.entryHigh > 0 && q.price > t.entryHigh * 1.05 {
                matched.append((.risk, .planDeviation, String(format: "现价 %.2f 偏离计划上限 %.2f 超 5%%", q.price, t.entryHigh)))
            }

            // 机会信号（仅在行情非缺失时触发）
            if dataStatus != "缺失" {
                if t.breakoutPrice > 0 && q.price >= t.breakoutPrice && vr >= 1.3 {
                    matched.append((.opportunity, .keyBreakout, String(format: "放量 %.1f倍 突破触发价 %.2f", vr, t.breakoutPrice)))
                } else if vr >= 2.0 && q.pctChg >= 1.5 {
                    matched.append((.opportunity, .suddenVolumeUp, String(format: "盘中突然放量 %.1f倍（%+.2f%%）", vr, q.pctChg)))
                }
                if t.entryLow > 0 && t.entryHigh > 0 && q.price >= t.entryLow && q.price <= t.entryHigh && vr <= 0.9 {
                    matched.append((.opportunity, .shrinkPullback, String(format: "缩量回踩理想区间 %.2f~%.2f", t.entryLow, t.entryHigh)))
                }
            }

            for (cat, sigType, reason) in matched {
                let cdKey = "\(t.code)_\(sigType.rawValue)"
                if shouldTrigger(cooldownKey: cdKey, cooldownMinutes: cooldownMinutes, now: now) {
                    let ev = RadarEvent(
                        code: t.code, name: t.name, sourceLabel: t.sourceLabel,
                        category: cat, signalType: sigType,
                        price: q.price, pctChg: q.pctChg,
                        reason: "\(reason) [\(t.sourceLabel)]",
                        dataSource: dataSource, dataStatus: dataStatus, triggeredAt: nowStr
                    )
                    events.append(ev)
                    if let alertService {
                        await alertService.deliverSystemNotification(
                            id: cdKey,
                            title: "[\(cat.rawValue)] \(t.name) \(t.code)",
                            body: "\(sigType.rawValue)：\(reason)（\(dataSource)·\(dataStatus)）"
                        )
                    }
                }
            }
        }
        return events
    }

    private func shouldTrigger(cooldownKey: String, cooldownMinutes: Int, now: Date) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var map: [String: TimeInterval] = [:]
        if let json = try? db.getKV(Self.cooldownKVKey),
           let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String: TimeInterval].self, from: data) {
            map = decoded
        }
        let nowTs = now.timeIntervalSince1970
        if let lastTs = map[cooldownKey], (nowTs - lastTs) < Double(cooldownMinutes * 60) {
            return false
        }
        map[cooldownKey] = nowTs
        if let data = try? JSONEncoder().encode(map), let str = String(data: data, encoding: .utf8) {
            try? db.setKV(Self.cooldownKVKey, value: str)
        }
        return true
    }
}
