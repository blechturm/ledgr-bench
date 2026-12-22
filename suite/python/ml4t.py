"""ml4t-backtest 0.2.2: its event loop, market orders and result tables.

Its defaults are the plan's rule already: an order placed on one bar fills at
the next bar's open, in whole shares, with no commission and no slippage.
One setting differs from the default, by the maintainer's decision: orders of
one bar fill in the order they were submitted (FIFO), not exits first. With
this strategy's unlimited cash that changes no price, quantity or balance,
only the order in which one bar's fills are listed.
The engine has no indicator of its own for this rule, so the strategy keeps
each asset's last ten closes and averages them, inside every run.
"""
from collections import deque

import numpy as np
import pandas as pd
import polars as pl

import ml4t.backtest as mb
from ml4t.backtest.config import FillOrdering

REUSE = "the Polars price table only; a new DataFeed, Strategy and Engine each run"


def prepare(bars, out):
    prices = pl.DataFrame({
        "timestamp": bars.ts_utc.dt.tz_convert(None).to_numpy(),
        "asset": bars.instrument_id.tolist(),
        **{name: bars[name].to_numpy() for name in ("open", "high", "low", "close", "volume")},
    }).with_columns(pl.col("timestamp").dt.replace_time_zone("UTC")).sort(["timestamp", "asset"])
    return dict(prices=prices, ids=sorted(bars.instrument_id.unique()))


def stamps(column):
    return [stamp.isoformat() for stamp in column.to_list()]


def run(prepared, trace=False):
    ids = prepared["ids"]

    class Crossover(mb.Strategy):
        def __init__(self):
            self.closes = {asset: deque(maxlen=10) for asset in ids}
            self.previous = dict.fromkeys(ids)
            self.scores, self.intent = [], []

        def on_data(self, timestamp, data, context, broker):
            stamp = timestamp.isoformat()
            for asset in ids:
                closes = self.closes[asset]
                closes.append(data[asset]["close"])
                usable = len(closes) == 10
                fast = float(np.mean(list(closes)[-5:])) if len(closes) >= 5 else np.nan
                slow = float(np.mean(closes)) if usable else np.nan
                above = fast > slow if usable else None
                if trace:
                    self.scores.append((stamp, asset, fast, slow))
                previous = self.previous[asset]
                if usable and previous is not None and above != previous:
                    held = broker.get_position(asset) is not None
                    if above and not held:
                        broker.buy(asset, shares=1)
                    elif not above and held:
                        broker.close_position(asset)
                    if trace:
                        self.intent.append((stamp, asset, int(above)))
                self.previous[asset] = above

    strategy = Crossover()
    result = mb.Engine(mb.DataFeed(prices_df=prepared["prices"]), strategy,
        mb.BacktestConfig(initial_cash=1e7, fill_ordering=FillOrdering.FIFO), holdings_sampling="bar").run()
    native = result.to_fills_dataframe().sort("fill_sequence")
    fills = pd.DataFrame(dict(ts_utc=stamps(native["timestamp"]), instrument_id=native["asset"].to_list(),
        qty=native["signed_quantity"].to_numpy(), price=native["price"].to_numpy(),
        fee=native["commission"].to_numpy()))
    state = result.to_portfolio_state_dataframe().filter(pl.col("observation_kind") == "bar")
    equity = pd.DataFrame(dict(ts_utc=stamps(state["timestamp"]), cash=state["cash"].to_numpy(),
        equity=state["equity"].to_numpy()))
    # The engine lists only the assets held at each bar; an asset not listed is not held.
    # A quantity it does list must be a number. Changed 2026-12-22 after review:
    # a listed quantity that was missing would have been read as flat.
    held = result.to_holdings_dataframe()
    held = pd.DataFrame(dict(ts_utc=stamps(held["timestamp"]), instrument_id=held["asset"].to_list(),
        qty=held["quantity"].to_numpy()))
    if not np.isfinite(held.qty.to_numpy(dtype=float)).all():
        raise ValueError("ml4t-backtest listed a holding without a quantity")
    holdings = held.pivot(index="ts_utc", columns="instrument_id", values="qty")
    holdings = holdings.reindex(index=equity.ts_utc, columns=ids).fillna(0.0)
    holdings.index.name = "ts_utc"
    return dict(fills=fills, equity=equity, holdings=holdings.reset_index(),
        scores=pd.DataFrame(strategy.scores, columns=["ts_utc", "instrument_id", "fast", "slow"]) if trace else None,
        intent=pd.DataFrame(strategy.intent, columns=["ts_utc", "instrument_id", "target"]) if trace else None)
