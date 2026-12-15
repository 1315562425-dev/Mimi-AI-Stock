import Foundation

public enum LowLurkStage: String, Codable, CaseIterable, Identifiable {
    case newlyFound = "新发现"
    case bottomAccumulate = "底部蓄势"
    case persistentLurk = "持续潜伏"
    case structureImproving = "结构改善"
    case launchWarning = "启动预警"
    case launchConfirmed = "启动确认"
    case invalidated = "潜伏失效"

    public var id: String { rawValue }
}

public struct LowLurkScoreDims: Codable, Equatable {
    public let priceAdvantage10: Double
    public let relPosition20: Double
    public let bottomStructure15: Double
    public let volPrice15: Double
    public let maStructure10: Double
    public let sectorStrength10: Double
    public let fundFlow10: Double
    public let catalystFund10: Double

    public var total: Double {
        let s = priceAdvantage10 + relPosition20 + bottomStructure15 + volPrice15 + maStructure10 + sectorStrength10 + fundFlow10 + catalystFund10
        return (s * 10.0).rounded() / 10.0
    }
}

public struct LowLurkItem: Codable, Equatable, Identifiable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let firstFoundDate: String
    public let firstFoundPrice: Double
    public let latestPrice: Double
    public let latestPctChg: Double
    public let lurkScore: Double
    public let scoreDims: LowLurkScoreDims
    public let stage: LowLurkStage
    public let relPos60: Double?
    public let relPos120: Double?
    public let relPos250: Double?
    public let supportPrice: Double
    public let resistancePrice: Double
    public let entryLurkZone: String
    public let entryBreakoutZone: String
    public let stopLoss: Double
    public let tp1: Double
    public let tp2: Double
    public let rewardRisk: Double
    public let suggestedQty: Int
    public let invalidCondition: String
    public let reasons: [String]
    public let volMaNote: String
    public let sectorFundNote: String
    public let riskHint: String
    public let nextSignal: String
    public let trackingDays: Int
    public let maxDrawdownPct: Double
    public let status: String          // "active" | "archived"
    public let archiveReason: String
    public let dataSource: String
    public let dataUpdatedAt: String
}

public struct LowLurkHistoryEntry: Codable, Equatable, Identifiable {
    public var id: String { "\(code)_\(tradeDate)" }
    public let code: String
    public let tradeDate: String
    public let price: Double
    public let pctChg: Double
    public let lurkScore: Double
    public let stage: LowLurkStage
    public let drawdownFromFirstPct: Double
    public let note: String
}

/// 低位启动潜伏策略与长期跟踪引擎（独立 0~100 评分，严禁使用未来函数，不因短期下跌自动删除）
public enum LowLurkEngine {
    public static let entryMinScore: Double = 52.0

    public static func relativePosition(bars: [DailyBar], window: Int) -> Double? {
        guard bars.count >= min(window, 30) else { return nil }
        let slice = Array(bars.suffix(window))
        guard let lo = slice.map({ $0.low }).min(),
              let hi = slice.map({ $0.high }).max(),
              let close = slice.last?.close,
              hi > lo else { return nil }
        return (((close - lo) / (hi - lo)) * 10000.0).rounded() / 100.0
    }

