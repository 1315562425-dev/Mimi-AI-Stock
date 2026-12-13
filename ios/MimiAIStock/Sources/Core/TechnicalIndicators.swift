import Foundation

/// 历史日线输入结构
public struct DailyBar: Codable, Equatable {
    public let date: String
    public let open: Double
    public let high: Double
    public let low: Double
    public let close: Double
    public let volume: Double
    public let amount: Double
    public let turnover: Double?
    public let pctChg: Double?

    public init(
        date: String,
        open: Double,
        high: Double,
        low: Double,
        close: Double,
        volume: Double,
        amount: Double,
        turnover: Double? = nil,
        pctChg: Double? = nil
    ) {
        self.date = date
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.volume = volume
        self.amount = amount
        self.turnover = turnover
        self.pctChg = pctChg
    }
}

/// 附带技术指标的日线结构（严格对应 strategies/indicators.py）
public struct IndicatorBar: Equatable {
    public let bar: DailyBar
    public let ma5: Double?
    public let ma10: Double?
    public let ma20: Double?
    public let ma60: Double?
    public let volMa5: Double?
    public let volRatio5: Double?
    public let dif: Double?
    public let dea: Double?
    public let macd: Double?
    public let rsi14: Double?
    public let atr14: Double?
    public let k: Double?
    public let d: Double?
    public let j: Double?
    public let bollUp: Double?
    public let bollMid: Double?
    public let bollLow: Double?
    public let high20Prev: Double?
    public let ma20Slope: Double?
    public let ret5: Double?
    public let ret20: Double?
    public let closePos: Double?
    public let pct: Double?
}

/// 纯 Double 技术指标计算器（严格因果，无未来函数，与 pandas 实现对齐）
public enum TechnicalIndicators {

    public static func sma(_ values: [Double?], period: Int) -> [Double?] {
        guard period > 0 else { return Array(repeating: nil, count: values.count) }
        var out = Array<Double?>(repeating: nil, count: values.count)
        guard values.count >= period else { return out }
        for i in (period - 1)..<values.count {
            var sum = 0.0
            var valid = true
            for j in (i - period + 1)...i {
                if let v = values[j], v.isFinite {
                    sum += v
                } else {
                    valid = false
                    break
                }
            }
            if valid {
                out[i] = sum / Double(period)
            }
        }
        return out
    }

    public static func ema(_ values: [Double?], span: Int) -> [Double?] {
        let alpha = 2.0 / Double(span + 1)
        return ewm(values, alpha: alpha, minPeriods: 1)
    }

    /// 对应 pandas ewm(alpha=alpha, adjust=False, min_periods=minPeriods).mean()
    public static func ewm(_ values: [Double?], alpha: Double, minPeriods: Int) -> [Double?] {
        var out = Array<Double?>(repeating: nil, count: values.count)
        var state: Double? = nil
        var count = 0
        for i in 0..<values.count {
            if let v = values[i], v.isFinite {
                count += 1
                if let prev = state {
                    state = alpha * v + (1.0 - alpha) * prev
                } else {
                    state = v
                }
                if count >= minPeriods {
                    out[i] = state
                }
            } else {
                if count >= minPeriods {
                    out[i] = state
                }
            }
        }
        return out
    }

    public static func macd(_ close: [Double?], fast: Int = 12, slow: Int = 26, signal: Int = 9) -> (dif: [Double?], dea: [Double?], hist: [Double?]) {
        let emaFast = ema(close, span: fast)
        let emaSlow = ema(close, span: slow)
        let dif: [Double?] = zip(emaFast, emaSlow).map { f, s in
            guard let f, let s else { return nil }
            return f - s
        }
        let dea = ema(dif, span: signal)
        let hist: [Double?] = zip(dif, dea).map { d1, d2 in
            guard let d1, let d2 else { return nil }
            return (d1 - d2) * 2.0
        }
        return (dif, dea, hist)
    }

    public static func rsi(_ close: [Double?], period: Int = 14) -> [Double?] {
        let n = close.count
        var out = Array<Double?>(repeating: nil, count: n)
        guard n > 1 else { return out }

        var up = Array<Double?>(repeating: nil, count: n)
        var down = Array<Double?>(repeating: nil, count: n)
        for i in 1..<n {
            if let c = close[i], let p = close[i - 1], c.isFinite, p.isFinite {
                let delta = c - p
                up[i] = max(0.0, delta)
                down[i] = max(0.0, -delta)
            }
        }

        let alpha = 1.0 / Double(period)
        let au = ewm(up, alpha: alpha, minPeriods: period)
        let ad = ewm(down, alpha: alpha, minPeriods: period)

        for i in 0..<n {
            guard let u = au[i], let d = ad[i] else { continue }
            if d == 0.0 {
                out[i] = 100.0
            } else {
                let rs = u / d
                out[i] = 100.0 - 100.0 / (1.0 + rs)
            }
        }
        return out
    }

    public static func atr(_ bars: [DailyBar], period: Int = 14) -> [Double?] {
        let n = bars.count
        var tr = Array<Double?>(repeating: nil, count: n)
        for i in 0..<n {
            let hl = bars[i].high - bars[i].low
            if i == 0 {
                tr[i] = hl
            } else {
                let pc = bars[i - 1].close
                let hc = abs(bars[i].high - pc)
                let lc = abs(bars[i].low - pc)
                tr[i] = max(hl, max(hc, lc))
            }
        }
        return ewm(tr, alpha: 1.0 / Double(period), minPeriods: period)
    }

