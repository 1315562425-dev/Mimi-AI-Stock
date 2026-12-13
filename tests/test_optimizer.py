"""策略优化建议与版本记录单元测试。"""
from __future__ import annotations

from database.db import Database
from strategies.optimizer import StrategyOptimizer


def test_optimizer_suggestions_and_versions():
    db = Database(":memory:")
    db.execute(
        "INSERT INTO signal_history(trade_date,code,name,sector,rank,score,price,stop_loss,take_profit,"
        "ret_1d,ret_3d,ret_5d,max_gain_5d,max_dd_5d,hit_tp,hit_sl,entry_valid,track_status) "
        "VALUES('2026-12-01','600001','样本1','半导体',1,84.0,10.0,9.5,11.0,2.0,4.0,6.0,8.0,-1.0,1,0,1,'completed')"
    )
    opt = StrategyOptimizer(db)
    txt = opt.generate_suggestions(days=90)
    assert "不自动修改正式参数" in txt
    assert "半导体" in txt

    vid = opt.save_version("v2.1-draft", "测试版本保存", {"min_score": 65}, {"win_rate": 60.0})
    assert vid >= 1
    assert len(opt.list_versions()) == 1
    db.close()
