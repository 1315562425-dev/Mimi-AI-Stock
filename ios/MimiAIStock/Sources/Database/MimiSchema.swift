import Foundation

/// 严格对齐电脑版 database/db.py::SCHEMA 的 27 张表与 6 个索引
public enum MimiSchema {
    public static let expectedTables: [String] = [
        "account", "ai_analysis", "autopilot_alerts", "backtest_runs", "backtest_trades",
        "candidates", "cash_ledger", "daily_bars", "data_log", "equity_curve",
        "events", "index_bars", "intraday_alerts", "kv", "lhb_history",
        "orders", "positions", "reports", "sector_rank", "signal_history",
        "stock_industry", "stock_list", "strategy_versions", "trade_calendar", "trades",
        "user_holdings", "user_trade_actions",
        "price_alerts", "price_alert_history", "experimental_strategies",
        "holding_diagnosis_history", "user_watchlist", "stock_analysis_history", "ai_model_predictions",
        "funnel_pool", "strategy_signals", "potential_pool",
        "safe_buy_research", "joint_research_reports", "ai_provider_metrics",
        "trade_ledger_v2", "trade_reviews_v2", "opening_positions_v2",
        "unified_stock_pool", "ai_research_records", "strategy_weight_history", "sector_heat_snapshots",
        "low_lurk_pool", "low_lurk_history", "ths_momentum_snapshots", "dual_strategy_hits"
    ]

    public static let expectedIndexes: [String] = [
        "idx_bars_code", "idx_intra_date", "idx_orders_status",
        "idx_sig_hist_date", "idx_trades_status", "idx_user_actions_hid",
        "idx_stock_analysis_code",
        "idx_funnel_date", "idx_strat_sig_date", "idx_joint_res_date",
        "idx_trade_ledger_v2_acct", "idx_trade_reviews_v2_acct", "idx_opening_pos_v2_acct",
        "idx_unified_pool_date", "idx_ai_research_code"
    ]

