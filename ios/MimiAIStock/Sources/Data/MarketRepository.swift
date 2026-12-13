import Foundation

/// 数据仓库：交易日历 + SQLite 行情缓存 + TTL 内存缓存 + 数据源调度
public final class MarketRepository {
    public let db: MimiDatabase
    public let provider: MarketDataProvider

    private var cachedIndexSpot: (ts: Date, result: DataResult<IndexQuote>)?
    private var inFlightIndexTask: Task<DataResult<IndexQuote>, Never>?
    private var cachedSpotQuotes: [String: (ts: Date, quote: SpotQuote, source: String, updatedAt: String, statusLabel: String)] = [:]
    private var spotQuotesSeq: Int = 0
    private var calendarSet: Set<String> = []
    public private(set) var calendarIsFallback: Bool = false
    private let lock = NSLock()

    public init(db: MimiDatabase, provider: MarketDataProvider? = nil) {
        self.db = db
        self.provider = provider ?? MarketDataProvider(db: db)
        loadCalendarFromDB()
    }

    private func loadCalendarFromDB() {
        if let rows = try? db.query("SELECT date FROM trade_calendar ORDER BY date") {
            let dates = rows.compactMap { $0["date"] as? String }
            lock.withLock {
                self.calendarSet = Set(dates)
                self.calendarIsFallback = dates.isEmpty
            }
        }
    }

    public func saveCalendar(dates: [String]) throws {
        try db.transaction { exec in
            for d in dates {
                try exec("INSERT OR IGNORE INTO trade_calendar(date) VALUES(?)", [.text(d)])
            }
        }
        lock.withLock {
            self.calendarSet.formUnion(dates)
            self.calendarIsFallback = self.calendarSet.isEmpty
        }
    }

    public func isTradingDay(_ date: Date = Date()) -> Bool {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let key = f.string(from: date)

        let (cal, fb) = lock.withLock { (calendarSet, calendarIsFallback) }
        if !fb && !cal.isEmpty {
            return cal.contains(key)
        }
        var greg = Calendar(identifier: .gregorian)
        greg.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let wd = greg.component(.weekday, from: date)
        return wd != 1 && wd != 7
    }

    public func prevTradingDay(from date: Date = Date()) -> String {
        var greg = Calendar(identifier: .gregorian)
        greg.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = greg.timeZone

        var cur = greg.date(byAdding: .day, value: -1, to: date) ?? date
        for _ in 0..<30 {
            if isTradingDay(cur) {
                return f.string(from: cur)
            }
            cur = greg.date(byAdding: .day, value: -1, to: cur) ?? cur
        }
        return f.string(from: cur)
    }

    public func lastCompletedTradingDay(now: Date = Date()) -> String {
        var greg = Calendar(identifier: .gregorian)
        greg.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = greg.timeZone

        let comps = greg.dateComponents([.hour, .minute], from: now)
        let mins = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if isTradingDay(now) && mins >= 15 * 60 + 5 {
            return f.string(from: now)
        }
        return prevTradingDay(from: now)
    }

    public func lastIndexFetchDate() -> Date? {
        lock.withLock { cachedIndexSpot?.ts }
    }

    public func isIndexFresh(ttl: TimeInterval) -> Bool {
        guard let ts = lastIndexFetchDate() else { return false }
        return Date().timeIntervalSince(ts) <= ttl
    }

    public func hasCompletedPostCloseSync(for tradeDate: String) -> Bool {
        (try? db.getKV("last_post_close_sync_date")) == tradeDate
    }

    public func markPostCloseSyncCompleted(for tradeDate: String) {
        try? db.setKV("last_post_close_sync_date", value: tradeDate)
    }

    public func hasPreOpenDataReady() -> Bool {
        let countRows = (try? db.query("SELECT COUNT(*) AS cnt FROM stock_list")) ?? []
        let cnt = (countRows.first?["cnt"] as? Int64) ?? 0
        return cnt > 0 || !calendarIsFallback
    }

    public func indexSpot(ttl: TimeInterval = 20) async -> DataResult<IndexQuote> {
        enum Action {
            case cached(DataResult<IndexQuote>)
            case join(Task<DataResult<IndexQuote>, Never>)
        }
        let action: Action = lock.withLock {
            if let cached = cachedIndexSpot, Date().timeIntervalSince(cached.ts) <= ttl {
                return .cached(cached.result)
            }
            if let existing = inFlightIndexTask {
                return .join(existing)
            }
            let task = Task<DataResult<IndexQuote>, Never> {
                let res = await self.provider.indexSpot(isTradingDay: self.isTradingDay())
                self.lock.withLock {
                    if res.ok {
                        self.cachedIndexSpot = (Date(), res)
                    }
                    self.inFlightIndexTask = nil
                }
                return res
            }
            inFlightIndexTask = task
            return .join(task)
        }
        switch action {
        case .cached(let res):
            return res
        case .join(let task):
            return await task.value
        }
    }

