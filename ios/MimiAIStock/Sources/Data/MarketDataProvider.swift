import Foundation

/// 免费行情直连引擎（东财 / 新浪 / 腾讯），含 600 秒限流熔断、来源/时间/延迟标记。
/// 绝不编造行情数据：失败返回 ok=false 与空数组。
public final class MarketDataProvider {
    private let session: URLSession
    private let db: MimiDatabase?
    private let lock = NSLock()
    private var blockUntil: [String: Date] = [:]
    private let blockSeconds: TimeInterval = 600
    private var telemetry = ProviderTelemetry()

    private let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1"

    public init(db: MimiDatabase? = nil, session: URLSession = .shared) {
        self.db = db
        self.session = session
    }

    public func getTelemetry() -> ProviderTelemetry {
        lock.withLock {
            var t = telemetry
            let now = Date()
            var activeBlocks: [String: Int] = [:]
            for (k, exp) in blockUntil where exp > now {
                activeBlocks[k] = Int(exp.timeIntervalSince(now))
            }
            t.blockedSources = activeBlocks
            return t
        }
    }

    public func markBlocked(sourceKey: String, seconds: TimeInterval? = nil) {
        lock.withLock {
            blockUntil[sourceKey] = Date().addingTimeInterval(seconds ?? blockSeconds)
        }
    }

    public func isBlocked(sourceKey: String) -> Bool {
        lock.withLock {
            if let exp = blockUntil[sourceKey] {
                return exp > Date()
            }
            return false
        }
    }

    public static func snapshotType(date: Date = Date(), isTradingDay: Bool = true) -> String {
        let st = MarketRules.marketStatus(date: date, isTradingDay: isTradingDay)
        return (st.phase == .trading) ? "realtime" : "delayed"
    }

    private static func calcStatus(dataType: String, sourceTime: String, recvDate: Date) -> (Double?, String) {
        if dataType == "history" { return (nil, "历史") }
        guard !sourceTime.isEmpty else { return (nil, "延迟") }
        let df = DateFormatter()
        df.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let fullStr: String
        if sourceTime.count <= 8 {
            df.dateFormat = "yyyy-MM-dd"
            fullStr = "\(df.string(from: recvDate)) \(sourceTime)"
        } else {
            fullStr = String(sourceTime.prefix(19))
        }
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        guard let st = df.date(from: fullStr) else { return (nil, "延迟") }
        let lat = max(0.0, recvDate.timeIntervalSince(st))
        let roundedLat = (lat * 10.0).rounded() / 10.0
        if dataType == "realtime" && lat <= 35.0 {
            return (roundedLat, "实时")
        }
        return (roundedLat, "延迟")
    }