    public static let sql: String = """
    CREATE TABLE IF NOT EXISTS data_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        fetched_at TEXT NOT NULL,
        source TEXT NOT NULL,
        dataset TEXT NOT NULL,
        data_type TEXT,
        rows INTEGER,
        status TEXT,
        message TEXT
    );
    CREATE TABLE IF NOT EXISTS kv (
        key TEXT PRIMARY KEY,
        value TEXT,
        updated_at TEXT
    );
    CREATE TABLE IF NOT EXISTS trade_calendar (
        date TEXT PRIMARY KEY
    );
    CREATE TABLE IF NOT EXISTS stock_list (
        code TEXT PRIMARY KEY,
        name TEXT,
        updated_at TEXT
    );
    CREATE TABLE IF NOT EXISTS stock_industry (
        code TEXT PRIMARY KEY,
        industry TEXT,
        source TEXT,
        updated_at TEXT
    );
    CREATE TABLE IF NOT EXISTS daily_bars (
        code TEXT NOT NULL,
        date TEXT NOT NULL,
        open REAL, high REAL, low REAL, close REAL,
        volume REAL, amount REAL, turnover REAL, pct_chg REAL,
        source TEXT, fetched_at TEXT,
        PRIMARY KEY (code, date)
    );
    CREATE TABLE IF NOT EXISTS index_bars (
        code TEXT NOT NULL,
        date TEXT NOT NULL,
        open REAL, high REAL, low REAL, close REAL, volume REAL, amount REAL,
        source TEXT, fetched_at TEXT,
        PRIMARY KEY (code, date)
    );
    CREATE TABLE IF NOT EXISTS candidates (
        trade_date TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT,
        score REAL,
        rank INTEGER,
        close REAL,
        pct_chg REAL,
        turnover REAL,
        amount REAL,
        sector TEXT,
        signal INTEGER,
        details TEXT,
        created_at TEXT,
        PRIMARY KEY (trade_date, code)
    );
    CREATE TABLE IF NOT EXISTS sector_rank (
        trade_date TEXT NOT NULL,
        kind TEXT NOT NULL,
        name TEXT NOT NULL,
        pct_chg REAL,
        net_inflow REAL,
        up_count INTEGER,
        down_count INTEGER,
        leader TEXT,
        strength REAL,
        rank INTEGER,
        created_at TEXT,
        PRIMARY KEY (trade_date, kind, name)
    );
    CREATE TABLE IF NOT EXISTS ai_analysis (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trade_date TEXT,
        code TEXT,
        name TEXT,
        provider TEXT,
        decision TEXT,
        plan TEXT,
        facts TEXT,
        ai_text TEXT,
        created_at TEXT
    );
    CREATE TABLE IF NOT EXISTS account (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        initial_capital REAL NOT NULL,
        cash REAL NOT NULL,
        frozen REAL NOT NULL,
        created_at TEXT,
        updated_at TEXT
    );
    CREATE TABLE IF NOT EXISTS cash_ledger (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        ts TEXT NOT NULL,
        change REAL NOT NULL,
        frozen_change REAL NOT NULL DEFAULT 0,
        cash_after REAL NOT NULL,
        frozen_after REAL NOT NULL,
        ref_type TEXT,
        ref_id INTEGER,
        note TEXT
    );
    CREATE TABLE IF NOT EXISTS orders (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        created_at TEXT NOT NULL,
        trade_date TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT,
        side TEXT NOT NULL,
        limit_price REAL,
        qty INTEGER NOT NULL,
        frozen_amount REAL DEFAULT 0,
        stop_loss REAL,
        take_profit REAL,
        status TEXT NOT NULL,
        reason TEXT,
        plan TEXT,
        updated_at TEXT,
        note TEXT
    );
    CREATE TABLE IF NOT EXISTS trades (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        code TEXT NOT NULL,
        name TEXT,
        status TEXT NOT NULL,
        buy_time TEXT, buy_date TEXT, buy_price REAL, qty INTEGER,
        buy_fee REAL DEFAULT 0, buy_slippage REAL DEFAULT 0,
        stop_loss REAL, take_profit REAL, init_stop REAL,
        sell_time TEXT, sell_date TEXT, sell_price REAL,
        sell_fee REAL DEFAULT 0, sell_tax REAL DEFAULT 0, sell_slippage REAL DEFAULT 0,
        pnl REAL, pnl_pct REAL,
        buy_reason TEXT, sell_reason TEXT,
        order_id INTEGER,
        review TEXT
    );
    CREATE TABLE IF NOT EXISTS positions (
        code TEXT PRIMARY KEY,
        name TEXT,
        trade_id INTEGER NOT NULL,
        qty INTEGER NOT NULL,
        avail_qty INTEGER NOT NULL,
        cost_price REAL NOT NULL,
        buy_price REAL NOT NULL,
        buy_date TEXT NOT NULL,
        stop_loss REAL,
        take_profit REAL,
        max_hold_days INTEGER,
        last_price REAL,
        prev_close REAL,
        last_update TEXT,
        hold_days INTEGER DEFAULT 0
    );
    CREATE TABLE IF NOT EXISTS equity_curve (
        date TEXT PRIMARY KEY,
        cash REAL, frozen REAL, market_value REAL, total REAL,
        day_pnl REAL, cum_return REAL, drawdown REAL,
        updated_at TEXT
    );
    CREATE TABLE IF NOT EXISTS reports (
        trade_date TEXT PRIMARY KEY,
        content TEXT,
        summary TEXT,
        created_at TEXT
    );
    CREATE TABLE IF NOT EXISTS events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        ts TEXT, level TEXT, message TEXT
    );
    CREATE TABLE IF NOT EXISTS backtest_runs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        created_at TEXT, params TEXT, metrics TEXT, equity TEXT, note TEXT
    );
    CREATE TABLE IF NOT EXISTS backtest_trades (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        run_id INTEGER, code TEXT, name TEXT,
        signal_date TEXT, buy_date TEXT, buy_price REAL, qty INTEGER,
        stop_loss REAL, take_profit REAL,
        sell_date TEXT, sell_price REAL, fees REAL, pnl REAL, pnl_pct REAL, exit_reason TEXT
    );
    CREATE TABLE IF NOT EXISTS intraday_alerts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trade_date TEXT NOT NULL,
        ts TEXT NOT NULL,
        phase TEXT,
        code TEXT NOT NULL,
        name TEXT,
        price REAL,
        pct_chg REAL,
        amount REAL,
        turnover REAL,
        sector TEXT,
        alert_type TEXT NOT NULL,
        score REAL,
        reason TEXT,
        risk_hint TEXT,
        source TEXT,
        data_status TEXT,
        price_t1 REAL, price_t3 REAL, price_t5 REAL,
        ret_t1 REAL, ret_t3 REAL, ret_t5 REAL,
        tracked_at TEXT
    );
    CREATE TABLE IF NOT EXISTS signal_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trade_date TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT,
        sector TEXT,
        rank INTEGER,
        score REAL,
        sub_scores TEXT,
        price REAL,
        amount REAL,
        pct_chg REAL,
        entry_low REAL,
        entry_high REAL,
        stop_loss REAL,
        take_profit REAL,
        hold_days INTEGER DEFAULT 5,
        reason TEXT,
        risk_hint TEXT,
        no_buy_reason TEXT,
        strategy_ver TEXT DEFAULT 'v2.0',
        data_source TEXT,
        data_time TEXT,
        created_at TEXT,
        ret_1d REAL, ret_3d REAL, ret_5d REAL,
        max_gain_5d REAL, max_dd_5d REAL,
        hit_tp INTEGER DEFAULT 0,
        hit_sl INTEGER DEFAULT 0,
        hit_limit_up INTEGER DEFAULT 0,
        hit_limit_down INTEGER DEFAULT 0,
        suspended_days INTEGER DEFAULT 0,
        entry_valid INTEGER,
        track_status TEXT DEFAULT 'pending',
        tracked_at TEXT,
        UNIQUE(trade_date, code)
    );
    CREATE TABLE IF NOT EXISTS strategy_versions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        version TEXT NOT NULL,
        created_at TEXT NOT NULL,
        reason TEXT,
        params TEXT NOT NULL,
        backtest_metrics TEXT,
        note TEXT
    );
    CREATE TABLE IF NOT EXISTS user_holdings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        code TEXT NOT NULL,
        name TEXT,
        buy_price REAL NOT NULL,
        qty INTEGER NOT NULL,
        buy_date TEXT NOT NULL,
        cost_price REAL NOT NULL,
        fees REAL DEFAULT 0,
        strategy_name TEXT DEFAULT '短线精选(1~5日)',
        stop_loss REAL,
        take_profit1 REAL,
        take_profit2 REAL,
        trailing_stop REAL,
        invalid_price REAL,
        plan_days INTEGER DEFAULT 5,
        status TEXT DEFAULT 'open',
        notes TEXT,
        created_at TEXT,
        updated_at TEXT
    );
    CREATE TABLE IF NOT EXISTS autopilot_alerts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        ts TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT,
        category TEXT,
        state_from TEXT,
        state_to TEXT,
        conclusion TEXT,
        price_ref REAL,
        reason TEXT,
        trigger_cond TEXT,
        reverse_cond TEXT,
        risk_hint TEXT,
        next_step TEXT,
        data_source TEXT,
        data_time TEXT,
        data_status TEXT,
        read_flag INTEGER DEFAULT 0
    );
    CREATE TABLE IF NOT EXISTS user_trade_actions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        holding_id INTEGER NOT NULL,
        ts TEXT NOT NULL,
        trade_date TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT,
        action_type TEXT NOT NULL,
        price REAL NOT NULL,
        qty INTEGER NOT NULL,
        fees REAL DEFAULT 0,
        realized_pnl REAL,
        realized_pnl_pct REAL,
        reason TEXT,
        advice_snapshot TEXT
    );
    CREATE INDEX IF NOT EXISTS idx_user_actions_hid ON user_trade_actions(holding_id, id);
    CREATE TABLE IF NOT EXISTS lhb_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trade_date TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT,
        close REAL,
        pct_chg REAL,
        amount REAL,
        buy_amt REAL,
        sell_amt REAL,
        net_buy REAL,
        reason TEXT,
        comment TEXT,
        buy_seats TEXT,
        sell_seats TEXT,
        inst_net REAL DEFAULT 0,
        conclusion TEXT,
        analysis_text TEXT,
        data_source TEXT,
        fetched_at TEXT,
        ret_1d REAL,
        ret_3d REAL,
        ret_5d REAL,
        track_status TEXT DEFAULT 'pending',
        UNIQUE(trade_date, code)
    );
    CREATE INDEX IF NOT EXISTS idx_bars_code ON daily_bars(code, date);
    CREATE INDEX IF NOT EXISTS idx_trades_status ON trades(status);
    CREATE INDEX IF NOT EXISTS idx_orders_status ON orders(status, trade_date);
    CREATE INDEX IF NOT EXISTS idx_sig_hist_date ON signal_history(trade_date, rank);
    CREATE INDEX IF NOT EXISTS idx_intra_date ON intraday_alerts(trade_date, ts);
    CREATE TABLE IF NOT EXISTS price_alerts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        alert_type TEXT NOT NULL,
        target_price REAL DEFAULT 0,
        condition_note TEXT DEFAULT '',
        is_active INTEGER DEFAULT 1,
        is_paused INTEGER DEFAULT 0,
        last_triggered_at TEXT DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS price_alert_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        alert_id INTEGER NOT NULL,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        alert_type TEXT NOT NULL,
        trigger_price REAL DEFAULT 0,
        data_time TEXT DEFAULT '',
        message TEXT NOT NULL,
        triggered_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS experimental_strategies (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        min_score REAL NOT NULL,
        stop_loss_pct REAL NOT NULL,
        take_profit_rr REAL NOT NULL,
        max_hold_days INTEGER NOT NULL,
        in_sample_ret REAL DEFAULT 0,
        out_sample_ret REAL DEFAULT 0,
        out_sample_win_rate REAL DEFAULT 0,
        out_sample_dd REAL DEFAULT 0,
        formal_ret REAL DEFAULT 0,
        created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS holding_diagnosis_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        holding_id INTEGER DEFAULT 0,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        diagnosis_tag TEXT NOT NULL,
        health_score REAL NOT NULL,
        reason TEXT NOT NULL,
        risk_factors TEXT NOT NULL,
        ref_price REAL NOT NULL,
        model_name TEXT NOT NULL,
        analyzed_at TEXT NOT NULL,
        account_type TEXT DEFAULT 'paper'
    );
    CREATE TABLE IF NOT EXISTS user_watchlist (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        code TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        last_score REAL DEFAULT 0,
        last_conclusion TEXT DEFAULT '',
        last_analyzed_at TEXT DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS stock_analysis_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        analyzed_at TEXT NOT NULL,
        trade_date TEXT NOT NULL,
        price REAL NOT NULL,
        quant_score REAL NOT NULL,
        entry_low REAL DEFAULT 0,
        entry_high REAL DEFAULT 0,
        pullback_price REAL DEFAULT 0,
        breakout_price REAL DEFAULT 0,
        stop_loss REAL DEFAULT 0,
        take_profit_1 REAL DEFAULT 0,
        take_profit_2 REAL DEFAULT 0,
        final_conclusion TEXT NOT NULL,
        ai_opinion TEXT DEFAULT '',
        ai_origin TEXT DEFAULT '',
        reasons_summary TEXT DEFAULT '',
        data_source TEXT DEFAULT '',
        data_status TEXT DEFAULT ''
    );
    CREATE INDEX IF NOT EXISTS idx_stock_analysis_code ON stock_analysis_history(code, id DESC);
    CREATE TABLE IF NOT EXISTS ai_model_predictions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trade_date TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        provider TEXT NOT NULL,
        model_id TEXT NOT NULL,
        quant_score REAL DEFAULT 0,
        price_at_pred REAL NOT NULL,
        predicted_direction TEXT NOT NULL,
        stop_loss REAL DEFAULT 0,
        take_profit REAL DEFAULT 0,
        ret_1d REAL,
        ret_3d REAL,
        ret_5d REAL,
        mfe_pct REAL,
        mae_pct REAL,
        is_correct INTEGER,
        plan_triggered INTEGER DEFAULT 0,
        status TEXT DEFAULT 'pending',
        created_at TEXT NOT NULL,
        UNIQUE(trade_date, code, provider)
    );
    CREATE TABLE IF NOT EXISTS funnel_pool (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trade_date TEXT NOT NULL,
        layer INTEGER NOT NULL,
        layer_name TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT,
        score REAL DEFAULT 0,
        strategies TEXT DEFAULT '',
        entered_at TEXT NOT NULL,
        enter_reason TEXT DEFAULT '',
        eliminated_at TEXT DEFAULT '',
        eliminate_reason TEXT DEFAULT '',
        status TEXT DEFAULT 'active'
    );
    CREATE INDEX IF NOT EXISTS idx_funnel_date ON funnel_pool(trade_date, layer);
    CREATE TABLE IF NOT EXISTS strategy_signals (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trade_date TEXT NOT NULL,
        strategy_name TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT,
        price REAL NOT NULL,
        score REAL DEFAULT 0,
        stop_loss REAL DEFAULT 0,
        take_profit REAL DEFAULT 0,
        market_regime TEXT DEFAULT '',
        ret_1d REAL,
        ret_3d REAL,
        ret_5d REAL,
        mfe_pct REAL,
        mae_pct REAL,
        hit_sl INTEGER DEFAULT 0,
        hit_tp INTEGER DEFAULT 0,
        status TEXT DEFAULT 'pending',
        created_at TEXT NOT NULL,
        UNIQUE(trade_date, strategy_name, code)
    );
    CREATE INDEX IF NOT EXISTS idx_strat_sig_date ON strategy_signals(trade_date, strategy_name);
    CREATE TABLE IF NOT EXISTS potential_pool (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trade_date TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT,
        price REAL NOT NULL,
        pattern TEXT DEFAULT '',
        potential_trigger TEXT DEFAULT '',
        watch_zone TEXT DEFAULT '',
        invalid_condition TEXT DEFAULT '',
        risk_factors TEXT DEFAULT '',
        updated_at TEXT NOT NULL,
        UNIQUE(trade_date, code)
    );
    CREATE TABLE IF NOT EXISTS safe_buy_research (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trade_date TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT,
        rating TEXT NOT NULL,
        buy_mode TEXT DEFAULT '',
        checks_passed INTEGER DEFAULT 0,
        checks_json TEXT DEFAULT '{}',
        entry_low REAL DEFAULT 0,
        entry_high REAL DEFAULT 0,
        stop_loss REAL DEFAULT 0,
        take_profit_1 REAL DEFAULT 0,
        take_profit_2 REAL DEFAULT 0,
        reward_risk REAL DEFAULT 0,
        can_buy INTEGER DEFAULT 0,
        pause_reason TEXT DEFAULT '',
        created_at TEXT NOT NULL,
        UNIQUE(trade_date, code)
    );
    CREATE TABLE IF NOT EXISTS joint_research_reports (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trade_date TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT,
        research_mode TEXT NOT NULL,
        enabled_models TEXT NOT NULL,
        judge_model TEXT DEFAULT '',
        verdict TEXT NOT NULL,
        total_tokens INTEGER DEFAULT 0,
        total_cost_usd REAL DEFAULT 0,
        report_json TEXT NOT NULL,
        data_source TEXT DEFAULT '',
        data_timestamp TEXT DEFAULT '',
        ret_1d REAL,
        ret_3d REAL,
        ret_5d REAL,
        created_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_joint_res_date ON joint_research_reports(trade_date, code);
    CREATE TABLE IF NOT EXISTS ai_provider_metrics (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trade_date TEXT NOT NULL,
        provider TEXT NOT NULL,
        model_id TEXT NOT NULL,
        calls INTEGER DEFAULT 0,
        failures INTEGER DEFAULT 0,
        cache_hits INTEGER DEFAULT 0,
        prompt_tokens INTEGER DEFAULT 0,
        completion_tokens INTEGER DEFAULT 0,
        total_tokens INTEGER DEFAULT 0,
        cost_usd REAL DEFAULT 0,
        avg_latency_ms REAL DEFAULT 0,
        last_error TEXT DEFAULT '',
        updated_at TEXT NOT NULL,
        UNIQUE(trade_date, provider, model_id)
    );
    CREATE TABLE IF NOT EXISTS trade_ledger_v2 (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        account_type TEXT NOT NULL DEFAULT 'paper',
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        side TEXT NOT NULL,
        trade_date TEXT NOT NULL,
        trade_time TEXT NOT NULL DEFAULT '09:30:00',
        price REAL NOT NULL,
        qty INTEGER NOT NULL,
        amount REAL NOT NULL,
        commission REAL DEFAULT 0,
        stamp_tax REAL DEFAULT 0,
        other_fees REAL DEFAULT 0,
        total_fees REAL DEFAULT 0,
        realized_pnl REAL DEFAULT 0,
        realized_pnl_pct REAL DEFAULT 0,
        reason TEXT DEFAULT '',
        notes TEXT DEFAULT '',
        linked_signal_id TEXT DEFAULT '',
        linked_safebuy_id TEXT DEFAULT '',
        stop_loss REAL DEFAULT 0,
        take_profit REAL DEFAULT 0,
        review_ai_opinion TEXT DEFAULT '',
        review_actual_trend TEXT DEFAULT '',
        review_followed_plan INTEGER DEFAULT 1,
        review_violated_sl INTEGER DEFAULT 0,
        review_matched_strategy INTEGER DEFAULT 1,
        review_notes TEXT DEFAULT '',
        is_deleted INTEGER DEFAULT 0,
        deleted_at TEXT DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_trade_ledger_v2_acct ON trade_ledger_v2(account_type, is_deleted, trade_date, trade_time);
    CREATE TABLE IF NOT EXISTS trade_reviews_v2 (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        account_type TEXT NOT NULL DEFAULT 'paper',
        linked_trade_id INTEGER DEFAULT 0,
        source_trade_deleted INTEGER DEFAULT 0,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        trade_date TEXT NOT NULL,
        buy_reason TEXT DEFAULT '',
        sell_reason TEXT DEFAULT '',
        ai_opinion TEXT DEFAULT '',
        actual_trend TEXT DEFAULT '',
        followed_plan INTEGER DEFAULT 1,
        violated_sl INTEGER DEFAULT 0,
        matched_strategy INTEGER DEFAULT 1,
        discipline_note TEXT DEFAULT '',
        lesson_summary TEXT DEFAULT '',
        is_deleted INTEGER DEFAULT 0,
        deleted_at TEXT DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_trade_reviews_v2_acct ON trade_reviews_v2(account_type, is_deleted, trade_date);
    CREATE TABLE IF NOT EXISTS opening_positions_v2 (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        account_type TEXT NOT NULL DEFAULT 'paper',
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        qty INTEGER NOT NULL,
        cost_price REAL NOT NULL,
        entry_date TEXT NOT NULL,
        stop_loss REAL DEFAULT 0,
        take_profit REAL DEFAULT 0,
        source_note TEXT DEFAULT '',
        is_deleted INTEGER DEFAULT 0,
        deleted_at TEXT DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_opening_pos_v2_acct ON opening_positions_v2(account_type, is_deleted, code);

    CREATE TABLE IF NOT EXISTS unified_stock_pool (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trade_date TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        price REAL DEFAULT 0,
        pct_chg REAL DEFAULT 0,
        amount REAL DEFAULT 0,
        turnover REAL,
        quant_score REAL DEFAULT 0,
        l5_score REAL DEFAULT 0,
        score_dimensions_json TEXT DEFAULT '[]',
        score_delta REAL,
        weakest_dimension TEXT DEFAULT '',
        strategy_signals_json TEXT DEFAULT '[]',
        resonance_count INTEGER DEFAULT 0,
        candidate_rank INTEGER DEFAULT 0,
        pool_states_json TEXT DEFAULT '[]',
        is_formal_pick INTEGER DEFAULT 0,
        is_top5 INTEGER DEFAULT 0,
        is_potential INTEGER DEFAULT 0,
        safe_buy_rating TEXT DEFAULT '',
        safe_buy_can_buy INTEGER DEFAULT 0,
        risk_veto_reason TEXT DEFAULT '',
        not_formal_reason TEXT DEFAULT '',
        data_source TEXT DEFAULT '',
        data_updated_at TEXT DEFAULT '',
        data_status TEXT DEFAULT '',
        is_data_expired INTEGER DEFAULT 0,
        is_data_missing INTEGER DEFAULT 0,
        sector TEXT DEFAULT '',
        primary_industry TEXT DEFAULT '',
        secondary_industry TEXT DEFAULT '',
        concepts_json TEXT DEFAULT '[]',
        sector_rank INTEGER,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        UNIQUE(trade_date, code)
    );
    CREATE INDEX IF NOT EXISTS idx_unified_pool_date ON unified_stock_pool(trade_date, candidate_rank);

    CREATE TABLE IF NOT EXISTS ai_research_records (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        entry_point TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        research_type TEXT NOT NULL,
        topic TEXT NOT NULL,
        selected_models_json TEXT DEFAULT '[]',
        model_versions_json TEXT DEFAULT '{}',
        call_status_json TEXT DEFAULT '{}',
        data_snapshot_json TEXT DEFAULT '{}',
        content_json TEXT DEFAULT '{}',
        conclusion TEXT DEFAULT '',
        created_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_ai_research_code ON ai_research_records(code, created_at);

    CREATE TABLE IF NOT EXISTS strategy_weight_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        weights_json TEXT NOT NULL,
        validation_note TEXT DEFAULT '',
        oos_return_pct REAL DEFAULT 0,
        created_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS sector_heat_snapshots (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trade_date TEXT NOT NULL,
        kind TEXT NOT NULL,
        board_code TEXT DEFAULT '',
        name TEXT NOT NULL,
        pct_chg REAL DEFAULT 0,
        amount REAL DEFAULT 0,
        up_count INTEGER DEFAULT 0,
        down_count INTEGER DEFAULT 0,
        limit_up_count INTEGER DEFAULT 0,
        sustained_strength REAL DEFAULT 0,
        heat_delta REAL DEFAULT 0,
        leader_code TEXT DEFAULT '',
        leader_name TEXT DEFAULT '',
        is_receding INTEGER DEFAULT 0,
        data_source TEXT DEFAULT '',
        updated_at TEXT NOT NULL,
        UNIQUE(trade_date, kind, name)
    );

    CREATE TABLE IF NOT EXISTS low_lurk_pool (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        code TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        first_found_date TEXT NOT NULL,
        first_found_price REAL NOT NULL,
        latest_price REAL DEFAULT 0,
        latest_pct_chg REAL DEFAULT 0,
        lurk_score REAL DEFAULT 0,
        score_dims_json TEXT DEFAULT '{}',
        stage TEXT NOT NULL DEFAULT '新发现',
        rel_pos_60 REAL,
        rel_pos_120 REAL,
        rel_pos_250 REAL,
        support_price REAL DEFAULT 0,
        resistance_price REAL DEFAULT 0,
        entry_lurk_zone TEXT DEFAULT '',
        entry_breakout_zone TEXT DEFAULT '',
        stop_loss REAL DEFAULT 0,
        tp1 REAL DEFAULT 0,
        tp2 REAL DEFAULT 0,
        reward_risk REAL DEFAULT 0,
        suggested_qty INTEGER DEFAULT 0,
        invalid_condition TEXT DEFAULT '',
        reasons_json TEXT DEFAULT '[]',
        vol_ma_note TEXT DEFAULT '',
        sector_fund_note TEXT DEFAULT '',
        risk_hint TEXT DEFAULT '',
        next_signal TEXT DEFAULT '',
        tracking_days INTEGER DEFAULT 1,
        max_drawdown_pct REAL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'active',
        archive_reason TEXT DEFAULT '',
        data_source TEXT DEFAULT '',
        data_updated_at TEXT DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
    );

    CREATE TABLE IF NOT EXISTS low_lurk_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        code TEXT NOT NULL,
        trade_date TEXT NOT NULL,
        price REAL DEFAULT 0,
        pct_chg REAL DEFAULT 0,
        lurk_score REAL DEFAULT 0,
        stage TEXT DEFAULT '',
        drawdown_from_first_pct REAL DEFAULT 0,
        note TEXT DEFAULT '',
        created_at TEXT NOT NULL,
        UNIQUE(code, trade_date)
    );

    CREATE TABLE IF NOT EXISTS ths_momentum_snapshots (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        trade_date TEXT NOT NULL,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        price REAL DEFAULT 0,
        pct_chg REAL DEFAULT 0,
        float_mv_yi REAL,
        main_inflow_pct REAL,
        dde_net_vol_pct REAL,
        amount REAL DEFAULT 0,
        turnover REAL,
        vol_ratio REAL,
        sector TEXT DEFAULT '',
        ths_data_available INTEGER DEFAULT 0,
        unavailable_reason TEXT DEFAULT '',
        passed_secondary INTEGER DEFAULT 0,
        secondary_note TEXT DEFAULT '',
        is_dual_hit INTEGER DEFAULT 0,
        data_source TEXT DEFAULT '',
        created_at TEXT NOT NULL,
        UNIQUE(trade_date, code)
    );

    CREATE TABLE IF NOT EXISTS dual_strategy_hits (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        code TEXT NOT NULL,
        name TEXT NOT NULL,
        hit_date TEXT NOT NULL,
        lurk_first_date TEXT DEFAULT '',
        lurk_score REAL DEFAULT 0,
        ths_date TEXT DEFAULT '',
        ths_pct_chg REAL DEFAULT 0,
        note TEXT DEFAULT '',
        created_at TEXT NOT NULL,
        UNIQUE(code, hit_date)
    );
    """
}