    /// 获取个股不复权最新行情（带并发序号防旧数据覆盖 + 缓存明确标记为「缓存」）
    public func spotQuotes(codes rawCodes: [String], ttl: TimeInterval = 15, forceRefresh: Bool = false) async -> (quotes: [String: SpotQuote], source: String, updatedAt: String, statusLabel: String, isCached: Bool, error: String) {
        let codes = Array(Set(rawCodes.map { MarketRules.normalizeCode($0) })).filter { $0.count == 6 }
        guard !codes.isEmpty else {
            return ([:], "none", "--", "缺失", false, "无有效代码")
        }

        if !forceRefresh {
            let cachedSnapshot = lock.withLock { () -> ([String: SpotQuote], String, String)? in
                var map: [String: SpotQuote] = [:]
                var src = ""
                var upd = ""
                let now = Date()
                for c in codes {
                    guard let entry = cachedSpotQuotes[c], now.timeIntervalSince(entry.ts) <= ttl else {
                        return nil
                    }
                    map[c] = entry.quote
                    src = entry.source
                    upd = entry.updatedAt
                }
                return (map, src, upd)
            }
            if let snap = cachedSnapshot {
                return (snap.0, snap.1, snap.2, "缓存", true, "")
            }
        }

        let seq = lock.withLock { () -> Int in
            spotQuotesSeq += 1
            return spotQuotesSeq
        }

        let res = await provider.spotQuotes(codes: codes, isTradingDay: isTradingDay())
        guard res.ok && !res.items.isEmpty else {
            return ([:], res.source, res.recvTime, "缺失", false, res.error)
        }

        var map: [String: SpotQuote] = [:]
        for q in res.items { map[q.code] = q }
        let updTime = res.sourceTime.isEmpty ? res.recvTime : res.sourceTime

        lock.withLock {
            guard seq >= spotQuotesSeq else { return }
            let now = Date()
            for (c, q) in map {
                cachedSpotQuotes[c] = (now, q, res.source, updTime, res.statusLabel)
            }
        }
        return (map, res.source, updTime, res.statusLabel, false, "")
    }

    /// 获取个股历史日线并缓存至 SQLite `daily_bars`
    public func getHist(code rawCode: String, days: Int = 120, adjust: String = "qfq") async -> (bars: [DailyBar], source: String, error: String) {
        let code = MarketRules.normalizeCode(rawCode)
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let endStr = f.string(from: Date())
        let startDate = Calendar.current.date(byAdding: .day, value: -(days * 2 + 30), to: Date()) ?? Date()
        let startStr = f.string(from: startDate)

        let res = await provider.dailyHist(code: code, start: startStr, end: endStr, adjust: adjust)
        if res.ok && !res.items.isEmpty {
            let nowStr = MimiDatabase.nowString()
            try? db.transaction { exec in
                for b in res.items {
                    try exec(
                        "INSERT OR REPLACE INTO daily_bars(code,date,open,high,low,close,volume,amount,turnover,pct_chg,source,fetched_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
                        [
                            .text(code), .text(b.date),
                            .double(b.open), .double(b.high), .double(b.low), .double(b.close),
                            .double(b.volume), .double(b.amount),
                            b.turnover.map { .double($0) } ?? .null,
                            b.pctChg.map { .double($0) } ?? .null,
                            .text(res.source), .text(nowStr)
                        ]
                    )
                }
            }
            return (Array(res.items.suffix(days)), res.source, "")
        }

        // 网络失败时回退读取本地 SQLite 缓存
        let cached = loadCachedBars(code: code, limit: days)
        if !cached.isEmpty {
            return (cached, "sqlite_cache", res.error)
        }
        return ([], "missing", res.error)
    }

    public func loadCachedBars(code rawCode: String, limit: Int = 120) -> [DailyBar] {
        let code = MarketRules.normalizeCode(rawCode)
        guard let rows = try? db.query(
            "SELECT date,open,high,low,close,volume,amount,turnover,pct_chg FROM daily_bars WHERE code=? ORDER BY date DESC LIMIT ?",
            params: [.text(code), .int(Int64(limit))]
        ) else { return [] }

        return rows.reversed().compactMap { r in
            guard let d = r["date"] as? String,
                  let o = r["open"] as? Double,
                  let h = r["high"] as? Double,
                  let l = r["low"] as? Double,
                  let c = r["close"] as? Double,
                  let v = r["volume"] as? Double,
                  let a = r["amount"] as? Double else { return nil }
            return DailyBar(
                date: d, open: o, high: h, low: l, close: c,
                volume: v, amount: a,
                turnover: r["turnover"] as? Double,
                pctChg: r["pct_chg"] as? Double
            )
        }
    }
}
