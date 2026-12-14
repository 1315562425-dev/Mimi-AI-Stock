import Foundation

/// 自选股 6 大单一主分类（每只股票仅归属一个主要分类，避免重复）
public enum WatchlistCategory: String, Codable, CaseIterable, Hashable, Identifiable {
    case safeBuy = "安心买入"
    case waitPullback = "等待回踩"
    case breakoutWatch = "突破观察"
    case potentialWatch = "潜力观察"
    case riskWarning = "风险预警"
    case otherWatch = "其他观察"

    public var id: String { rawValue }
}

public enum WatchlistSortMode: String, CaseIterable, Identifiable {
    case addedDesc = "加入时间"
    case scoreDesc = "量化评分"
    case codeAsc = "股票代码"

    public var id: String { rawValue }
}

public struct WatchlistClassificationResult: Codable, Equatable {
    public let category: WatchlistCategory
    public let reason: String
    public let keyCondition: String
    public let riskHint: String
    public let quantScore: Double
    public let price: Double
    public let pctChg: Double
    public let dataSource: String
    public let dataUpdatedAt: String
    public let isDataExpired: Bool
}

public struct WatchlistRefreshSummary: Equatable {
    public let refreshedAt: String
    public let dataSource: String
    public let isDataExpired: Bool
    public let successCount: Int
    public let failCount: Int
    public let changedCount: Int
    public let failReasons: [String]
}

public struct WatchlistCenterItem: Codable, Equatable, Identifiable {
    public var id: String { code }
    public let code: String
    public let name: String
    public var primaryCategory: WatchlistCategory
    public var previousCategory: WatchlistCategory?
    public let classificationReason: String
    public let keyCondition: String
    public let riskHint: String
    public let addedSource: String
    public let addedAt: String
    public let updatedAt: String
    public let lastPrice: Double
    public let lastPctChg: Double
    public let lastQuantScore: Double
    public let dataSource: String
    public let dataUpdatedAt: String
    public let isDataExpired: Bool
    public let notes: String
}

public final class WatchlistCenterService {
    private let db: MimiDatabase

    public init(db: MimiDatabase) {
        self.db = db
    }

