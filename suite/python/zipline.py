"""Zipline Reloaded: its own data bundle and order_target workflow.

Daily inputs go into a daily bundle and run in daily mode, as in October.
Changed 2026-12-22, at the maintainer's direction, so that zipline completes
every workload:

- The synthetic calendar is given the input's own date range as its default.
  A calendar zipline builds by name otherwise ends one year from today, and
  the bundle writer refused the long daily inputs.
- An input with several bars per day goes into a minute bundle and runs in
  minute mode. Zipline's result table has one row per day, so in minute mode
  cash, equity and holdings at each bar are read from zipline's own portfolio
  object inside the bar callback. The daily bars zipline also needs for such a
  bundle are aggregated from the minute bars here; the strategy never reads
  them.
"""
import os
from datetime import time
import numpy as np
import pandas as pd
import exchange_calendars as calendars
from exchange_calendars import ExchangeCalendar
from zipline import run_algorithm
from zipline.api import symbol, order_target, set_commission, set_slippage, get_datetime
from zipline.data.bundles import register, ingest
from zipline.finance.commission import PerShare
from zipline.finance.slippage import FixedSlippage

REUSE = "unchanged ingested native daily bundle/calendar; new TradingAlgorithm and portfolio each arm"

class SyntheticWeekdays(ExchangeCalendar):
    name = "LEDGR_SYNTHETIC"
    tz = "UTC"
    open_times = ((None, time(14,30)),)
    close_times = ((None, time(21,0)),)

def prepare(bars, out, auto_close_at_end=False):
    os.environ["ZIPLINE_ROOT"] = str(out / "zipline")
    days = pd.DatetimeIndex(sorted(bars.ts_utc.dt.normalize().unique())).tz_localize(None)
    first, last = days.min()-pd.Timedelta(days=30), days.max()+pd.Timedelta(days=10)
    # Zipline builds the bundle's calendar by name, without bounds. The input's
    # range is therefore the calendar's default range.
    class Bounded(SyntheticWeekdays):
        @classmethod
        def default_start(cls):
            return first
        @classmethod
        def default_end(cls):
            return last
    # Zipline labels a minute bar by its end, so a session's minutes are 14:31 to 21:00.
    calendar = Bounded(side="right")
    calendars.register_calendar_type(calendar.name, Bounded, force=True)
    expected = calendar.sessions_in_range(days.min(),days.max())
    assert expected.equals(days), "calendar/input session keys differ"
    columns = ["open","high","low","close","volume"]
    intraday = len(bars) > len(days) * bars.instrument_id.nunique()
    daily, minute = {}, {}
    for sid,(name,frame) in enumerate(bars.groupby("instrument_id",sort=True)):
        session = frame.ts_utc.dt.normalize().dt.tz_localize(None)
        if intraday:
            minute[sid] = frame.set_index("ts_utc")[columns]
            # The daily bars a minute bundle must carry; the strategy reads minutes only.
            daily[sid] = frame[columns].groupby(session.values).agg(
                dict(open="first",high="max",low="min",close="last",volume="sum"))
        else:
            daily[sid] = frame.set_index(session)[columns]
    if intraday:
        stamps = pd.DatetimeIndex(sorted(bars.ts_utc.unique()))
        assert calendar.sessions_minutes(days.min(),days.max()).equals(stamps), "calendar/input minute keys differ"
    names = sorted(bars.instrument_id.unique())
    def bundle(environ, asset_db_writer, minute_bar_writer, daily_bar_writer,
               adjustment_writer, calendar, start_session, end_session, cache, show_progress, output_dir):
        metadata = pd.DataFrame(dict(symbol=names, start_date=days.min(),end_date=days.max(),
            auto_close_date=days.max()+pd.Timedelta(days=0 if auto_close_at_end else 1),exchange="SYNTHETIC"),index=range(len(names)))
        exchanges = pd.DataFrame(dict(exchange=["SYNTHETIC"],canonical_name=["SYNTHETIC"],country_code=["US"]))
        asset_db_writer.write(equities=metadata,exchanges=exchanges)
        if intraday:
            minute_bar_writer.write(iter(minute.items()),show_progress=False)
        daily_bar_writer.write(iter(daily.items()),show_progress=False)
        adjustment_writer.write()
    register("ledgr_native",bundle,calendar_name=calendar.name,start_session=days.min(),end_session=days.max())
    ingest("ledgr_native",show_progress=False)
    from zipline.utils.calendar_utils import get_calendar
    return dict(names=names,days=days,calendar=get_calendar(calendar.name),intraday=intraday)

