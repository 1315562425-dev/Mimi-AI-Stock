import Foundation

public struct ScoredSector: Identifiable, Equatable {
    public var id: String { name }
    public let rank: Int
    public let name: String
    public let pctChg: Double
    public let netInflow: Double?
    public let upCount: Int?
    public let downCount: Int?
    public let leader: String
    public let strength: Double
}

/// 热点板块评分引擎（严格对应 strategies/sectors.py：涨幅50% + 资金净流入分位30% + 涨跌家数比20%）
public enum SectorScoring {

    /// pandas rank(pct=True) 等价实现（平均名次 / N）
    public static func percentileRanks(_ values: [Double]) -> [Double] {
        let n = values.count
        guard n > 0 else { return [] }
        let indexed = values.enumerated().sorted { $0.element < $1.element }
        var ranks = Array(repeating: 0.0, count: n)
        var i = 0
        while i < n {
            var j = i + 1
            while j < n && indexed[j].element == indexed[i].element {
                j += 1
            }
            let avgRank = Double(i + 1 + j) / 2.0 / Double(n)
            for k in i..<j {
                ranks[indexed[k].offset] = avgRank
            }
            i = j
        }
        return ranks
    }

    public static func score(sectors: [SectorQuote], inflowMap: [String: Double] = [:]) -> [ScoredSector] {
        guard !sectors.isEmpty else { return [] }
        let pcts = sectors.map { $0.pctChg }
        let pctScores = percentileRanks(pcts).map { $0 * 50.0 }

        let inflows: [Double?] = sectors.map { inflowMap[$0.name] }
        let hasInflow = inflows.contains { $0 != nil }
        let flowScores: [Double]
        if hasInflow {
            let filled = inflows.map { $0 ?? 0.0 }
            flowScores = percentileRanks(filled).map { $0 * 30.0 }
        } else {
            flowScores = Array(repeating: 15.0, count: sectors.count)
        }

        var scored: [ScoredSector] = []
        for idx in 0..<sectors.count {
            let s = sectors[idx]
            let breadth: Double
            if let up = s.upCount, let dn = s.downCount, (up + dn) > 0 {
                breadth = Double(up) / Double(up + dn) * 20.0
            } else {
                breadth = 10.0
            }
            let strength = ((pctScores[idx] + flowScores[idx] + breadth) * 100.0).rounded() / 100.0
            scored.append(ScoredSector(
                rank: 0,
                name: s.name,
                pctChg: s.pctChg,
                netInflow: inflows[idx],
                upCount: s.upCount,
                downCount: s.downCount,
                leader: s.leader,
                strength: strength
            ))
        }

        return scored.sorted { $0.strength > $1.strength }
            .enumerated()
            .map { idx, item in
                ScoredSector(
                    rank: idx + 1,
                    name: item.name, pctChg: item.pctChg, netInflow: item.netInflow,
                    upCount: item.upCount, downCount: item.downCount, leader: item.leader, strength: item.strength
                )
            }
    }
}