    public static func evaluate(
        code rawCode: String,
        name: String,
        bars: [DailyBar],
        sectorRank: Int? = nil,
        sectorPct: Double? = nil,
        hasFundFlowData: Bool = false,
        hasCatalystData: Bool = false,
        existing: LowLurkItem? = nil,
        totalEquity: Double = 100_000,
        availCash: Double = 100_000,
        dataSource: String = "daily_bars",
        dataUpdatedAt: String = ""
    ) -> LowLurkItem? {
        let code = MarketRules.normalizeCode(rawCode)
        guard bars.count >= 30, let lastBar = bars.last, lastBar.close > 0 else { return nil }
        let isMajorRisk = MarketRules.isST(name: name) || name.contains("退")
        let close = lastBar.close
        let pctChg = lastBar.pctChg ?? 0.0
        let tradeDate = lastBar.date

        let rp60 = relativePosition(bars: bars, window: 60)
        let rp120 = relativePosition(bars: bars, window: 120)
        let rp250 = relativePosition(bars: bars, window: 250)
        let refPos = rp120 ?? rp60 ?? 50.0

        // 排除明显高位（首次发现时若处于 120 日 > 75% 高位或连续大涨则不入池）
        let ret10: Double = bars.count > 10 && bars[bars.count - 11].close > 0
            ? (close / bars[bars.count - 11].close - 1.0) * 100.0 : 0.0
        if existing == nil && (refPos > 75.0 || ret10 > 28.0 || isMajorRisk) {
            return nil
        }

        let inds = TechnicalIndicators.compute(bars: bars)
        guard let lastInd = inds.last else { return nil }
        let ma5 = lastInd.ma5 ?? close
        let ma10 = lastInd.ma10 ?? close
        let ma20 = lastInd.ma20 ?? close
        let ma60 = lastInd.ma60 ?? ma20
        let vr = lastInd.volRatio5 ?? 1.0

        // 1. 绝对股价优势 (10分)：3~20元优先，不设绝对硬上限
        let pScore: Double = (close >= 3.0 && close <= 20.0) ? 10.0 : (close < 3.0 ? 5.0 : (close <= 35.0 ? 6.0 : 3.0))

        // 2. 历史相对位置 (20分)
        let posScore: Double
        if refPos <= 20.0 { posScore = 20.0 }
        else if refPos <= 35.0 { posScore = 17.0 }
        else if refPos <= 50.0 { posScore = 12.0 }
        else if refPos <= 65.0 { posScore = 7.0 }
        else { posScore = 2.0 }

        // 3. 底部结构 (15分)：长期横盘 / 底部震荡 / 底部抬高
        let recent20 = Array(bars.suffix(20))
        let prev20 = bars.count >= 40 ? Array(bars.dropLast(20).suffix(20)) : recent20
        let recentLo = recent20.map { $0.low }.min() ?? close
        let prevLo = prev20.map { $0.low }.min() ?? close
        let higherLows = recentLo >= prevLo * 0.99
        let boxHi = recent20.map { $0.high }.max() ?? close
        let boxAmp = recentLo > 0 ? (boxHi / recentLo - 1.0) * 100.0 : 30.0
        var structScore = 5.0
        var reasons: [String] = []
        if higherLows {
            structScore += 6.0
            reasons.append("底部抬高")
        }
        if boxAmp <= 22.0 {
            structScore += 4.0
            reasons.append("底部区间收敛(\(String(format: "%.1f%%", boxAmp)))")
        }
        structScore = min(15.0, structScore)

        // 4. 成交量和量价变化 (15分)：下跌缩量、反弹放量
        let downBars = recent20.filter { ($0.pctChg ?? 0) < -0.3 }
        let upBars = recent20.filter { ($0.pctChg ?? 0) > 0.3 }
        let avgDownVol = downBars.isEmpty ? 0 : downBars.map { $0.volume }.reduce(0, +) / Double(downBars.count)
        let avgUpVol = upBars.isEmpty ? 0 : upBars.map { $0.volume }.reduce(0, +) / Double(upBars.count)
        var vpScore = 4.0
        if avgUpVol > avgDownVol * 1.15 && avgDownVol > 0 {
            vpScore += 7.0
            reasons.append("反弹放量/下跌缩量")
        }
        if vr >= 1.2 && pctChg > 0 {
            vpScore += 4.0
            reasons.append("温和放量")
        }
        vpScore = min(15.0, vpScore)

        // 5. 均线结构 (10分)：均线收敛与改善
        let spread = max(ma5, max(ma10, ma20)) / max(0.01, min(ma5, min(ma10, ma20))) - 1.0
        var maScore = 3.0
        if spread <= 0.05 {
            maScore += 4.0
            reasons.append("均线收敛")
        }
        if close >= ma20 && ma5 >= ma10 {
            maScore += 3.0
            reasons.append("站稳20日线")
        }
        maScore = min(10.0, maScore)

        // 6. 板块强度 (10分)
        let secScore: Double = sectorRank.map { $0 <= 8 ? 10.0 : ($0 <= 20 ? 6.0 : 2.0) } ?? 0.0
        if let sr = sectorRank, sr <= 15 {
            reasons.append("板块热度第\(sr)名")
        }

        // 7 & 8. 资金流向 (10分) & 催化因素/基本面 (10分) — 未接入严禁编造
        let fundScore: Double = hasFundFlowData ? 6.0 : 0.0
        let catScore: Double = hasCatalystData ? 6.0 : 0.0

        let dims = LowLurkScoreDims(
            priceAdvantage10: pScore,
            relPosition20: posScore,
            bottomStructure15: structScore,
            volPrice15: vpScore,
            maStructure10: maScore,
            sectorStrength10: secScore,
            fundFlow10: fundScore,
            catalystFund10: catScore
        )
        let totalScore = dims.total

        if existing == nil && totalScore < entryMinScore {
            return nil
        }

        let firstDate = existing?.firstFoundDate ?? tradeDate
        let firstPrice = existing?.firstFoundPrice ?? close
        let trackDays = (existing?.trackingDays ?? 0) + (existing == nil ? 0 : 1)
        let curDrawdown = firstPrice > 0 ? max(0, ((firstPrice - close) / firstPrice * 10000.0).rounded() / 100.0) : 0
        let maxDD = max(existing?.maxDrawdownPct ?? 0, curDrawdown)

        let support = MarketRules.roundPrice(min(recentLo, ma20 * 0.97))
        let priorBoxHi = bars.dropLast().suffix(20).map { $0.high }.max() ?? close
        let resistance = MarketRules.roundPrice(max(priorBoxHi, lastInd.high20Prev ?? close * 1.05))
        let stopLoss = MarketRules.roundPrice(max(0.01, support * 0.96))
        let tp1 = MarketRules.roundPrice(max(resistance, close * 1.12))
        let tp2 = MarketRules.roundPrice(close + max(0.01, close - stopLoss) * 3.0)
        let rr = (close > stopLoss) ? ((tp1 - close) / (close - stopLoss) * 100.0).rounded() / 100.0 : 0.0
        let qty = TradePlanner.calcPositionSize(totalEquity: totalEquity, availCash: availCash, buyPrice: close, stopLoss: stopLoss)

        // 阶段判定（明确区分正常回撤、底部构筑、结构改善、启动前兆、启动确认、潜伏失效）
        let isValidBreakout = close > resistance * 0.995 && vr >= 1.4 && pctChg >= 2.5
        let isNearResistance = resistance > 0 && close >= resistance * 0.95 && higherLows
        let stage: LowLurkStage
        var status = "active"
        var archiveReason = ""

        if isMajorRisk || (close < stopLoss && vr >= 1.8 && pctChg <= -4.0) {
            stage = .invalidated
            status = "archived"
            archiveReason = isMajorRisk ? "出现ST/退市重大风险" : String(format: "放量跌破深度止损位 %.2f，潜伏逻辑失效", stopLoss)
        } else if isValidBreakout {
            stage = .launchConfirmed
        } else if isNearResistance && (vpScore >= 10 || (sectorRank ?? 99) <= 10) {
            stage = .launchWarning
        } else if close >= ma20 && ma5 >= ma10 && higherLows {
            stage = .structureImproving
        } else if existing != nil {
            stage = trackDays >= 5 ? .persistentLurk : .bottomAccumulate
        } else {
            stage = .newlyFound
        }

        // 回撤10%/15%/20%提示（重评估但不自动删除）
        var riskNotes: [String] = []
        if curDrawdown >= 20.0 {
            riskNotes.append(String(format: "较首次发现回撤%.1f%%(≥20%%)，触发深度逻辑重检，未破坏止损暂保留观察", curDrawdown))
        } else if curDrawdown >= 15.0 {
            riskNotes.append(String(format: "较首次发现回撤%.1f%%(≥15%%)，需关注支撑 %.2f 有效性", curDrawdown, support))
        } else if curDrawdown >= 10.0 {
            riskNotes.append(String(format: "正常回撤%.1f%%(≥10%%)，观察缩量企稳", curDrawdown))
        } else {
            riskNotes.append("处于正常潜伏波动区间")
        }

        let nextSig: String
        switch stage {
        case .launchConfirmed: nextSig = String(format: "已放量突破 %.2f，观察回踩确认或延续性", resistance)
        case .launchWarning: nextSig = String(format: "接近压力 %.2f，等待放量(量比≥1.4)确认启动", resistance)
        case .structureImproving: nextSig = String(format: "均线与结构改善，等待突破 %.2f", resistance)
        case .invalidated: nextSig = "已移入历史档案"
        default: nextSig = String(format: "观察缩量企稳 %.2f 与放量信号", support)
        }

        return LowLurkItem(
            code: code, name: name,
            firstFoundDate: firstDate, firstFoundPrice: firstPrice,
            latestPrice: close, latestPctChg: pctChg,
            lurkScore: totalScore, scoreDims: dims, stage: stage,
            relPos60: rp60, relPos120: rp120, relPos250: rp250,
            supportPrice: support, resistancePrice: resistance,
            entryLurkZone: String(format: "%.2f ~ %.2f", support, MarketRules.roundPrice(ma20)),
            entryBreakoutZone: String(format: "%.2f ~ %.2f", resistance, MarketRules.roundPrice(resistance * 1.03)),
            stopLoss: stopLoss, tp1: tp1, tp2: tp2, rewardRisk: rr, suggestedQty: qty,
            invalidCondition: String(format: "有效跌破 %.2f 元或出现重大风险", stopLoss),
            reasons: reasons.isEmpty ? ["处于历史相对低位(\(String(format: "%.1f%%", refPos)))"] : reasons,
            volMaNote: String(format: "量比 %.2f · MA5 %.2f / MA20 %.2f / MA60 %.2f", vr, ma5, ma20, ma60),
            sectorFundNote: "板块\(sectorRank.map { "第\($0)名" } ?? "未映射") · 资金流\(hasFundFlowData ? "已接入" : "未接入") · 催化\(hasCatalystData ? "已接入" : "未接入")",
            riskHint: riskNotes.joined(separator: "；"),
            nextSignal: nextSig,
            trackingDays: max(1, trackDays),
            maxDrawdownPct: maxDD,
            status: status,
            archiveReason: archiveReason,
            dataSource: dataSource,
            dataUpdatedAt: dataUpdatedAt.isEmpty ? tradeDate : dataUpdatedAt
        )
    }

