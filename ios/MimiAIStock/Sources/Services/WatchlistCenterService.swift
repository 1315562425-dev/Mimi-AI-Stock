import Foundation

public enum WatchlistCategory: String, Codable, CaseIterable, Hashable, Identifiable {
    case shortTerm = "短线观察"
    case potential = "潜力关注"
    case sectorLeader = "龙头热点"
    case holdingWatch = "持仓关注"
    case general = "普通自选"

    public var id: String { rawValue }
}

public enum WatchlistSortMode: String, CaseIterable, Identifiable {
    case addedDesc = "加入时间"
    case scoreDesc = "量化评分"
    case codeAsc = "股票代码"

    public var id: String { rawValue }
}

public struct WatchlistCenterItem: Codable, Equatable, Identifiable {
    public var id: String { code }
    public let code: String
    public let name: String
    public var categories: [WatchlistCategory]
    public let addedSource: String
    public let addedAt: String
    public let updatedAt: String
    public let lastQuantScore: Double
    public let lastConclusion: String
    public let notes: String
}

public final class WatchlistCenterService {
    private let db: MimiDatabase

    public init(db: MimiDatabase) {
        self.db = db
    }

    public static func autoCategories(entity: UnifiedStockEntity?, isHeld: Bool) -> [WatchlistCategory] {
        var cats: [WatchlistCategory] = []
        if isHeld { cats.append(.holdingWatch) }
        if let e = entity {
            if e.isTop5 || e.isFormalPick { cats.append(.shortTerm) }
            if e.isPotential { cats.append(.potential) }
            if let r = e.industryMapping.intraSectorRank, r <= 5 { cats.append(.sectorLeader) }
        }
        if cats.isEmpty { cats.append(.general) }
        return cats
    }

    public func addStock(
        code rawCode: String,
        name: String,
        source: String,
        categories: [WatchlistCategory],
        quantScore: Double = 0,
        conclusion: String = ""
    ) {
        let code = MarketRules.normalizeCode(rawCode)
        guard !code.isEmpty else { return }
        let now = MimiDatabase.nowString()
        let existing = listAll().first { $0.code == code }
        let mergedCats: [WatchlistCategory]
        if let ex = existing {
            var set = Set(ex.categories)
            for c in categories { set.insert(c) }
            mergedCats = WatchlistCategory.allCases.filter { set.contains($0) }
        } else {
            mergedCats = categories.isEmpty ? [.general] : categories
        }
        let catsJSON = (try? JSONEncoder().encode(mergedCats.map { $0.rawValue })).flatMap { String(data: $0, encoding: .utf8) } ?? "[\"普通自选\"]"

        try? db.execute(
            """
            INSERT INTO user_watchlist(
                code, name, last_score, last_conclusion, last_analyzed_at,
                categories_json, added_source, added_at, last_quant_score, created_at, updated_at
            ) VALUES(?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(code) DO UPDATE SET
                name = CASE WHEN excluded.name != '' THEN excluded.name ELSE user_watchlist.name END,
                categories_json = excluded.categories_json,
                last_quant_score = CASE WHEN excluded.last_quant_score > 0 THEN excluded.last_quant_score ELSE user_watchlist.last_quant_score END,
                last_score = CASE WHEN excluded.last_score > 0 THEN excluded.last_score ELSE user_watchlist.last_score END,
                last_conclusion = CASE WHEN excluded.last_conclusion != '' THEN excluded.last_conclusion ELSE user_watchlist.last_conclusion END,
                updated_at = excluded.updated_at
            """,
            params: [
                .text(code), .text(name), .double(quantScore), .text(conclusion), .text(now),
                .text(catsJSON), .text(source), .text(existing?.addedAt ?? now), .double(quantScore),
                .text(existing?.addedAt ?? now), .text(now)
            ]
        )
    }

    /// 移出自选：仅删除自选记录，严禁删除持仓、成交、研究记录或其他股票池数据
    public func removeStock(code rawCode: String) {
        let code = MarketRules.normalizeCode(rawCode)
        try? db.execute("DELETE FROM user_watchlist WHERE code=?", params: [.text(code)])
    }

    public func updateCategories(code rawCode: String, categories: [WatchlistCategory]) {
        let code = MarketRules.normalizeCode(rawCode)
        let finalCats = categories.isEmpty ? [WatchlistCategory.general] : categories
        let catsJSON = (try? JSONEncoder().encode(finalCats.map { $0.rawValue })).flatMap { String(data: $0, encoding: .utf8) } ?? "[\"普通自选\"]"
        try? db.execute(
            "UPDATE user_watchlist SET categories_json=?, updated_at=? WHERE code=?",
            params: [.text(catsJSON), .text(MimiDatabase.nowString()), .text(code)]
        )
    }

    public func listAll() -> [WatchlistCenterItem] {
        let rows = (try? db.query("SELECT * FROM user_watchlist ORDER BY updated_at DESC, id DESC")) ?? []
        let dec = JSONDecoder()
        return rows.compactMap { r in
            guard let code = r["code"] as? String else { return nil }
            let name = (r["name"] as? String) ?? code
            let catsStr = (r["categories_json"] as? String) ?? "[\"普通自选\"]"
            let rawCats = (try? dec.decode([String].self, from: Data(catsStr.utf8))) ?? ["普通自选"]
            let cats = rawCats.compactMap { WatchlistCategory(rawValue: $0) }
            let qScore = (r["last_quant_score"] as? Double) ?? (r["last_score"] as? Double) ?? 0
            return WatchlistCenterItem(
                code: code,
                name: name,
                categories: cats.isEmpty ? [.general] : cats,
                addedSource: (r["added_source"] as? String) ?? "自选中心",
                addedAt: (r["added_at"] as? String) ?? (r["created_at"] as? String) ?? "",
                updatedAt: (r["updated_at"] as? String) ?? "",
                lastQuantScore: qScore,
                lastConclusion: (r["last_conclusion"] as? String) ?? "",
                notes: (r["notes"] as? String) ?? ""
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
            let matchCat = category == nil || item.categories.contains(category!)
            return matchQuery && matchCat
        }
        switch sortBy {
        case .addedDesc:
            items.sort { $0.addedAt > $1.addedAt }
        case .scoreDesc:
            items.sort { $0.lastQuantScore > $1.lastQuantScore }
        case .codeAsc:
            items.sort { $0.code < $1.code }
        }
        return items
    }
}
