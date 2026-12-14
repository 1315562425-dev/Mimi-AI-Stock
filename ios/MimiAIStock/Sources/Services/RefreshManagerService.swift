import Foundation

public enum RefreshChannel: String, CaseIterable, Codable, Identifiable {
    case quotes = "刷新行情"
    case market = "刷新市场"
    case sectors = "刷新板块"
    case screener = "刷新选股"
    case watchlist = "刷新自选"
    case holdings = "刷新持仓"
    case researchData = "刷新研究数据"
    case all = "全部刷新"

    public var id: String { rawValue }
}

public enum RefreshRunState: String, Codable, Equatable {
    case idle = "待刷新"
    case running = "刷新中"
    case success = "成功"
    case failed = "失败"
}

public struct RefreshChannelStatus: Codable, Equatable, Identifiable {
    public var id: String { channel.rawValue }
    public let channel: RefreshChannel
    public var lastRefreshedAt: String
    public var status: RefreshRunState
    public var successCount: Int
    public var failCount: Int
    public var dataSource: String
    public var usedCache: Bool
    public var isExpired: Bool
    public var message: String

    public init(
        channel: RefreshChannel,
        lastRefreshedAt: String = "未刷新",
        status: RefreshRunState = .idle,
        successCount: Int = 0,
        failCount: Int = 0,
        dataSource: String = "--",
        usedCache: Bool = false,
        isExpired: Bool = true,
        message: String = ""
    ) {
        self.channel = channel
        self.lastRefreshedAt = lastRefreshedAt
        self.status = status
        self.successCount = successCount
        self.failCount = failCount
        self.dataSource = dataSource
        self.usedCache = usedCache
        self.isExpired = isExpired
        self.message = message
    }
}

/// 8 类手动刷新控制器（防止重复并发请求，绝不自动调用大模型）
public final class RefreshManagerService {
    private var inFlight: Set<RefreshChannel> = []
    public private(set) var statuses: [RefreshChannel: RefreshChannelStatus] = {
        var dict: [RefreshChannel: RefreshChannelStatus] = [:]
        for ch in RefreshChannel.allCases {
            dict[ch] = RefreshChannelStatus(channel: ch)
        }
        return dict
    }()

    public init() {}

    public func canStart(_ channel: RefreshChannel) -> Bool {
        if inFlight.contains(.all) { return false }
        if channel == .all && !inFlight.isEmpty { return false }
        return !inFlight.contains(channel)
    }

    public func markStarted(_ channel: RefreshChannel) -> Bool {
        guard canStart(channel) else { return false }
        inFlight.insert(channel)
        var st = statuses[channel] ?? RefreshChannelStatus(channel: channel)
        st.status = .running
        st.message = "正在刷新（仅拉取行情/量化，不调用大模型）"
        statuses[channel] = st
        return true
    }

    public func markFinished(
        _ channel: RefreshChannel,
        ok: Bool,
        successCount: Int,
        failCount: Int,
        dataSource: String,
        usedCache: Bool,
        isExpired: Bool,
        message: String = ""
    ) {
        inFlight.remove(channel)
        statuses[channel] = RefreshChannelStatus(
            channel: channel,
            lastRefreshedAt: MimiDatabase.nowString(),
            status: ok ? .success : .failed,
            successCount: successCount,
            failCount: failCount,
            dataSource: dataSource,
            usedCache: usedCache,
            isExpired: isExpired,
            message: message
        )
    }

    public static let dependencyOrder: [RefreshChannel] = [
        .quotes, .market, .sectors, .screener, .watchlist, .holdings, .researchData
    ]
}