    public static func upsertPoolAndHistory(db: MimiDatabase, items: [LowLurkItem], tradeDate: String) {
        let now = MimiDatabase.nowString()
        let enc = JSONEncoder()
        try? db.transaction { exec in
            for item in items {
                let dimsJSON = (try? enc.encode(item.scoreDims)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                let reasonsJSON = (try? enc.encode(item.reasons)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
                try exec(
                    """
                    INSERT INTO low_lurk_pool(
                        code, name, first_found_date, first_found_price, latest_price, latest_pct_chg,
                        lurk_score, score_dims_json, stage, rel_pos_60, rel_pos_120, rel_pos_250,
                        support_price, resistance_price, entry_lurk_zone, entry_breakout_zone,
                        stop_loss, tp1, tp2, reward_risk, suggested_qty, invalid_condition,
                        reasons_json, vol_ma_note, sector_fund_note, risk_hint, next_signal,
                        tracking_days, max_drawdown_pct, status, archive_reason, data_source, data_updated_at,
                        created_at, updated_at
                    ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                    ON CONFLICT(code) DO UPDATE SET
                        name = excluded.name,
                        latest_price = excluded.latest_price,
                        latest_pct_chg = excluded.latest_pct_chg,
                        lurk_score = excluded.lurk_score,
                        score_dims_json = excluded.score_dims_json,
                        stage = excluded.stage,
                        rel_pos_60 = excluded.rel_pos_60,
                        rel_pos_120 = excluded.rel_pos_120,
                        rel_pos_250 = excluded.rel_pos_250,
                        support_price = excluded.support_price,
                        resistance_price = excluded.resistance_price,
                        entry_lurk_zone = excluded.entry_lurk_zone,
                        entry_breakout_zone = excluded.entry_breakout_zone,
                        stop_loss = excluded.stop_loss,
                        tp1 = excluded.tp1,
                        tp2 = excluded.tp2,
                        reward_risk = excluded.reward_risk,
                        suggested_qty = excluded.suggested_qty,
                        invalid_condition = excluded.invalid_condition,
                        reasons_json = excluded.reasons_json,
                        vol_ma_note = excluded.vol_ma_note,
                        sector_fund_note = excluded.sector_fund_note,
                        risk_hint = excluded.risk_hint,
                        next_signal = excluded.next_signal,
                        tracking_days = excluded.tracking_days,
                        max_drawdown_pct = excluded.max_drawdown_pct,
                        status = excluded.status,
                        archive_reason = excluded.archive_reason,
                        data_source = excluded.data_source,
                        data_updated_at = excluded.data_updated_at,
                        updated_at = excluded.updated_at
                    """,
                    [
                        .text(item.code), .text(item.name), .text(item.firstFoundDate), .double(item.firstFoundPrice),
                        .double(item.latestPrice), .double(item.latestPctChg), .double(item.lurkScore), .text(dimsJSON),
                        .text(item.stage.rawValue),
                        item.relPos60.map { .double($0) } ?? .null,
                        item.relPos120.map { .double($0) } ?? .null,
                        item.relPos250.map { .double($0) } ?? .null,
                        .double(item.supportPrice), .double(item.resistancePrice),
                        .text(item.entryLurkZone), .text(item.entryBreakoutZone),
                        .double(item.stopLoss), .double(item.tp1), .double(item.tp2), .double(item.rewardRisk),
                        .int(Int64(item.suggestedQty)), .text(item.invalidCondition),
                        .text(reasonsJSON), .text(item.volMaNote), .text(item.sectorFundNote),
                        .text(item.riskHint), .text(item.nextSignal),
                        .int(Int64(item.trackingDays)), .double(item.maxDrawdownPct),
                        .text(item.status), .text(item.archiveReason), .text(item.dataSource), .text(item.dataUpdatedAt),
                        .text(now), .text(now)
                    ]
                )

                let dd = item.firstFoundPrice > 0 ? max(0, ((item.firstFoundPrice - item.latestPrice) / item.firstFoundPrice * 10000.0).rounded() / 100.0) : 0
                try exec(
                    """
                    INSERT OR REPLACE INTO low_lurk_history(
                        code, trade_date, price, pct_chg, lurk_score, stage, drawdown_from_first_pct, note, created_at
                    ) VALUES(?,?,?,?,?,?,?,?,?)
                    """,
                    [
                        .text(item.code), .text(tradeDate), .double(item.latestPrice), .double(item.latestPctChg),
                        .double(item.lurkScore), .text(item.stage.rawValue), .double(dd),
                        .text(item.nextSignal), .text(now)
                    ]
                )
            }
        }
    }

    public static func loadPool(db: MimiDatabase, includeArchived: Bool = false) -> [LowLurkItem] {
        let sql = includeArchived
            ? "SELECT * FROM low_lurk_pool ORDER BY lurk_score DESC, updated_at DESC"
            : "SELECT * FROM low_lurk_pool WHERE status='active' ORDER BY lurk_score DESC, updated_at DESC"
        let rows = (try? db.query(sql)) ?? []
        let dec = JSONDecoder()
        return rows.compactMap { r in
            guard let code = r["code"] as? String, let name = r["name"] as? String else { return nil }
            let dimsStr = (r["score_dims_json"] as? String) ?? "{}"
            let dims = (try? dec.decode(LowLurkScoreDims.self, from: Data(dimsStr.utf8)))
                ?? LowLurkScoreDims(priceAdvantage10: 0, relPosition20: 0, bottomStructure15: 0, volPrice15: 0, maStructure10: 0, sectorStrength10: 0, fundFlow10: 0, catalystFund10: 0)
            let reasonsStr = (r["reasons_json"] as? String) ?? "[]"
            let reasons = (try? dec.decode([String].self, from: Data(reasonsStr.utf8))) ?? []
            let stg = LowLurkStage(rawValue: (r["stage"] as? String) ?? "新发现") ?? .newlyFound
            return LowLurkItem(
                code: code, name: name,
                firstFoundDate: (r["first_found_date"] as? String) ?? "",
                firstFoundPrice: (r["first_found_price"] as? Double) ?? 0,
                latestPrice: (r["latest_price"] as? Double) ?? 0,
                latestPctChg: (r["latest_pct_chg"] as? Double) ?? 0,
                lurkScore: (r["lurk_score"] as? Double) ?? 0,
                scoreDims: dims, stage: stg,
                relPos60: r["rel_pos_60"] as? Double,
                relPos120: r["rel_pos_120"] as? Double,
                relPos250: r["rel_pos_250"] as? Double,
                supportPrice: (r["support_price"] as? Double) ?? 0,
                resistancePrice: (r["resistance_price"] as? Double) ?? 0,
                entryLurkZone: (r["entry_lurk_zone"] as? String) ?? "",
                entryBreakoutZone: (r["entry_breakout_zone"] as? String) ?? "",
                stopLoss: (r["stop_loss"] as? Double) ?? 0,
                tp1: (r["tp1"] as? Double) ?? 0,
                tp2: (r["tp2"] as? Double) ?? 0,
                rewardRisk: (r["reward_risk"] as? Double) ?? 0,
                suggestedQty: Int((r["suggested_qty"] as? Int64) ?? 0),
                invalidCondition: (r["invalid_condition"] as? String) ?? "",
                reasons: reasons,
                volMaNote: (r["vol_ma_note"] as? String) ?? "",
                sectorFundNote: (r["sector_fund_note"] as? String) ?? "",
                riskHint: (r["risk_hint"] as? String) ?? "",
                nextSignal: (r["next_signal"] as? String) ?? "",
                trackingDays: Int((r["tracking_days"] as? Int64) ?? 1),
                maxDrawdownPct: (r["max_drawdown_pct"] as? Double) ?? 0,
                status: (r["status"] as? String) ?? "active",
                archiveReason: (r["archive_reason"] as? String) ?? "",
                dataSource: (r["data_source"] as? String) ?? "",
                dataUpdatedAt: (r["data_updated_at"] as? String) ?? ""
            )
        }
    }

    public static func archiveStock(db: MimiDatabase, code rawCode: String, reason: String) {
        let code = MarketRules.normalizeCode(rawCode)
        try? db.execute(
            "UPDATE low_lurk_pool SET status='archived', archive_reason=?, updated_at=? WHERE code=?",
            params: [.text(reason), .text(MimiDatabase.nowString()), .text(code)]
        )
    }

    public static func restoreStock(db: MimiDatabase, code rawCode: String) {
        let code = MarketRules.normalizeCode(rawCode)
        try? db.execute(
            "UPDATE low_lurk_pool SET status='active', archive_reason='', updated_at=? WHERE code=?",
            params: [.text(MimiDatabase.nowString()), .text(code)]
        )
    }

    public static func loadHistory(db: MimiDatabase, code rawCode: String) -> [LowLurkHistoryEntry] {
        let code = MarketRules.normalizeCode(rawCode)
        let rows = (try? db.query("SELECT * FROM low_lurk_history WHERE code=? ORDER BY trade_date DESC", params: [.text(code)])) ?? []
        return rows.compactMap { r in
            guard let td = r["trade_date"] as? String else { return nil }
            let stg = LowLurkStage(rawValue: (r["stage"] as? String) ?? "新发现") ?? .newlyFound
            return LowLurkHistoryEntry(
                code: code, tradeDate: td,
                price: (r["price"] as? Double) ?? 0,
                pctChg: (r["pct_chg"] as? Double) ?? 0,
                lurkScore: (r["lurk_score"] as? Double) ?? 0,
                stage: stg,
                drawdownFromFirstPct: (r["drawdown_from_first_pct"] as? Double) ?? 0,
                note: (r["note"] as? String) ?? ""
            )
        }
    }
}
