import Foundation

/// 统一股票池状态（同一股票可拥有多个研究状态，底层仅保存一份实体，禁止互相矛盾的评级）
public enum PoolState: String, Codable, CaseIterable, Hashable, Identifiable {
    case formalPick = "正式精选"
    case safeBuy = "安心买入"
    case potentialWatch = "潜力观察"
    case normalCandidate = "普通候选"
    case backupWatch = "候补观察"
    case top5Watch = "Top5观察"
    case eliminated = "淘汰池"

    public var id: String { rawValue }
}

/// 8维度可解释量化评分明细（初始权重，需经样本外历史回测验证后方可作为正式标准）
public struct QuantDimensionScore: Codable, Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    public let score: Double
    public let maxScore: Double
    public let basis: String
    public let deductions: [String]
    public let missingData: [String]

    public init(
        name: String,
        score: Double,
        maxScore: Double,
        basis: String,
        deductions: [String] = [],
        missingData: [String] = []
    ) {
        self.name = name
        self.score = (score * 10.0).rounded() / 10.0
        self.maxScore = maxScore
        self.basis = basis
        self.deductions = deductions
        self.missingData = missingData
    }
}

public struct QuantScoreReport: Codable, Equatable {
    public let totalScore: Double
    public let dimensions: [QuantDimensionScore]
    public let previousScore: Double?
    public let scoreDelta: Double?
    public let weakestDimension: String
    public let riskDeduction: Double
    public let hardVetoReasons: [String]
    public let isPreliminaryScheme: Bool
    public let calibrationNote: String

    public init(
        totalScore: Double,
        dimensions: [QuantDimensionScore],
        previousScore: Double? = nil,
        riskDeduction: Double = 0,
        hardVetoReasons: [String] = [],
        isPreliminaryScheme: Bool = true,
        calibrationNote: String = "当前权重为初始方案，需经样本外历史回测验证；AI信心分不代表上涨概率"
    ) {
        self.totalScore = (totalScore * 10.0).rounded() / 10.0
        self.dimensions = dimensions
        self.previousScore = previousScore
        if let prev = previousScore {
            self.scoreDelta = ((totalScore - prev) * 10.0).rounded() / 10.0
        } else {
            self.scoreDelta = nil
        }
        let weakest = dimensions.min { ($0.score / max(1, $0.maxScore)) < ($1.score / max(1, $1.maxScore)) }
        self.weakestDimension = weakest.map {
            String(format: "%@（%.1f/%.0f）", $0.name, $0.score, $0.maxScore)
        } ?? "无"
        self.riskDeduction = riskDeduction
        self.hardVetoReasons = hardVetoReasons
        self.isPreliminaryScheme = isPreliminaryScheme
        self.calibrationNote = calibrationNote
    }
}

/// 统一行业与概念映射（禁止通过股票名称或大模型猜测）
public struct IndustryMappingInfo: Codable, Equatable {
    public let primaryIndustry: String
    public let secondaryIndustry: String
    public let concepts: [String]
    public let linkedHotSectors: [String]
    public let intraSectorRank: Int?
    public let source: String
    public let updatedAt: String
    public let isAvailable: Bool

    public init(
        primaryIndustry: String = "",
        secondaryIndustry: String = "",
        concepts: [String] = [],
        linkedHotSectors: [String] = [],
        intraSectorRank: Int? = nil,
        source: String = "",
        updatedAt: String = "",
        isAvailable: Bool = false
    ) {
        self.primaryIndustry = primaryIndustry
        self.secondaryIndustry = secondaryIndustry
        self.concepts = concepts
        self.linkedHotSectors = linkedHotSectors
        self.intraSectorRank = intraSectorRank
        self.source = source
        self.updatedAt = updatedAt
        self.isAvailable = isAvailable
    }

    public static let unavailable = IndustryMappingInfo(
        primaryIndustry: "未接入",
        secondaryIndustry: "未接入",
        concepts: [],
        linkedHotSectors: [],
        intraSectorRank: nil,
        source: "未接入",
        updatedAt: "",
        isAvailable: false
    )
}

