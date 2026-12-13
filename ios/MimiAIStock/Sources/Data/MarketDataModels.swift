import Foundation

public struct DataResult<T> {
    public let items: [T]
    public let source: String
    public let dataset: String
    public let dataType: String      // realtime / delayed / history
    public let fetchedAt: String
    public let ok: Bool
    public let error: String
    public let sourceTime: String
    public let recvTime: String
    public let granularity: String
    public let latencySec: Double?
    public let respMs: Int
    public let statusLabel: String   // 实时 / 延迟 / 历史 / 缺失

    public var isEmpty: Bool { items.isEmpty }
}

public struct SpotQuote: Codable, Equatable {
    public let code: String
    public let name: String
    public let price: Double
    public let pctChg: Double
    public let change: Double
    public let volume: Double        // 股
    public let amount: Double        // 元
    public let high: Double
    public let low: Double
    public let open: Double
    public let prevClose: Double
    public let volumeRatio: Double?
    public let turnover: Double?
    public let pe: Double?
    public let pb: Double?
    public let totalMv: Double?
    public let floatMv: Double?
}

public struct IndexQuote: Codable, Equatable, Identifiable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let price: Double
    public let pctChg: Double
    public let change: Double
    public let amount: Double
}

public struct SectorQuote: Codable, Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    public let boardCode: String
    public let pctChg: Double
    public let turnover: Double?
    public let upCount: Int?
    public let downCount: Int?
    public let leader: String
    public let leaderPct: Double?
}

public struct LHBQuote: Codable, Equatable, Identifiable {
    public var id: String { "\(tradeDate)_\(code)" }
    public let tradeDate: String
    public let code: String
    public let name: String
    public let close: Double
    public let pctChg: Double
    public let netBuy: Double
    public let reason: String
}

public struct ProviderTelemetry: Equatable {
    public var totalRequests: Int = 0
    public var successRequests: Int = 0
    public var outageCount: Int = 0
    public var lastRespMs: Int = 0
    public var lastLatencySec: Double? = nil
    public var lastSourceTime: String = ""
    public var lastRecvTime: String = ""
    public var lastStatus: String = "未知"
    public var lastSource: String = ""
    public var blockedSources: [String: Int] = [:]

    public var successRate: Double {
        totalRequests > 0 ? ((Double(successRequests) / Double(totalRequests) * 1000.0).rounded() / 10.0) : 100.0
    }
}
