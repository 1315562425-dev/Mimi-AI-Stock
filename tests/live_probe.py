"""实时数据源连通性探测（联网）。用法: python -m tests.live_probe
输出每个数据集的 来源/类型/行数/耗时/错误，用于生成数据源测试报告。"""
from __future__ import annotations

import sys
import time
from datetime import datetime, timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from data.provider import AkShareProvider  # noqa: E402


def main() -> int:
    p = AkShareProvider(retries=1)
    end = datetime.now().strftime("%Y%m%d")
    start = (datetime.now() - timedelta(days=200)).strftime("%Y%m%d")
    checks = [
        ("交易日历", lambda: p.trade_calendar()),
        ("股票列表", lambda: p.stock_list()),
        ("全市场快照", lambda: p.spot()),
        ("个股日线 000001", lambda: p.daily_hist("000001", start, end)),
        ("个股日线 300750", lambda: p.daily_hist("300750", start, end)),
        ("指数快照", lambda: p.index_spot()),
        ("指数日线 000001", lambda: p.index_hist("000001", start, end)),
        ("行业板块", lambda: p.sector_list("industry")),
        ("概念板块", lambda: p.sector_list("concept")),
        ("行业资金流", lambda: p.sector_fund_flow("industry")),
        ("沪深300成分", lambda: p.index_constituents("000300")),
    ]
    failed = 0
    for name, fn in checks:
        t0 = time.time()
        r = fn()
        dt = time.time() - t0
        status = "OK " if r.ok else "FAIL"
        failed += 0 if r.ok else 1
        print(f"[{status}] {name:<16} source={r.source:<10} type={r.data_type:<9} rows={0 if r.empty else len(r.df):<6} {dt:5.1f}s")
        if r.ok:
            print("       columns:", list(r.df.columns)[:12])
            print("       sample :", r.df.tail(1).to_dict("records"))
        else:
            print("       error  :", r.error[:300])
    print(f"\n完成，失败 {failed}/{len(checks)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