/// 统一全市场选股实体（首页、AI选股、Top5、潜力池、安心买入、联合投研共用同一份实体）
public struct UnifiedStockEntity: Codable, Equatable, Identifiable {
    public var id: String { code }
    public let tradeDate: String
    public let code: String
    public let name: String
    public let price: Double
    public let pctChg: Double
    public let amount: Double
    public let turnover: Double?
    public let quantScore: Double
    public let l5Score: Double
    public let scoreReport: QuantScoreReport?
    public let strategySignals: [String]
    public let resonanceCount: Int
    public let candidateRank: Int
    public let poolStates: [PoolState]
    public let isFormalPick: Bool
    public let isTop5: Bool
    public let isPotential: Bool
    public let safeBuyRating: String
    public let safeBuyCanBuy: Bool
    public let riskVetoReason: String
    public let notFormalReason: String
    public let dataSource: String
    public let dataUpdatedAt: String
    public let dataStatus: String
    public let isDataExpired: Bool
    public let isDataMissing: Bool
    public let industryMapping: IndustryMappingInfo
}

/// L5 >= 80 股票逐只追溯结果
public struct L5TraceResult: Codable, Equatable, Identifiable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let existsInUnifiedDB: Bool
    public let l5Score: Double
    public let quantScore: Double
    public let passedFormalPick: Bool
    public let notFormalReason: String
    public let isDataExpired: Bool
    public let isDataMissing: Bool
    public let riskVetoReason: String
}

/// 统一全市场选股数据中心
public enum UnifiedStockDataCenter {
    public static let formalScoreThreshold: Double = 80.0

