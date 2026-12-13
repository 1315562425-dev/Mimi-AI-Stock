"""策略优化建议引擎（Stage 6）。

严格约束：
- 第一阶段只生成优化建议，严禁自动修改正式策略参数。
- 支持保存策略版本、记录调整原因及回测指标对比。
"""
from __future__ import annotations

import json

import pandas as pd

from backtest.evaluator import StrategyEvaluator
from database.db import Database, now_str


class StrategyOptimizer:
    def __init__(self, db: Database):
        self.db = db
        self.evaluator = StrategyEvaluator(db)

    def generate_suggestions(self, days: int | None = 90) -> str:
        ev = self.evaluator.evaluate(days=days)
        sig_df = self.db.query_df("SELECT * FROM signal_history WHERE track_status IN ('completed','partial')")
        theo = ev["theoretical"]

        lines = [
            f"### 策略优化研究报告（统计周期：{ev['days']} 天，仅提供建议，不自动修改正式参数）\n",
            f"- 历史追踪样本：{theo['tracked']} 只（总信号 {theo['total']}），上涨比例 {theo['up_ratio']:.1f}%，平均收益 {theo['avg_ret']:+.2f}%",
            f"- 按参考买入价模拟胜率：{ev['planned_sim']['win_rate']:.1f}%（净均收益 {ev['planned_sim']['avg_net_ret']:+.2f}%）",
            f"- 模拟账户实际成交：{ev['actual_paper']['trades']} 笔，胜率 {ev['actual_paper']['win_rate']:.1f}%，累计盈亏 {ev['actual_paper']['total_pnl']:+.2f} 元\n",
        ]

        if sig_df.empty:
            lines.append("1. 当前已追踪完成的历史信号样本不足，建议连续运行每日收盘选股并追踪至少 1~2 周后再做权重微调。")
            return "\n".join(lines)

        # 1. 子评分有效性分析
        eff_ret = sig_df["ret_5d"].combine_first(sig_df["ret_3d"]).combine_first(sig_df["ret_1d"])
        sig_df = sig_df.assign(eff_ret=eff_ret).dropna(subset=["eff_ret"])
        wins = sig_df[sig_df["eff_ret"] > 0]
        losses = sig_df[sig_df["eff_ret"] <= 0]

        lines.append("1. 选股条件有效性（盈利 vs 亏损样本平均分）：")
        lines.append(f"   - 盈利组平均评分 {wins['score'].mean():.1f} vs 亏损组 {losses['score'].mean():.1f}" if not wins.empty and not losses.empty else "   - 样本分布单一，暂无法对比")

        # 2. 板块持续性
        sec_df = ev["by_sector"]
        if not sec_df.empty:
            top_s = sec_df.head(3)["sector"].tolist()
            lines.append(f"2. 强势持续性较佳板块：{'、'.join(top_s)}")

        # 3. 假突破与高回撤特征
        sl_rate = (sig_df["hit_sl"] == 1).mean() * 100
        invalid_entry = (sig_df["entry_valid"] == 0).mean() * 100
        lines.append(f"3. 假突破与风险观察：触及止损比例 {sl_rate:.1f}%，次日高开超出买入区间比例 {invalid_entry:.1f}%。")
        if invalid_entry > 30:
            lines.append("   -> 建议：适当收紧追高限制（降低近5日涨幅过大标的权重），避免次日大幅高开无法在合理区间介入。")

        # 4. 盘中预警 vs 收盘选股
        intra = ev["intraday_stats"]
        lines.append(f"4. 盘中预警 vs 收盘选股：盘中异动 {intra['total']} 条（T+1均收益 {intra['avg_ret_t1']:+.2f}%） vs 收盘选股均收益 {theo['avg_ret']:+.2f}%。")
        lines.append("5. 风控提示：以上建议仅供人工审核后在【历史回测】验证，禁止未经回测直接修改正式策略。")
        return "\n".join(lines)

    def save_version(self, version: str, reason: str, params: dict, backtest_metrics: dict | None = None, note: str = "") -> int:
        cur = self.db.execute(
            "INSERT INTO strategy_versions(version,created_at,reason,params,backtest_metrics,note) VALUES(?,?,?,?,?,?)",
            (version, now_str(), reason, json.dumps(params, ensure_ascii=False),
             json.dumps(backtest_metrics or {}, ensure_ascii=False), note),
        )
        return cur.lastrowid

    def list_versions(self) -> pd.DataFrame:
        return self.db.query_df("SELECT * FROM strategy_versions ORDER BY id DESC")