    public static func kdj(_ bars: [DailyBar], period: Int = 9) -> (k: [Double?], d: [Double?], j: [Double?]) {
        let n = bars.count
        var rsv = Array<Double?>(repeating: nil, count: n)
        if n >= period {
            for i in (period - 1)..<n {
                var lowN = Double.infinity
                var highN = -Double.infinity
                for j in (i - period + 1)...i {
                    lowN = min(lowN, bars[j].low)
                    highN = max(highN, bars[j].high)
                }
                let denom = highN - lowN
                if denom != 0.0 {
                    rsv[i] = (bars[i].close - lowN) / denom * 100.0
                }
            }
        }
        let alpha = 1.0 / 3.0 // com = 2 -> alpha = 1 / (1 + 2)
        let k = ewm(rsv, alpha: alpha, minPeriods: 1)
        let d = ewm(k, alpha: alpha, minPeriods: 1)
        let j: [Double?] = zip(k, d).map { kv, dv in
            guard let kv, let dv else { return nil }
            return 3.0 * kv - 2.0 * dv
        }
        return (k, d, j)
    }

    public static func boll(_ close: [Double?], period: Int = 20, k: Double = 2.0) -> (up: [Double?], mid: [Double?], low: [Double?]) {
        let mid = sma(close, period: period)
        let n = close.count
        var up = Array<Double?>(repeating: nil, count: n)
        var low = Array<Double?>(repeating: nil, count: n)
        guard n >= period, period > 1 else { return (up, mid, low) }

        for i in (period - 1)..<n {
            guard let m = mid[i] else { continue }
            var sqSum = 0.0
            var valid = true
            for j in (i - period + 1)...i {
                if let v = close[j], v.isFinite {
                    let diff = v - m
                    sqSum += diff * diff
                } else {
                    valid = false
                    break
                }
            }
            if valid {
                let std = sqrt(sqSum / Double(period - 1)) // pandas ddof=1
                up[i] = m + k * std
                low[i] = m - k * std
            }
        }
        return (up, mid, low)
    }

    /// 按日期升序排序并计算全部技术指标
    public static func compute(bars rawBars: [DailyBar]) -> [IndicatorBar] {
        let sorted = rawBars.sorted { $0.date < $1.date }
        let n = sorted.count
        guard n > 0 else { return [] }

        let closes: [Double?] = sorted.map { $0.close }
        let volumes: [Double?] = sorted.map { $0.volume }

        let ma5 = sma(closes, period: 5)
        let ma10 = sma(closes, period: 10)
        let ma20 = sma(closes, period: 20)
        let ma60 = sma(closes, period: 60)
        let volMa5 = sma(volumes, period: 5)
        let (dif, dea, macdHist) = macd(closes)
        let rsi14 = rsi(closes, period: 14)
        let atr14 = atr(sorted, period: 14)
        let (kArr, dArr, jArr) = kdj(sorted, period: 9)
        let (bollUp, bollMid, bollLow) = boll(closes, period: 20, k: 2.0)

        var out: [IndicatorBar] = []
        out.reserveCapacity(n)

        for i in 0..<n {
            let b = sorted[i]
            let volRatio5: Double? = (i >= 1 && volMa5[i - 1] != nil && volMa5[i - 1]! != 0)
                ? (b.volume / volMa5[i - 1]!)
                : nil

            var high20Prev: Double? = nil
            if i >= 20 {
                var mx = -Double.infinity
                for j in (i - 20)..<i {
                    mx = max(mx, sorted[j].high)
                }
                high20Prev = mx
            }

            let ma20Slope: Double? = (i >= 5 && ma20[i] != nil && ma20[i - 5] != nil && ma20[i - 5]! != 0)
                ? (ma20[i]! / ma20[i - 5]! - 1.0)
                : nil

            let ret5: Double? = (i >= 5 && sorted[i - 5].close != 0)
                ? (b.close / sorted[i - 5].close - 1.0)
                : nil

            let ret20: Double? = (i >= 20 && sorted[i - 20].close != 0)
                ? (b.close / sorted[i - 20].close - 1.0)
                : nil

            let rng = b.high - b.low
            let closePos: Double? = rng > 0 ? (b.close - b.low) / rng : nil

            let pct: Double? = (i >= 1 && sorted[i - 1].close != 0)
                ? ((b.close / sorted[i - 1].close - 1.0) * 100.0)
                : nil

            out.append(IndicatorBar(
                bar: b,
                ma5: ma5[i], ma10: ma10[i], ma20: ma20[i], ma60: ma60[i],
                volMa5: volMa5[i], volRatio5: volRatio5,
                dif: dif[i], dea: dea[i], macd: macdHist[i],
                rsi14: rsi14[i], atr14: atr14[i],
                k: kArr[i], d: dArr[i], j: jArr[i],
                bollUp: bollUp[i], bollMid: bollMid[i], bollLow: bollLow[i],
                high20Prev: high20Prev, ma20Slope: ma20Slope,
                ret5: ret5, ret20: ret20, closePos: closePos, pct: pct
            ))
        }
        return out
    }
}