def run(prepared, trace=False):
    scores, intent = [], []
    intraday = prepared["intraday"]
    bar = "1m" if intraday else "1d"
    state_rows, held_rows = [], []
    def initialize(context):
        context.assets = [symbol(name) for name in prepared["names"]]
        context.previous = None
        context.count = 0
        set_commission(PerShare(cost=0,min_trade_cost=0))
        set_slippage(FixedSlippage(spread=0))
    def handle_data(context,data):
        context.count += 1
        n = min(context.count,10)
        history = data.history(context.assets,"close",n,bar)
        fast = history.iloc[-5:].mean() if n>=5 else history.iloc[-1]*np.nan
        slow = history.mean() if n>=10 else fast*np.nan
        above = fast>slow if n>=10 else None
        stamp = get_datetime()
        if intraday:
            # Zipline's own account at this bar, after this bar's fills and before this bar's orders.
            state_rows.append((stamp,context.portfolio.cash,context.portfolio.portfolio_value))
            held_rows.extend((stamp,asset.symbol,position.amount) for asset,position in context.portfolio.positions.items())
        if trace:
            scores.extend((stamp,asset.symbol,fast[asset],slow[asset]) for asset in context.assets)
        if above is not None and context.previous is not None:
            for asset in above.index[above != context.previous]:
                order_target(asset,int(above[asset]))
                if trace:
                    intent.append((stamp,asset.symbol,int(above[asset])))
        context.previous = above
    result = run_algorithm(start=prepared["days"].min(),end=prepared["days"].max(),
        initialize=initialize,handle_data=handle_data,capital_base=1e7,bundle="ledgr_native",
        data_frequency="minute" if intraday else "daily",trading_calendar=prepared["calendar"],
        benchmark_returns=pd.Series(0.0,index=prepared["days"]),default_extension=False)
    fill_rows, position_rows = [], []
    for stamp,row in result.iterrows():
        for transaction in row.transactions:
            fill_rows.append((transaction["dt"],transaction["sid"].symbol,
                              transaction["amount"],transaction["price"],transaction.get("commission") or 0.0))
        position_rows.extend((stamp,position["sid"].symbol,position["amount"]) for position in row.positions)
    fills = pd.DataFrame(fill_rows,columns=["ts_utc","instrument_id","qty","price","fee"])
    if intraday:
        holdings = pd.DataFrame(held_rows,columns=["ts_utc","instrument_id","qty"])
        equity = pd.DataFrame(state_rows,columns=["ts_utc","cash","equity"])
    else:
        holdings = pd.DataFrame(position_rows,columns=["ts_utc","instrument_id","qty"])
        equity = pd.DataFrame(dict(ts_utc=result.index,cash=result.ending_cash.values,equity=result.portfolio_value.values))
    return dict(fills=fills,equity=equity,holdings=holdings,
        scores=pd.DataFrame(scores,columns=["ts_utc","instrument_id","fast","slow"]) if trace else None,
        intent=pd.DataFrame(intent,columns=["ts_utc","instrument_id","target"]) if trace else None)

def terminal_probe(bars, out):
    """Native metadata sensitivity witness; no transaction or price is manufactured."""
    subset = bars[bars.instrument_id=="P11"].copy()
    rows, intents = [], []
    for policy, at_end in (("after_end",False),("at_end",True)):
        directory = out / policy
        directory.mkdir()
        native = run(prepare(subset,directory,auto_close_at_end=at_end),trace=True)
        end = pd.to_datetime(native["equity"].ts_utc,utc=True).max()
        holdings = native["holdings"]
        quantity = holdings.loc[pd.to_datetime(holdings.ts_utc,utc=True)==end,"qty"].sum()
        rows.append(dict(auto_close_policy=policy,fills=len(native["fills"]),terminal_quantity=quantity,
                         terminal_cash=native["equity"].cash.iloc[-1],terminal_equity=native["equity"].equity.iloc[-1]))
        intents.append(native["intent"])
        for name,frame in native.items():
            frame.to_csv(directory/(name+".csv"),index=False,float_format="%.17g")
    assert intents[0].equals(intents[1]), "metadata probe must keep the strategy's native intent unchanged"
    assert rows[0]["terminal_quantity"]>0 and rows[1]["terminal_quantity"]==0
    assert rows[1]["fills"]>rows[0]["fills"], "forced liquidation must appear as an actual native transaction"
    pd.DataFrame(rows).to_csv(out/"terminal_probe.csv",index=False,float_format="%.17g")