    private func fetchData(url: URL, referer: String? = nil, timeout: TimeInterval = 12) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        if let referer {
            req.setValue(referer, forHTTPHeaderField: "Referer")
        }
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NSError(domain: "MimiHTTP", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
        }
        return data
    }

    private func decodeGBK(_ data: Data) -> String {
        let enc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: enc))
            ?? String(data: data, encoding: .utf8)
            ?? ""
    }

    private func callWithFallback<T>(
        dataset: String,
        defaultSource: String,
        dataType: String,
        granularity: String = "snapshot",
        attempts: [(sourceName: String, blockKey: String, exec: () async throws -> ([T], String))]
    ) async -> DataResult<T> {
        lock.withLock { telemetry.totalRequests += 1 }
        var errors: [String] = []

        for attempt in attempts {
            if isBlocked(sourceKey: attempt.blockKey) {
                errors.append("\(attempt.sourceName): 限流冷却中，已跳过")
                continue
            }
            let t0 = Date()
            do {
                let (items, srcTime) = try await attempt.exec()
                if items.isEmpty {
                    throw NSError(domain: "MimiData", code: -1, userInfo: [NSLocalizedDescriptionKey: "接口返回空数据"])
                }
                let respMs = Int(Date().timeIntervalSince(t0) * 1000)
                let recvDate = Date()
                let recvStr = MimiDatabase.nowString()
                let (lat, slabel) = Self.calcStatus(dataType: dataType, sourceTime: srcTime, recvDate: recvDate)

                let res = DataResult(
                    items: items, source: attempt.sourceName, dataset: dataset, dataType: dataType,
                    fetchedAt: recvStr, ok: true, error: "", sourceTime: srcTime, recvTime: recvStr,
                    granularity: granularity, latencySec: lat, respMs: respMs, statusLabel: slabel
                )
                lock.withLock {
                    telemetry.successRequests += 1
                    telemetry.lastRespMs = respMs
                    telemetry.lastLatencySec = lat
                    telemetry.lastSourceTime = srcTime
                    telemetry.lastRecvTime = recvStr
                    telemetry.lastStatus = slabel
                    telemetry.lastSource = attempt.sourceName
                }
                db?.logData(source: res.source, dataset: res.dataset, dataType: res.dataType, rows: res.items.count, status: "ok")
                return res
            } catch {
                let desc = error.localizedDescription
                errors.append("\(attempt.sourceName): \(desc)")
                let nsErr = error as NSError
                if desc.contains("HTTP 403") || desc.contains("HTTP 429") || nsErr.code == -1005 || nsErr.code == -1001 {
                    markBlocked(sourceKey: attempt.blockKey)
                }
            }
        }

        let errStr = String(errors.joined(separator: " | ").suffix(800))
        lock.withLock {
            telemetry.outageCount += 1
            telemetry.lastStatus = "缺失"
        }
        let fail = DataResult<T>(
            items: [], source: defaultSource, dataset: dataset, dataType: dataType,
            fetchedAt: MimiDatabase.nowString(), ok: false, error: errStr,
            sourceTime: "", recvTime: MimiDatabase.nowString(), granularity: granularity,
            latencySec: nil, respMs: 0, statusLabel: "缺失"
        )
        db?.logData(source: fail.source, dataset: fail.dataset, dataType: fail.dataType, rows: 0, status: "fail", message: errStr)
        return fail
    }

    // MARK: - 1. 大盘重要指数快照 (东财主力 -> 新浪备用)
    public func indexSpot(isTradingDay: Bool = true) async -> DataResult<IndexQuote> {
        let dtype = Self.snapshotType(isTradingDay: isTradingDay)
        return await callWithFallback(
            dataset: "index_spot", defaultSource: "eastmoney", dataType: dtype,
            attempts: [
                ("eastmoney", "em_ulist", {
                    let url = URL(string: "https://push2.eastmoney.com/api/qt/ulist.np/get?fltt=2&secids=1.000001,0.399001,0.399006,1.000300,1.000688&fields=f2,f3,f4,f6,f12,f14,f18")!
                    let data = try await self.fetchData(url: url, referer: "https://quote.eastmoney.com/")
                    let items = try Self.parseEastmoneyIndexSpot(data: data)
                    return (items, "")
                }),
                ("sina", "sina_hq", {
                    let url = URL(string: "https://hq.sinajs.cn/list=s_sh000001,s_sz399001,s_sz399006,s_sh000300,s_sh000688")!
                    let data = try await self.fetchData(url: url, referer: "https://finance.sina.com.cn/")
                    let text = self.decodeGBK(data)
                    let items = Self.parseSinaIndexSpot(text: text)
                    return (items, "")
                })
            ]
        )
    }

    // MARK: - 2. 个股历史前复权日线 (东财主力 -> 腾讯备用)
    public func dailyHist(code rawCode: String, start: String, end: String, adjust: String = "qfq") async -> DataResult<DailyBar> {
        let code = MarketRules.normalizeCode(rawCode)
        let prefix = MarketRules.marketPrefix(code: code)
        let emSecid = (prefix == "sh" ? "1." : "0.") + code
        let fqt = (adjust == "qfq") ? "1" : (adjust == "hfq" ? "2" : "0")

        let startDash = Self.formatDashDate(start)
        let endDash = Self.formatDashDate(end)
        let sym = prefix + code

        return await callWithFallback(
            dataset: "daily_hist:\(code)", defaultSource: "eastmoney", dataType: "history", granularity: "1d",
            attempts: [
                ("eastmoney", "em_hist", {
                    let url = URL(string: "https://push2his.eastmoney.com/api/qt/stock/kline/get?secid=\(emSecid)&fields1=f1,f2,f3,f4,f5,f6&fields2=f51,f52,f53,f54,f55,f56,f57,f58,f59,f60,f61&klt=101&fqt=\(fqt)&beg=\(start)&end=\(end)")!
                    let data = try await self.fetchData(url: url, referer: "https://quote.eastmoney.com/")
                    let bars = try Self.parseEastmoneyDailyHist(data: data)
                    return (bars, bars.last?.date ?? "")
                }),
                ("tencent", "tx_hist", {
                    let url = URL(string: "https://web.ifzq.gtimg.cn/appstock/app/fqkline/get?param=\(sym),day,\(startDash),\(endDash),240,\(adjust)")!
                    let data = try await self.fetchData(url: url)
                    let bars = try Self.parseTencentDailyHist(data: data, symbol: sym)
                    return (bars, bars.last?.date ?? "")
                })
            ]
        )
    }

    // MARK: - 3. 全市场/分页行情快照 (东财主力 -> 新浪备用)
    public func spotPage(page: Int = 1, pageSize: Int = 100, isTradingDay: Bool = true) async -> DataResult<SpotQuote> {
        let dtype = Self.snapshotType(isTradingDay: isTradingDay)
        return await callWithFallback(
            dataset: "spot_p\(page)", defaultSource: "eastmoney", dataType: dtype,
            attempts: [
                ("eastmoney", "em_push2", {
                    let url = URL(string: "https://push2.eastmoney.com/api/qt/clist/get?pn=\(page)&pz=\(pageSize)&po=1&np=1&fltt=2&invt=2&fid=f3&fs=m:0+t:6,m:0+t:80,m:1+t:2,m:1+t:23,m:0+t:81+s:2048&fields=f2,f3,f4,f5,f6,f7,f8,f9,f10,f12,f14,f15,f16,f17,f18,f20,f21,f23")!
                    let data = try await self.fetchData(url: url, referer: "https://quote.eastmoney.com/")
                    let items = try Self.parseEastmoneySpot(data: data)
                    return (items, "")
                }),
                ("sina", "sina_spot", {
                    let url = URL(string: "https://vip.stock.finance.sina.com.cn/quotes_service/api/json_v2.php/Market_Center.getHQNodeData?page=\(page)&num=\(pageSize)&sort=changepercent&asc=0&node=hs_a&symbol=&_s_r_a=page")!
                    let data = try await self.fetchData(url: url, referer: "https://finance.sina.com.cn/")
                    let (items, srcTime) = try Self.parseSinaSpot(data: data)
                    return (items, srcTime)
                })
            ]
        )
    }

    // MARK: - 4. 全市场分页汇总与板块快照
    public func spotAll(maxPages: Int = 55, pageSize: Int = 100, isTradingDay: Bool = true) async -> DataResult<SpotQuote> {
        var all: [SpotQuote] = []
        var usedSource = "eastmoney"
        var lastStatus = "延迟"
        var lastSrcTime = ""
        var totalMs = 0
        var lastErr = ""

        for p in 1...maxPages {
            let res = await spotPage(page: p, pageSize: pageSize, isTradingDay: isTradingDay)
            if !res.ok {
                lastErr = res.error
                break
            }
            usedSource = res.source
            lastStatus = res.statusLabel
            if !res.sourceTime.isEmpty { lastSrcTime = res.sourceTime }
            totalMs += res.respMs
            all.append(contentsOf: res.items)
            if res.items.count < pageSize { break }
            try? await Task.sleep(nanoseconds: 120_000_000)
        }

        if all.isEmpty {
            return DataResult(
                items: [], source: usedSource, dataset: "spot_all", dataType: Self.snapshotType(isTradingDay: isTradingDay),
                fetchedAt: MimiDatabase.nowString(), ok: false, error: lastErr.isEmpty ? "全市场行情为空" : lastErr,
                sourceTime: "", recvTime: MimiDatabase.nowString(), granularity: "snapshot", latencySec: nil, respMs: totalMs, statusLabel: "缺失"
            )
        }
        return DataResult(
            items: all, source: usedSource, dataset: "spot_all", dataType: Self.snapshotType(isTradingDay: isTradingDay),
            fetchedAt: MimiDatabase.nowString(), ok: true, error: "",
            sourceTime: lastSrcTime, recvTime: MimiDatabase.nowString(), granularity: "snapshot", latencySec: nil, respMs: totalMs, statusLabel: lastStatus
        )
    }

    // MARK: - 4.1 持仓/自选个股不复权实时快照（东财主力 -> 新浪备用 -> 腾讯兜底）
    public func spotQuotes(codes rawCodes: [String], isTradingDay: Bool = true) async -> DataResult<SpotQuote> {
        let codes = Array(Set(rawCodes.map { MarketRules.normalizeCode($0) })).filter { $0.count == 6 }
        guard !codes.isEmpty else {
            return DataResult(
                items: [], source: "none", dataset: "spot_quotes", dataType: "missing",
                fetchedAt: MimiDatabase.nowString(), ok: false, error: "无有效股票代码",
                sourceTime: "", recvTime: MimiDatabase.nowString(), granularity: "snapshot",
                latencySec: nil, respMs: 0, statusLabel: "缺失"
            )
        }
        let dtype = Self.snapshotType(isTradingDay: isTradingDay)
        let emSecids = codes.map { c -> String in
            let p = MarketRules.marketPrefix(code: c)
            return (p == "sh" ? "1." : "0.") + c
        }.joined(separator: ",")
        let sinaSyms = codes.map { MarketRules.marketPrefix(code: $0) + $0 }.joined(separator: ",")

        return await callWithFallback(
            dataset: "spot_quotes", defaultSource: "eastmoney", dataType: dtype,
            attempts: [
                ("eastmoney", "em_ulist", {
                    let url = URL(string: "https://push2.eastmoney.com/api/qt/ulist.np/get?fltt=2&secids=\(emSecids)&fields=f2,f3,f4,f5,f6,f8,f10,f12,f14,f15,f16,f17,f18")!
                    let data = try await self.fetchData(url: url, referer: "https://quote.eastmoney.com/")
                    let items = try Self.parseEastmoneySpot(data: data)
                    return (items, "")
                }),
                ("sina", "sina_hq", {
                    let url = URL(string: "https://hq.sinajs.cn/list=\(sinaSyms)")!
                    let data = try await self.fetchData(url: url, referer: "https://finance.sina.com.cn/")
                    let text = self.decodeGBK(data)
                    return Self.parseSinaStockQuotes(text: text)
                }),
                ("tencent", "tx_qt", {
                    let url = URL(string: "https://qt.gtimg.cn/q=\(sinaSyms)")!
                    let data = try await self.fetchData(url: url)
                    let text = self.decodeGBK(data)
                    return Self.parseTencentStockQuotes(text: text)
                })
            ]
        )
    }

    public func sectorList(kind: String = "industry", isTradingDay: Bool = true) async -> DataResult<SectorQuote> {
        let dtype = Self.snapshotType(isTradingDay: isTradingDay)
        let fs = (kind == "industry") ? "m:90+t:2+f:!50" : "m:90+t:3+f:!50"
        return await callWithFallback(
            dataset: "sector_\(kind)", defaultSource: "eastmoney", dataType: dtype,
            attempts: [
                ("eastmoney", "em_push2", {
                    let url = URL(string: "https://push2.eastmoney.com/api/qt/clist/get?pn=1&pz=100&po=1&np=1&fltt=2&invt=2&fid=f3&fs=\(fs)&fields=f2,f3,f8,f12,f14,f104,f105,f128,f136")!
                    let data = try await self.fetchData(url: url, referer: "https://quote.eastmoney.com/")
                    let items = try Self.parseEastmoneySectors(data: data)
                    return (items, "")
                })
            ]
        )
    }

    public static func parseEastmoneySectors(data: Data) throws -> [SectorQuote] {
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let diff = (obj?["data"] as? [String: Any])?["diff"] as? [[String: Any]] ?? []
        return diff.compactMap { row in
            guard let name = row["f14"] as? String, !name.isEmpty else { return nil }
            return SectorQuote(
                name: name,
                boardCode: String(describing: row["f12"] ?? ""),
                pctChg: asDouble(row["f3"]) ?? 0.0,
                turnover: asDouble(row["f8"]),
                upCount: (row["f104"] as? Int),
                downCount: (row["f105"] as? Int),
                leader: (row["f128"] as? String) ?? "",
                leaderPct: asDouble(row["f136"])
            )
        }
    }

    // MARK: - 解析器（静态公开，方便单元测试）
    public static func parseEastmoneyIndexSpot(data: Data) throws -> [IndexQuote] {
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let diff = (obj?["data"] as? [String: Any])?["diff"] as? [[String: Any]] ?? []
        let wanted: [String: String] = [
            "000001": "上证指数", "399001": "深证成指", "399006": "创业板指", "000300": "沪深300", "000688": "科创50"
        ]
        var seen: Set<String> = []
        var out: [IndexQuote] = []
        for row in diff {
            let code = MarketRules.normalizeCode(String(describing: row["f12"] ?? ""))
            guard let defaultName = wanted[code], !seen.contains(code) else { continue }
            seen.insert(code)
            let price = asDouble(row["f2"]) ?? 0.0
            guard price > 0 else { continue }
            out.append(IndexQuote(
                code: code,
                name: (row["f14"] as? String) ?? defaultName,
                price: price,
                pctChg: asDouble(row["f3"]) ?? 0.0,
                change: asDouble(row["f4"]) ?? 0.0,
                amount: asDouble(row["f6"]) ?? 0.0
            ))
        }
        return out
    }

    public static func parseSinaIndexSpot(text: String) -> [IndexQuote] {
        let wanted: [String: (String, String)] = [
            "s_sh000001": ("000001", "上证指数"),
            "s_sz399001": ("399001", "深证成指"),
            "s_sz399006": ("399006", "创业板指"),
            "s_sh000300": ("000300", "沪深300"),
            "s_sh000688": ("000688", "科创50")
        ]
        var out: [IndexQuote] = []
        for line in text.components(separatedBy: .newlines) {
            guard let eq = line.firstIndex(of: "="), let q1 = line.firstIndex(of: "\""), let q2 = line.lastIndex(of: "\""), q1 < q2 else { continue }
            let key = String(line[..<eq]).replacingOccurrences(of: "var hq_str_", with: "").trimmingCharacters(in: .whitespaces)
            guard let (code, fallbackName) = wanted[key] else { continue }
            let payload = String(line[line.index(after: q1)..<q2])
            let parts = payload.components(separatedBy: ",")
            guard parts.count >= 6, let price = Double(parts[1]), price > 0 else { continue }
            out.append(IndexQuote(
                code: code,
                name: parts[0].isEmpty ? fallbackName : parts[0],
                price: price,
                pctChg: Double(parts[3]) ?? 0.0,
                change: Double(parts[2]) ?? 0.0,
                amount: (Double(parts[5]) ?? 0.0) * 10000.0
            ))
        }
        return out
    }

    public static func parseEastmoneyDailyHist(data: Data) throws -> [DailyBar] {
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let klines = (obj?["data"] as? [String: Any])?["klines"] as? [String] ?? []
        var bars: [DailyBar] = []
        for line in klines {
            let p = line.components(separatedBy: ",")
            guard p.count >= 11,
                  let o = Double(p[1]), let c = Double(p[2]),
                  let h = Double(p[3]), let l = Double(p[4]),
                  let volLots = Double(p[5]), let amt = Double(p[6]) else { continue }
            bars.append(DailyBar(
                date: p[0], open: o, high: h, low: l, close: c,
                volume: volLots * 100.0, // 手 -> 股
                amount: amt,
                turnover: Double(p[10]),
                pctChg: Double(p[8])
            ))
        }
        return bars
    }

    public static func parseTencentDailyHist(data: Data, symbol: String) throws -> [DailyBar] {
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let symDict = (obj?["data"] as? [String: Any])?[symbol] as? [String: Any]
        let rawList = (symDict?["qfqday"] as? [[Any]]) ?? (symDict?["day"] as? [[Any]]) ?? []
        var bars: [DailyBar] = []
        var prevClose: Double? = nil
        for row in rawList {
            guard row.count >= 6,
                  let date = row[0] as? String,
                  let o = asDouble(row[1]), let c = asDouble(row[2]),
                  let h = asDouble(row[3]), let l = asDouble(row[4]),
                  let volLots = asDouble(row[5]) else { continue }
            let pct = prevClose.flatMap { $0 > 0 ? ((c / $0 - 1.0) * 100.0) : nil }
            prevClose = c
            bars.append(DailyBar(
                date: date, open: o, high: h, low: l, close: c,
                volume: volLots * 100.0, // 腾讯日线单位为手 -> 股
                amount: volLots * 100.0 * c,
                turnover: nil,
                pctChg: pct
            ))
        }
        return bars
    }

    public static func parseEastmoneySpot(data: Data) throws -> [SpotQuote] {
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let diff = (obj?["data"] as? [String: Any])?["diff"] as? [[String: Any]] ?? []
        var out: [SpotQuote] = []
        for row in diff {
            guard let price = asDouble(row["f2"]), price > 0 else { continue }
            let code = MarketRules.normalizeCode(String(describing: row["f12"] ?? ""))
            out.append(SpotQuote(
                code: code,
                name: String(describing: row["f14"] ?? ""),
                price: price,
                pctChg: asDouble(row["f3"]) ?? 0.0,
                change: asDouble(row["f4"]) ?? 0.0,
                volume: (asDouble(row["f5"]) ?? 0.0) * 100.0,
                amount: asDouble(row["f6"]) ?? 0.0,
                high: asDouble(row["f15"]) ?? price,
                low: asDouble(row["f16"]) ?? price,
                open: asDouble(row["f17"]) ?? price,
                prevClose: asDouble(row["f18"]) ?? price,
                volumeRatio: asDouble(row["f10"]),
                turnover: asDouble(row["f8"]),
                pe: asDouble(row["f9"]),
                pb: asDouble(row["f23"]),
                totalMv: asDouble(row["f20"]),
                floatMv: asDouble(row["f21"])
            ))
        }
        return out
    }

    public static func parseSinaSpot(data: Data) throws -> ([SpotQuote], String) {
        let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
        var out: [SpotQuote] = []
        var srcTime = ""
        for row in arr {
            guard let price = asDouble(row["trade"]), price > 0 else { continue }
            if srcTime.isEmpty, let tt = row["ticktime"] as? String {
                srcTime = tt
            }
            let code = MarketRules.normalizeCode(String(describing: row["code"] ?? ""))
            out.append(SpotQuote(
                code: code,
                name: String(describing: row["name"] ?? ""),
                price: price,
                pctChg: asDouble(row["changepercent"]) ?? 0.0,
                change: asDouble(row["pricechange"]) ?? 0.0,
                volume: asDouble(row["volume"]) ?? 0.0,
                amount: asDouble(row["amount"]) ?? 0.0,
                high: asDouble(row["high"]) ?? price,
                low: asDouble(row["low"]) ?? price,
                open: asDouble(row["open"]) ?? price,
                prevClose: asDouble(row["settlement"]) ?? price,
                volumeRatio: nil,
                turnover: asDouble(row["turnoverratio"]),
                pe: asDouble(row["per"]),
                pb: asDouble(row["pb"]),
                totalMv: asDouble(row["mktcap"]),
                floatMv: asDouble(row["nmc"])
            ))
        }
        return (out, srcTime)
    }

    /// 新浪个股实时行情解析（单位：价格元，成交量股，成交额元）
    public static func parseSinaStockQuotes(text: String) -> ([SpotQuote], String) {
        var out: [SpotQuote] = []
        var srcTime = ""
        for line in text.components(separatedBy: .newlines) {
            guard let eq = line.firstIndex(of: "="),
                  let q1 = line.firstIndex(of: "\""),
                  let q2 = line.lastIndex(of: "\""), q1 < q2 else { continue }
            let rawSym = String(line[..<eq]).replacingOccurrences(of: "var hq_str_", with: "").trimmingCharacters(in: .whitespaces)
            let code = MarketRules.normalizeCode(String(rawSym.suffix(6)))
            let payload = String(line[line.index(after: q1)..<q2])
            let p = payload.components(separatedBy: ",")
            guard p.count >= 32, let open = Double(p[1]), let prevClose = Double(p[2]), let priceRaw = Double(p[3]) else { continue }
            let price = priceRaw > 0 ? priceRaw : prevClose
            guard price > 0 else { continue }
            let high = Double(p[4]) ?? price
            let low = Double(p[5]) ?? price
            let vol = Double(p[8]) ?? 0.0
            let amt = Double(p[9]) ?? 0.0
            let pct = prevClose > 0 ? ((price - prevClose) / prevClose * 10000.0).rounded() / 100.0 : 0.0
            let chg = MarketRules.roundPrice(price - prevClose)
            if srcTime.isEmpty { srcTime = "\(p[30]) \(p[31])" }
            out.append(SpotQuote(
                code: code, name: p[0], price: price, pctChg: pct, change: chg,
                volume: vol, amount: amt, high: high, low: low, open: open, prevClose: prevClose,
                volumeRatio: nil, turnover: nil, pe: nil, pb: nil, totalMv: nil, floatMv: nil
            ))
        }
        return (out, srcTime)
    }

    /// 腾讯个股实时行情解析（单位：价格元，成交量手->股，成交额万元->元）
    public static func parseTencentStockQuotes(text: String) -> ([SpotQuote], String) {
        var out: [SpotQuote] = []
        var srcTime = ""
        for line in text.components(separatedBy: .newlines) {
            guard let q1 = line.firstIndex(of: "\""), let q2 = line.lastIndex(of: "\""), q1 < q2 else { continue }
            let payload = String(line[line.index(after: q1)..<q2])
            let p = payload.components(separatedBy: "~")
            guard p.count >= 38, let priceRaw = Double(p[3]), let prevClose = Double(p[4]) else { continue }
            let price = priceRaw > 0 ? priceRaw : prevClose
            guard price > 0 else { continue }
            let code = MarketRules.normalizeCode(p[2])
            let open = Double(p[5]) ?? price
            let vol = (Double(p[6]) ?? 0.0) * 100.0
            let amt = (Double(p[37]) ?? 0.0) * 10000.0
            let high = Double(p[33]) ?? price
            let low = Double(p[34]) ?? price
            let chg = Double(p[31]) ?? MarketRules.roundPrice(price - prevClose)
            let pct = Double(p[32]) ?? (prevClose > 0 ? ((price - prevClose) / prevClose * 10000.0).rounded() / 100.0 : 0.0)
            if srcTime.isEmpty && p[30].count >= 14 {
                let t = p[30]
                srcTime = "\(t.prefix(4))-\(t.dropFirst(4).prefix(2))-\(t.dropFirst(6).prefix(2)) \(t.dropFirst(8).prefix(2)):\(t.dropFirst(10).prefix(2)):\(t.dropFirst(12).prefix(2))"
            }
            out.append(SpotQuote(
                code: code, name: p[1], price: price, pctChg: pct, change: chg,
                volume: vol, amount: amt, high: high, low: low, open: open, prevClose: prevClose,
                volumeRatio: nil, turnover: Double(p[38]), pe: nil, pb: nil, totalMv: nil, floatMv: nil
            ))
        }
        return (out, srcTime)
    }

    private static func asDouble(_ val: Any?) -> Double? {
        if let d = val as? Double { return d.isFinite ? d : nil }
        if let i = val as? Int { return Double(i) }
        if let s = val as? String { return Double(s) }
        return nil
    }

    private static func formatDashDate(_ yyyymmdd: String) -> String {
        guard yyyymmdd.count == 8 else { return yyyymmdd }
        let i1 = yyyymmdd.index(yyyymmdd.startIndex, offsetBy: 4)
        let i2 = yyyymmdd.index(i1, offsetBy: 2)
        return "\(yyyymmdd[..<i1])-\(yyyymmdd[i1..<i2])-\(yyyymmdd[i2...])"
    }
}
