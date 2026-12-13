"""策略效果评估引擎单元测试。"""
from __future__ import annotations

from backtest.evaluator import StrategyEvaluator
from database.db import Database


def test_strategy_evaluator_three_returns():
    db = Database(":memory:")
    db.execute(
        "INSERT INTO signal_history(trade_date,code,name,sector,rank,score,price,stop_loss,take_profit,"
        "ret_1d,ret_3d,ret_5d,max_gain_5d,max_dd_5d,hit_tp,hit_sl,entry_valid,track_status) "
        "VALUES('2026-12-01','600001','样本1','半导体',1,85.0,10.0,9.5,11.0,2.0,5.0,8.0,10.5,-1.0,1,0,1,'completed')"
    )
    db.execute(
        "INSERT INTO signal_history(trade_date,code,name,sector,rank,score,price,stop_loss,take_profit,"
        "ret_1d,ret_3d,ret_5d,max_gain_5d,max_dd_5d,hit_tp,hit_sl,entry_valid,track_status) "
        "VALUES('2026-12-01','600002','样本2','煤炭',2,65.0,10.0,9.5,11.0,-1.0,-3.0,-4.0,1.0,-5.5,0,1,1,'completed')"
    )
    db.execute(
        "INSERT INTO trades(code,name,status,buy_date,buy_price,qty,sell_date,sell_price,pnl,pnl_pct) "
        "VALUES('600001','样本1','closed','2026-12-02',10.1,300,'2026-12-05',10.9,220.0,7.2)"
    )

    ev = StrategyEvaluator(db)
    res = ev.evaluate(days=30)
    assert res["theoretical"]["total"] == 2
    assert res["theoretical"]["up_ratio"] == 50.0
    assert res["theoretical"]["avg_ret"] == 2.0
    assert res["planned_sim"]["eligible"] == 2
    assert res["actual_paper"]["trades"] == 1
    assert res["actual_paper"]["total_pnl"] == 220.0
    assert not res["by_score_bucket"].empty
    assert not res["by_sector"].empty
    db.close()