    /// 纯量化自动分类规则（严禁调用任何大模型；数据不足时绝不强行归入安心买入）
    public static func classify(
        code: String,
        name: String,
        quote: SpotQuote?,
        bars: [DailyBar],
        sectorRank: Int?,
        sectorPct: Double?,
        dataSource: String,
        dataUpdatedAt: String,
        isDataExpired: Bool
    ) -> WatchlistClassificationResult {
        let price = quote?.price ?? bars.last?.close ?? 0
        let pctChg = quote?.pctChg ?? bars.last?.pctChg ?? 0

        let hasMajorRisk = MarketRules.isST(name: name) || name.contains("退")
        if hasMajorRisk {
            return WatchlistClassificationResult(
                category: .riskWarning,
                reason: "存在 ST/*ST 或退市风险警示",
                keyCondition: "规避风险，暂不参与",
                riskHint: "退市或ST规则风险",
                quantScore: 0, price: price, pctChg: pctChg,
                dataSource: dataSource, dataUpdatedAt: dataUpdatedAt, isDataExpired: isDataExpired
            )
        }

        guard price > 0, bars.count >= 25, let lastInd = TechnicalIndicators.compute(bars: bars).last else {
            return WatchlistClassificationResult(
                category: .otherWatch,
                reason: bars.count < 25 ? "历史K线不足25日（当前\(bars.count)日），数据不足以完成量化分类" : "行情缺失",
                keyCondition: "等待补充完整行情与K线后再评估",
                riskHint: "数据不足，禁止归入安心买入",
                quantScore: 0, price: price, pctChg: pctChg,
                dataSource: dataSource, dataUpdatedAt: dataUpdatedAt, isDataExpired: true
            )
        }

        let scoreDetail = StockScorer.score(
            code: code, name: name, bars: bars, sectorRank: sectorRank,
            hasFundFlowData: false, minScore: 60.0
        )
        let qScore = scoreDetail.score
        let ma20 = lastInd.ma20 ?? 0
        let high20Prev = lastInd.high20Prev ?? 0
        let vr = lastInd.volRatio5 ?? 1.0
        let plan = TradePlanner.buildPlan(indicatorBar: lastInd)
        let rs20 = lastInd.ret20 ?? 0

        // 1. 风险预警：趋势破坏 / 放量大跌 / 风险扣分高
        if (ma20 > 0 && price < ma20 * 0.96) || (pctChg <= -5.0 && vr >= 1.8) || scoreDetail.subScores.riskDeduct >= 10.0 {
            return WatchlistClassificationResult(
                category: .riskWarning,
                reason: ma20 > 0 && price < ma20 * 0.96
                    ? String(format: "现价 %.2f 跌破 MA20(%.2f) 超过 4%%，趋势破坏", price, ma20)
                    : "短线放量下跌或风险扣分较高，逻辑转弱",
                keyCondition: String(format: "需重新站稳 MA20(%.2f) 上方", ma20),
                riskHint: scoreDetail.riskHints.isEmpty ? "趋势破坏风险" : scoreDetail.riskHints.joined(separator: "；"),
                quantScore: qScore, price: price, pctChg: pctChg,
                dataSource: dataSource, dataUpdatedAt: dataUpdatedAt, isDataExpired: isDataExpired
            )
        }

        // 2. 安心买入：必须严格通过 8 项检查 + 数据未过期 + 买点合理
        let sb = SafeBuyResearchEngine.assess(
            code: code, name: name, indicatorBar: lastInd, tradePlan: plan,
            sectorRank: sectorRank, rsDiffPct: rs20, hasMajorRisk: false,
            quantScore: qScore, sectorPct: sectorPct,
            isDataExpired: isDataExpired, isDataMissing: false, barsCount: bars.count
        )
        if sb.canBuy && !isDataExpired && qScore >= 72.0 {
            return WatchlistClassificationResult(
                category: .safeBuy,
                reason: String(format: "通过安心买入 %d/8 项检查（%@级·%@），量化 %.1f 分", sb.checksPassed, sb.rating, sb.buyMode, qScore),
                keyCondition: String(format: "买入区间 %.2f~%.2f · 止损 %.2f", sb.entryLow, sb.entryHigh, sb.stopLoss),
                riskHint: "交易条件质量达标（不代表保证上涨）",
                quantScore: qScore, price: price, pctChg: pctChg,
                dataSource: dataSource, dataUpdatedAt: dataUpdatedAt, isDataExpired: isDataExpired
            )
        }

        // 3. 等待回踩：趋势与评分尚可，但位置偏高/追高风险
        let biasMa20 = ma20 > 0 ? (price / ma20 - 1.0) * 100.0 : 0.0
        if qScore >= 65.0 && ma20 > 0 && price >= ma20 && (biasMa20 > 7.5 || pctChg >= 5.0 || price > plan.entryHigh * 1.01) {
            return WatchlistClassificationResult(
                category: .waitPullback,
                reason: String(format: "趋势尚可但短期偏离 MA20(%+.1f%%) 偏高，不宜追高", biasMa20),
                keyCondition: String(format: "等待回踩 %.2f ~ %.2f 区间企稳", plan.entryLow, plan.entryHigh),
                riskHint: "追高易遇短线回撤",
                quantScore: qScore, price: price, pctChg: pctChg,
                dataSource: dataSource, dataUpdatedAt: dataUpdatedAt, isDataExpired: isDataExpired
            )
        }

        // 4. 突破观察：接近前20日高点或等待放量突破确认
        if high20Prev > 0 && price >= high20Prev * 0.95 && price <= high20Prev * 1.03 {
            return WatchlistClassificationResult(
                category: .breakoutWatch,
                reason: String(format: "接近 20 日关键压力位 %.2f，等待放量突破确认", high20Prev),
                keyCondition: String(format: "放量(量比≥1.3)站稳 %.2f 上方", high20Prev),
                riskHint: "未放量突破前防假突破回落",
                quantScore: qScore, price: price, pctChg: pctChg,
                dataSource: dataSource, dataUpdatedAt: dataUpdatedAt, isDataExpired: isDataExpired
            )
        }

        // 5. 潜力观察：评分 ≥ 60 且有策略或结构支持
        let hits = SixStrategyEngine.evaluate(indicatorBar: lastInd, sectorRank: sectorRank, sectorPct: sectorPct, hasActiveFlowData: false)
        if qScore >= 60.0 && (!hits.isEmpty || (ma20 > 0 && price >= ma20)) {
            return WatchlistClassificationResult(
                category: .potentialWatch,
                reason: hits.isEmpty
                    ? String(format: "量化 %.1f 分且站稳均线，暂未触发正式买点", qScore)
                    : "触发策略「\(hits.map { $0.strategyName }.joined(separator: "、"))」，继续观察量价确认",
                keyCondition: String(format: "关注 %.2f 支撑与量能配合", max(ma20, plan.entryLow)),
                riskHint: "尚未满足安心买入全部条件",
                quantScore: qScore, price: price, pctChg: pctChg,
                dataSource: dataSource, dataUpdatedAt: dataUpdatedAt, isDataExpired: isDataExpired
            )
        }

        // 6. 其他观察
        return WatchlistClassificationResult(
            category: .otherWatch,
            reason: String(format: "量化 %.1f 分，暂未形成明确突破、回踩或买入条件", qScore),
            keyCondition: "保持跟踪，等待结构改善",
            riskHint: scoreDetail.noBuyReason.isEmpty ? "暂无明显买点" : scoreDetail.noBuyReason,
            quantScore: qScore, price: price, pctChg: pctChg,
            dataSource: dataSource, dataUpdatedAt: dataUpdatedAt, isDataExpired: isDataExpired
        )
    }