    public static func build(
        tradeDate: String,
        candidates: [SelectedCandidate],
        strategyHitsByCode: [String: [StrategyHit]],
        safeBuyByCode: [String: SafeBuyAssessment],
        potentialCodes: Set<String>,
        industryByCode: [String: IndustryMappingInfo],
        hotRankMap: [String: Int],
        previousScores: [String: Double],
        dataSource: String,
        dataUpdatedAt: String,
        dataStatus: String,
        isDataExpired: Bool,
        isDataMissingByCode: [String: Bool] = [:],
        quantReportsByCode: [String: QuantScoreReport] = [:]
    ) -> [UnifiedStockEntity] {
        let sorted = candidates.sorted {
            if $0.scoreDetail.score != $1.scoreDetail.score {
                return $0.scoreDetail.score > $1.scoreDetail.score
            }
            return $0.amount > $1.amount
        }

        // 先确定正式精选（最多5只，严格 >= 80 分 + 有策略信号 + 无风险否决 + 数据有效不过期）
        var formalCodes: Set<String> = []
        var formalCount = 0
        for c in sorted {
            let missing = isDataMissingByCode[c.code] ?? (c.close <= 0)
            let veto = riskVetoMessage(for: c, isDataExpired: isDataExpired, isDataMissing: missing)
            let passesFormal = c.scoreDetail.score >= formalScoreThreshold
                && c.scoreDetail.hasSignal
                && veto.isEmpty
                && !isDataExpired
                && !missing
            if passesFormal && formalCount < 5 {
                formalCodes.insert(c.code)
                formalCount += 1
            }
        }

        let top5Codes = Set(sorted.prefix(5).map { $0.code })

        return sorted.enumerated().map { idx, c in
            let rank = idx + 1
            let hits = strategyHitsByCode[c.code] ?? []
            let signalNames = hits.map { $0.strategyName }
            let sb = safeBuyByCode[c.code]
            let isPot = potentialCodes.contains(c.code)
            let isTop5 = top5Codes.contains(c.code)
            let isFormal = formalCodes.contains(c.code)
            let isMissing = isDataMissingByCode[c.code] ?? (c.close <= 0)
            let veto = riskVetoMessage(for: c, isDataExpired: isDataExpired, isDataMissing: isMissing)

            var notFormal = ""
            if !isFormal {
                if !veto.isEmpty {
                    notFormal = "风险否决：\(veto)"
                } else if isDataExpired {
                    notFormal = "行情数据过期，禁止进入正式精选"
                } else if isMissing {
                    notFormal = "行情或K线数据缺失，无法验证"
                } else if c.scoreDetail.score < formalScoreThreshold {
                    notFormal = String(format: "量化评分 %.1f 分未达到 80 分正式精选门槛", c.scoreDetail.score)
                } else if !c.scoreDetail.hasSignal {
                    notFormal = "缺少有效策略触发信号"
                } else {
                    notFormal = "正式精选名额已满（最多5只，按综合评分排序截断）"
                }
            }

            let sbCanBuy = (sb?.canBuy ?? false) && c.scoreDetail.score >= formalScoreThreshold && veto.isEmpty && !isDataExpired && !isMissing
            var states: [PoolState] = []
            if isFormal { states.append(.formalPick) }
            if sbCanBuy { states.append(.safeBuy) }
            if isPot { states.append(.potentialWatch) }
            if isTop5 { states.append(.top5Watch) }
            if !isFormal && c.scoreDetail.score >= 75.0 && veto.isEmpty {
                states.append(.backupWatch)
            }
            if !veto.isEmpty || isMissing {
                states.append(.eliminated)
            } else if states.isEmpty {
                states.append(.normalCandidate)
            }

            let mapping = industryByCode[c.code] ?? {
                if !c.sector.isEmpty {
                    return IndustryMappingInfo(
                        primaryIndustry: c.sector,
                        secondaryIndustry: "",
                        concepts: [],
                        linkedHotSectors: hotRankMap[c.sector] != nil ? [c.sector] : [],
                        intraSectorRank: hotRankMap[c.sector],
                        source: "stock_industry",
                        updatedAt: dataUpdatedAt,
                        isAvailable: true
                    )
                }
                return .unavailable
            }()

            let qReport = quantReportsByCode[c.code]
            let prev = previousScores[c.code]
            let finalReport = qReport ?? QuantScoreReport(
                totalScore: c.scoreDetail.score,
                dimensions: [],
                previousScore: prev,
                riskDeduction: c.scoreDetail.subScores.riskDeduct,
                hardVetoReasons: veto.isEmpty ? [] : [veto]
            )

            return UnifiedStockEntity(
                tradeDate: tradeDate,
                code: c.code,
                name: c.name,
                price: c.close,
                pctChg: c.pctChg,
                amount: c.amount,
                turnover: nil,
                quantScore: c.scoreDetail.score,
                l5Score: c.scoreDetail.score,
                scoreReport: finalReport,
                strategySignals: signalNames,
                resonanceCount: signalNames.count,
                candidateRank: rank,
                poolStates: states,
                isFormalPick: isFormal,
                isTop5: isTop5,
                isPotential: isPot,
                safeBuyRating: sb?.rating ?? "C",
                safeBuyCanBuy: sbCanBuy,
                riskVetoReason: veto,
                notFormalReason: notFormal,
                dataSource: dataSource,
                dataUpdatedAt: dataUpdatedAt,
                dataStatus: dataStatus,
                isDataExpired: isDataExpired,
                isDataMissing: isMissing,
                industryMapping: mapping
            )
        }
    }

    private static func riskVetoMessage(for c: SelectedCandidate, isDataExpired: Bool, isDataMissing: Bool) -> String {
        var reasons: [String] = []
        if MarketRules.isST(name: c.name) { reasons.append("ST/*ST风险") }
        if c.name.contains("退") { reasons.append("退市风险警示") }
        if isDataMissing { reasons.append("行情/K线数据缺失") }
        if isDataExpired { reasons.append("行情数据过期") }
        if !c.scoreDetail.noBuyReason.isEmpty {
            reasons.append(c.scoreDetail.noBuyReason)
        }
        return reasons.joined(separator: "；")
    }

