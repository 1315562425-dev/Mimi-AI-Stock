import XCTest
@testable import MimiCore

final class MimiTradeSupplementalTests: XCTestCase {

    func testLiveAndPaperReviewsSwipeDeleteUndoAndIsolation() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mimi_rev_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dbPath = tmpDir.appendingPathComponent("rev.db").path

        var liveTradeId: Int64 = 0
        var liveReviewId: Int64 = 0
        var paperReviewId: Int64 = 0

        do {
            let db = try MimiDatabase(path: dbPath)
            let svc = TradeLedgerService(db: db)

            // 1. 实盘买入 + 关联复盘 + 模拟买入 + 关联复盘
            liveTradeId = try svc.addTrade(
                accountType: .live, code: "600519", name: "贵州茅台", side: .buy,
                tradeDate: "2026-12-10", price: 150.0, qty: 100, reason: "实盘突破", asOfDate: "2026-12-14"
            ).recordId
            liveReviewId = try svc.addReview(
                accountType: .live, linkedTradeId: liveTradeId, code: "600519", name: "贵州茅台",
                tradeDate: "2026-12-10", buyReason: "放量突破", lessonSummary: "实盘严守止损"
            )

            let paperTradeId = try svc.addTrade(
                accountType: .paper, code: "000001", name: "平安银行", side: .buy,
                tradeDate: "2026-12-10", price: 10.0, qty: 200, reason: "模拟回踩", asOfDate: "2026-12-14"
            ).recordId
            paperReviewId = try svc.addReview(
                accountType: .paper, linkedTradeId: paperTradeId, code: "000001", name: "平安银行",
                tradeDate: "2026-12-10", buyReason: "缩量回踩", lessonSummary: "模拟按计划执行"
            )

            // 2. 删除独立/关联复盘：绝不影响成交记录、持仓、现金和盈亏
            let liveBefore = svc.replayAccount(accountType: .live, asOfDate: "2026-12-14")
            try svc.softDeleteReview(id: liveReviewId, accountType: .live)
            let liveAfterDelRev = svc.replayAccount(accountType: .live, asOfDate: "2026-12-14")
            XCTAssertEqual(liveAfterDelRev.records.count, liveBefore.records.count)
            XCTAssertEqual(liveAfterDelRev.positions, liveBefore.positions)
            XCTAssertEqual(liveAfterDelRev.dashboard.availableCash, liveBefore.dashboard.availableCash, accuracy: 0.01)
            XCTAssertTrue(svc.fetchReviews(accountType: .live).isEmpty)
            // 模拟账户复盘不受实盘删除影响
            XCTAssertEqual(svc.fetchReviews(accountType: .paper).count, 1)

            // 3. 撤销恢复实盘复盘，并删除模拟复盘
            try svc.restoreReview(id: liveReviewId, accountType: .live)
            XCTAssertEqual(svc.fetchReviews(accountType: .live).count, 1)

            try svc.softDeleteReview(id: paperReviewId, accountType: .paper)
            XCTAssertTrue(svc.fetchReviews(accountType: .paper).isEmpty)
            try svc.restoreReview(id: paperReviewId, accountType: .paper)
            XCTAssertEqual(svc.fetchReviews(accountType: .paper).count, 1)

            // 4. 删除关联成交记录后，复盘记录保留且明确标记 sourceTradeDeleted = true
            _ = try svc.softDeleteTrade(id: liveTradeId, accountType: .live, asOfDate: "2026-12-14")
            let liveReviews = svc.fetchReviews(accountType: .live)
            XCTAssertEqual(liveReviews.count, 1)
            XCTAssertTrue(liveReviews[0].sourceTradeDeleted)

            // 5. 恢复成交记录后，关联标记恢复为 false
            _ = try svc.restoreTrade(id: liveTradeId, accountType: .live, asOfDate: "2026-12-14")
            XCTAssertFalse(svc.fetchReviews(accountType: .live)[0].sourceTradeDeleted)

            // 6. 再次删除模拟复盘，验证重启持久化
            try svc.softDeleteReview(id: paperReviewId, accountType: .paper)
        }

        let reopened = TradeLedgerService(db: try MimiDatabase(path: dbPath))
        XCTAssertTrue(reopened.fetchReviews(accountType: .paper).isEmpty)
        XCTAssertEqual(reopened.fetchReviews(accountType: .live).count, 1)
    }

    func testStockCodeAutoMatchOfflinePrefixReverseAndNotFound() async throws {
        let db = try MimiDatabase(path: ":memory:")
        // 即使网络 repo 为 nil（离线环境），本地基础资料仍能准确匹配
        let lookup = StockLookupService(db: db, repo: nil)

        // 600519 & sh600519 -> 贵州茅台
        if case .matched(let m1) = lookup.searchLocal(query: "600519") {
            XCTAssertEqual(m1.code, "600519")
            XCTAssertEqual(m1.name, "贵州茅台")
            XCTAssertEqual(m1.exchangeLabel, "沪市主板")
        } else {
            XCTFail("600519 应自动匹配 贵州茅台")
        }
        if case .matched(let m1p) = lookup.searchLocal(query: "sh600519") {
            XCTAssertEqual(m1p.name, "贵州茅台")
        } else {
            XCTFail("sh600519 应兼容前缀并匹配 贵州茅台")
        }

        // 000001 -> 平安银行
        if case .matched(let m2) = lookup.searchLocal(query: "000001") {
            XCTAssertEqual(m2.name, "平安银行")
            XCTAssertEqual(m2.exchangeLabel, "深市主板")
        } else {
            XCTFail("000001 应自动匹配 平安银行")
        }

        // 300750 -> 宁德时代
        if case .matched(let m3) = lookup.searchLocal(query: "300750") {
            XCTAssertEqual(m3.name, "宁德时代")
            XCTAssertEqual(m3.exchangeLabel, "创业板")
        } else {
            XCTFail("300750 应自动匹配 宁德时代")
        }

        // 名称反向搜索
        let rev = lookup.searchLocal(query: "宁德")
        if case .candidates(let list) = rev {
            XCTAssertTrue(list.contains { $0.code == "300750" && $0.name == "宁德时代" })
        } else if case .matched(let item) = rev {
            XCTAssertEqual(item.code, "300750")
        } else {
            XCTFail("名称反向搜索应命中 300750 宁德时代")
        }

        // 修改代码后同步更新，不沿用旧名称；不存在的代码明确提示，不编造名称
        let missing = await lookup.resolve(query: "999999")
        if case .notFound(let msg) = missing {
            XCTAssertTrue(msg.contains("999999"))
        } else {
            XCTFail("不存在的代码 999999 不得匹配或编造名称")
        }
    }
}