    public func addStock(
        code rawCode: String,
        name: String,
        source: String,
        category: WatchlistCategory = .otherWatch,
        quantScore: Double = 0,
        price: Double = 0,
        pctChg: Double = 0,
        reason: String = "手动加入自选，点击「刷新分类」自动评估"
    ) {
        let code = MarketRules.normalizeCode(rawCode)
        guard !code.isEmpty else { return }
        let now = MimiDatabase.nowString()
        let existing = listAll().first { $0.code == code }
        let catsJSON = (try? JSONEncoder().encode([category.rawValue])).flatMap { String(data: $0, encoding: .utf8) } ?? "[\"其他观察\"]"

        let metaDict: [String: Any] = [
            "prev_cat": existing?.primaryCategory.rawValue ?? "",
            "reason": reason,
            "key_cond": existing?.keyCondition ?? "点击刷新分类计算关键条件",
            "risk_hint": existing?.riskHint ?? "",
            "price": price > 0 ? price : (existing?.lastPrice ?? 0),
            "pct_chg": pctChg,
            "source": source,
            "updated_at": now,
            "expired": false
        ]
        let metaStr = (try? JSONSerialization.data(withJSONObject: metaDict)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"

        try? db.execute(
            """
            INSERT INTO user_watchlist(
                code, name, last_score, last_conclusion, last_analyzed_at,
                categories_json, added_source, added_at, notes, last_quant_score, created_at, updated_at
            ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(code) DO UPDATE SET
                name = CASE WHEN excluded.name != '' THEN excluded.name ELSE user_watchlist.name END,
                updated_at = excluded.updated_at
            """,
            params: [
                .text(code), .text(name.isEmpty ? code : name), .double(quantScore), .text(category.rawValue), .text(now),
                .text(catsJSON), .text(source), .text(existing?.addedAt ?? now), .text(metaStr), .double(quantScore),
                .text(existing?.addedAt ?? now), .text(now)
            ]
        )
    }

    public func applyClassification(code rawCode: String, name: String, result: WatchlistClassificationResult) -> Bool {
        let code = MarketRules.normalizeCode(rawCode)
        let existing = listAll().first { $0.code == code }
        let changed = existing != nil && existing!.primaryCategory != result.category
        let now = MimiDatabase.nowString()
        let catsJSON = (try? JSONEncoder().encode([result.category.rawValue])).flatMap { String(data: $0, encoding: .utf8) } ?? "[\"其他观察\"]"
        let metaDict: [String: Any] = [
            "prev_cat": existing?.primaryCategory.rawValue ?? "",
            "reason": result.reason,
            "key_cond": result.keyCondition,
            "risk_hint": result.riskHint,
            "price": result.price,
            "pct_chg": result.pctChg,
            "source": result.dataSource,
            "updated_at": result.dataUpdatedAt,
            "expired": result.isDataExpired
        ]
        let metaStr = (try? JSONSerialization.data(withJSONObject: metaDict)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"

        try? db.execute(
            """
            UPDATE user_watchlist
            SET name = CASE WHEN ? != '' THEN ? ELSE name END,
                categories_json = ?,
                last_score = ?,
                last_quant_score = ?,
                last_conclusion = ?,
                last_analyzed_at = ?,
                notes = ?,
                updated_at = ?
            WHERE code = ?
            """,
            params: [
                .text(name), .text(name), .text(catsJSON),
                .double(result.quantScore), .double(result.quantScore),
                .text(result.category.rawValue), .text(now),
                .text(metaStr), .text(now), .text(code)
            ]
        )
        return changed
    }

    public func updateCategory(code rawCode: String, category: WatchlistCategory) {
        let code = MarketRules.normalizeCode(rawCode)
        let existing = listAll().first { $0.code == code }
        let catsJSON = (try? JSONEncoder().encode([category.rawValue])).flatMap { String(data: $0, encoding: .utf8) } ?? "[\"其他观察\"]"
        let metaDict: [String: Any] = [
            "prev_cat": existing?.primaryCategory.rawValue ?? "",
            "reason": "用户手动调整分类为「\(category.rawValue)」",
            "key_cond": existing?.keyCondition ?? "",
            "risk_hint": existing?.riskHint ?? "",
            "price": existing?.lastPrice ?? 0,
            "pct_chg": existing?.lastPctChg ?? 0,
            "source": existing?.dataSource ?? "手动调整",
            "updated_at": MimiDatabase.nowString(),
            "expired": existing?.isDataExpired ?? false
        ]
        let metaStr = (try? JSONSerialization.data(withJSONObject: metaDict)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        try? db.execute(
            "UPDATE user_watchlist SET categories_json=?, last_conclusion=?, notes=?, updated_at=? WHERE code=?",
            params: [.text(catsJSON), .text(category.rawValue), .text(metaStr), .text(MimiDatabase.nowString()), .text(code)]
        )
    }

    /// 移出自选：仅删除自选记录，严禁删除持仓、成交、研究记录或其他股票池数据
    public func removeStock(code rawCode: String) {
        let code = MarketRules.normalizeCode(rawCode)
        try? db.execute("DELETE FROM user_watchlist WHERE code=?", params: [.text(code)])
    }

    public func listAll() -> [WatchlistCenterItem] {
        let rows = (try? db.query("SELECT * FROM user_watchlist ORDER BY updated_at DESC, id DESC")) ?? []
        let dec = JSONDecoder()
        return rows.compactMap { r in
            guard let code = r["code"] as? String else { return nil }
            let name = (r["name"] as? String) ?? code
            let catsStr = (r["categories_json"] as? String) ?? "[\"其他观察\"]"
            let rawCats = (try? dec.decode([String].self, from: Data(catsStr.utf8))) ?? ["其他观察"]
            let primary = rawCats.compactMap { WatchlistCategory(rawValue: $0) }.first ?? .otherWatch

            let notesStr = (r["notes"] as? String) ?? "{}"
            let meta = (try? JSONSerialization.jsonObject(with: Data(notesStr.utf8)) as? [String: Any]) ?? [:]
            let prevRaw = (meta["prev_cat"] as? String) ?? ""
            let prevCat = WatchlistCategory(rawValue: prevRaw)
            let qScore = (r["last_quant_score"] as? Double) ?? (r["last_score"] as? Double) ?? 0

            return WatchlistCenterItem(
                code: code,
                name: name,
                primaryCategory: primary,
                previousCategory: prevCat == primary ? nil : prevCat,
                classificationReason: (meta["reason"] as? String) ?? "点击「刷新分类」获取最新量化分类依据",
                keyCondition: (meta["key_cond"] as? String) ?? "",
                riskHint: (meta["risk_hint"] as? String) ?? "",
                addedSource: (r["added_source"] as? String) ?? "自选中心",
                addedAt: (r["added_at"] as? String) ?? (r["created_at"] as? String) ?? "",
                updatedAt: (r["updated_at"] as? String) ?? "",
                lastPrice: (meta["price"] as? Double) ?? 0,
                lastPctChg: (meta["pct_chg"] as? Double) ?? 0,
                lastQuantScore: qScore,
                dataSource: (meta["source"] as? String) ?? "--",
                dataUpdatedAt: (meta["updated_at"] as? String) ?? "",
                isDataExpired: (meta["expired"] as? Bool) ?? true,
                notes: notesStr
            )
        }
    }

    public func filter(
        query: String = "",
        category: WatchlistCategory? = nil,
        sortBy: WatchlistSortMode = .addedDesc
    ) -> [WatchlistCenterItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var items = listAll().filter { item in
            let matchQuery = q.isEmpty || item.code.contains(q) || item.name.localizedCaseInsensitiveContains(q)
            let matchCat = category == nil || item.primaryCategory == category!
            return matchQuery && matchCat
        }
        switch sortBy {
        case .addedDesc: items.sort { $0.addedAt > $1.addedAt }
        case .scoreDesc: items.sort { $0.lastQuantScore > $1.lastQuantScore }
        case .codeAsc: items.sort { $0.code < $1.code }
        }
        return items
    }
}