    public static func traceL5Stocks(entities: [UnifiedStockEntity]) -> [L5TraceResult] {
        entities.filter { $0.l5Score >= formalScoreThreshold || $0.quantScore >= formalScoreThreshold }
            .map { e in
                L5TraceResult(
                    code: e.code,
                    name: e.name,
                    existsInUnifiedDB: true,
                    l5Score: e.l5Score,
                    quantScore: e.quantScore,
                    passedFormalPick: e.isFormalPick,
                    notFormalReason: e.notFormalReason,
                    isDataExpired: e.isDataExpired,
                    isDataMissing: e.isDataMissing,
                    riskVetoReason: e.riskVetoReason
                )
            }
    }

    public static func save(db: MimiDatabase, tradeDate: String, entities: [UnifiedStockEntity]) {
        let now = MimiDatabase.nowString()
        let enc = JSONEncoder()
        try? db.transaction { exec in
            try exec("DELETE FROM unified_stock_pool WHERE trade_date=?", [.text(tradeDate)])
            for e in entities {
                let dimsJSON = (try? enc.encode(e.scoreReport?.dimensions ?? [])).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
                let sigJSON = (try? enc.encode(e.strategySignals)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
                let statesJSON = (try? enc.encode(e.poolStates.map { $0.rawValue })).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
                let conceptsJSON = (try? enc.encode(e.industryMapping.concepts)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"

                try exec(
                    """
                    INSERT OR REPLACE INTO unified_stock_pool(
                        trade_date, code, name, price, pct_chg, amount, turnover,
                        quant_score, l5_score, score_dimensions_json, score_delta, weakest_dimension,
                        strategy_signals_json, resonance_count, candidate_rank, pool_states_json,
                        is_formal_pick, is_top5, is_potential, safe_buy_rating, safe_buy_can_buy,
                        risk_veto_reason, not_formal_reason, data_source, data_updated_at, data_status,
                        is_data_expired, is_data_missing, sector, primary_industry, secondary_industry,
                        concepts_json, sector_rank, created_at, updated_at
                    ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                    """,
                    [
                        .text(tradeDate), .text(e.code), .text(e.name),
                        .double(e.price), .double(e.pctChg), .double(e.amount),
                        e.turnover.map { .double($0) } ?? .null,
                        .double(e.quantScore), .double(e.l5Score), .text(dimsJSON),
                        e.scoreReport?.scoreDelta.map { .double($0) } ?? .null,
                        .text(e.scoreReport?.weakestDimension ?? ""),
                        .text(sigJSON), .int(Int64(e.resonanceCount)), .int(Int64(e.candidateRank)),
                        .text(statesJSON), .int(e.isFormalPick ? 1 : 0), .int(e.isTop5 ? 1 : 0),
                        .int(e.isPotential ? 1 : 0), .text(e.safeBuyRating), .int(e.safeBuyCanBuy ? 1 : 0),
                        .text(e.riskVetoReason), .text(e.notFormalReason),
                        .text(e.dataSource), .text(e.dataUpdatedAt), .text(e.dataStatus),
                        .int(e.isDataExpired ? 1 : 0), .int(e.isDataMissing ? 1 : 0),
                        .text(e.industryMapping.primaryIndustry), .text(e.industryMapping.primaryIndustry),
                        .text(e.industryMapping.secondaryIndustry), .text(conceptsJSON),
                        e.industryMapping.intraSectorRank.map { .int(Int64($0)) } ?? .null,
                        .text(now), .text(now)
                    ]
                )
            }
        }
    }

    public static func loadLatest(db: MimiDatabase) -> (tradeDate: String, entities: [UnifiedStockEntity]) {
        guard let dateRow = try? db.query("SELECT trade_date FROM unified_stock_pool ORDER BY trade_date DESC LIMIT 1").first,
              let td = dateRow["trade_date"] as? String else {
            return ("", [])
        }
        let rows = (try? db.query("SELECT * FROM unified_stock_pool WHERE trade_date=? ORDER BY candidate_rank ASC", params: [.text(td)])) ?? []
        let dec = JSONDecoder()
        let entities: [UnifiedStockEntity] = rows.compactMap { r in
            guard let code = r["code"] as? String, let name = r["name"] as? String else { return nil }
            let dimsStr = (r["score_dimensions_json"] as? String) ?? "[]"
            let dims = (try? dec.decode([QuantDimensionScore].self, from: Data(dimsStr.utf8))) ?? []
            let sigStr = (r["strategy_signals_json"] as? String) ?? "[]"
            let sigs = (try? dec.decode([String].self, from: Data(sigStr.utf8))) ?? []
            let statesStr = (r["pool_states_json"] as? String) ?? "[]"
            let stateRaw = (try? dec.decode([String].self, from: Data(statesStr.utf8))) ?? []
            let states = stateRaw.compactMap { PoolState(rawValue: $0) }
            let conceptsStr = (r["concepts_json"] as? String) ?? "[]"
            let concepts = (try? dec.decode([String].self, from: Data(conceptsStr.utf8))) ?? []

            let qScore = (r["quant_score"] as? Double) ?? 0
            let delta = r["score_delta"] as? Double
            let prev = delta.map { qScore - $0 }
            let veto = (r["risk_veto_reason"] as? String) ?? ""
            let report = QuantScoreReport(
                totalScore: qScore,
                dimensions: dims,
                previousScore: prev,
                hardVetoReasons: veto.isEmpty ? [] : [veto]
            )
            let pInd = (r["primary_industry"] as? String) ?? ""
            let sInd = (r["secondary_industry"] as? String) ?? ""
            let sRank = (r["sector_rank"] as? Int64).map { Int($0) }
            let mapping = IndustryMappingInfo(
                primaryIndustry: pInd.isEmpty ? "未接入" : pInd,
                secondaryIndustry: sInd,
                concepts: concepts,
                linkedHotSectors: [],
                intraSectorRank: sRank,
                source: pInd.isEmpty ? "未接入" : "unified_stock_pool",
                updatedAt: (r["data_updated_at"] as? String) ?? "",
                isAvailable: !pInd.isEmpty && pInd != "未接入"
            )

            return UnifiedStockEntity(
                tradeDate: td,
                code: code,
                name: name,
                price: (r["price"] as? Double) ?? 0,
                pctChg: (r["pct_chg"] as? Double) ?? 0,
                amount: (r["amount"] as? Double) ?? 0,
                turnover: r["turnover"] as? Double,
                quantScore: qScore,
                l5Score: (r["l5_score"] as? Double) ?? qScore,
                scoreReport: report,
                strategySignals: sigs,
                resonanceCount: Int((r["resonance_count"] as? Int64) ?? Int64(sigs.count)),
                candidateRank: Int((r["candidate_rank"] as? Int64) ?? 0),
                poolStates: states,
                isFormalPick: ((r["is_formal_pick"] as? Int64) ?? 0) == 1,
                isTop5: ((r["is_top5"] as? Int64) ?? 0) == 1,
                isPotential: ((r["is_potential"] as? Int64) ?? 0) == 1,
                safeBuyRating: (r["safe_buy_rating"] as? String) ?? "C",
                safeBuyCanBuy: ((r["safe_buy_can_buy"] as? Int64) ?? 0) == 1,
                riskVetoReason: veto,
                notFormalReason: (r["not_formal_reason"] as? String) ?? "",
                dataSource: (r["data_source"] as? String) ?? "",
                dataUpdatedAt: (r["data_updated_at"] as? String) ?? "",
                dataStatus: (r["data_status"] as? String) ?? "",
                isDataExpired: ((r["is_data_expired"] as? Int64) ?? 0) == 1,
                isDataMissing: ((r["is_data_missing"] as? Int64) ?? 0) == 1,
                industryMapping: mapping
            )
        }
        return (td, entities)
    }
}
