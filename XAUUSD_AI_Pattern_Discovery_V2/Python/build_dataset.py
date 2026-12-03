#!/usr/bin/env python3
"""Build the XAUUSD AI V2 pattern dataset from MT5 CSV exports."""
from __future__ import annotations
import argparse
from pathlib import Path
import numpy as np
import pandas as pd

def read_csv(path: Path, required: list[str]) -> pd.DataFrame:
    if not path.is_file():
        raise FileNotFoundError(f"Required file not found: {path}")
    df = pd.read_csv(path)
    missing = sorted(set(required) - set(df.columns))
    if missing:
        raise ValueError(f"{path.name}: missing columns {missing}")
    return df

def empty_result(status: str) -> dict:
    return {
        "first_breakout": "NONE", "reached_2r": False,
        "invalidated_before_2r": False,
        "time_to_first_breakout_sec": np.nan, "time_to_2r_sec": np.nan,
        "max_favourable_move": np.nan, "max_adverse_move": np.nan,
        "observation_ticks": 0, "status": status
    }

def evaluate_path(t_ms: np.ndarray, prices: np.ndarray, start_ms: int,
                  high: float, low: float, pattern_range: float) -> dict:
    """Use first strict boundary breach; test 2R target vs opposite-boundary invalidation."""
    idx = int(np.searchsorted(t_ms, start_ms, side="left"))
    if idx >= len(t_ms):
        return empty_result("NO_POST_PATTERN_TICKS")

    ts = t_ms[idx:]
    px = prices[idx:]
    valid = np.isfinite(px) & (px > 0)
    ts, px = ts[valid], px[valid]
    if not len(px):
        return empty_result("NO_VALID_QUOTES")

    ups = np.flatnonzero(px > high)
    downs = np.flatnonzero(px < low)
    iu = int(ups[0]) if len(ups) else None
    idn = int(downs[0]) if len(downs) else None

    if iu is None and idn is None:
        result = empty_result("RIGHT_CENSORED")
        result["max_price"] = float(px.max())
        result["min_price"] = float(px.min())
        result["observation_ticks"] = int(len(px))
        return result

    if idn is None or (iu is not None and iu < idn):
        direction, first = "BUY", iu
        target, opposite = high + 2.0 * pattern_range, low
    else:
        direction, first = "SELL", idn
        target, opposite = low - 2.0 * pattern_range, high

    tail_px, tail_ts = px[first:], ts[first:]
    if direction == "BUY":
        target_hits = np.flatnonzero(tail_px >= target)
        invalid_hits = np.flatnonzero(tail_px < opposite)
    else:
        target_hits = np.flatnonzero(tail_px <= target)
        invalid_hits = np.flatnonzero(tail_px > opposite)

    it = int(target_hits[0]) if len(target_hits) else None
    iv = int(invalid_hits[0]) if len(invalid_hits) else None
    success = it is not None and (iv is None or it < iv)
    failed = iv is not None and (it is None or iv < it)

    # Measure excursions only until the first terminal event; otherwise to data end.
    stop = min(x for x in (it, iv) if x is not None) if (it is not None or iv is not None) else len(tail_px)-1
    observed = tail_px[:stop+1]
    if direction == "BUY":
        favourable = float(observed.max() - high)
        adverse = float(max(0.0, high - observed.min()))
    else:
        favourable = float(low - observed.min())
        adverse = float(max(0.0, observed.max() - low))

    status = ("SUCCESS_2R" if success else
              "INVALIDATED_BEFORE_2R" if failed else
              "RIGHT_CENSORED_AFTER_BREAKOUT")
    return {
        "first_breakout": direction,
        "reached_2r": bool(success),
        "invalidated_before_2r": bool(failed),
        "time_to_first_breakout_sec": float((tail_ts[0]-start_ms)/1000),
        "time_to_2r_sec": float((tail_ts[it]-start_ms)/1000) if success else np.nan,
        "max_favourable_move": favourable,
        "max_adverse_move": adverse,
        "observation_ticks": int(len(tail_px)),
        "status": status
    }

def candle_features(row: pd.Series, n: int) -> dict:
    o,h,l,c = (float(row[k]) for k in ("open","high","low","close"))
    rng = max(h-l, 1e-12)
    return {
        f"c{n}_body": abs(c-o),
        f"c{n}_signed_body": c-o,
        f"c{n}_range": h-l,
        f"c{n}_upper_wick": h-max(o,c),
        f"c{n}_lower_wick": min(o,c)-l,
        f"c{n}_body_to_range": abs(c-o)/rng,
        f"c{n}_close_location": (c-l)/rng
    }

def build_dataset(folder: Path, prefix: str, output_name: str) -> Path:
    bars = read_csv(folder/f"{prefix}_M15_Bars.csv",
        ["time","open","high","low","close","tick_volume","spread"])
    patterns = read_csv(folder/f"{prefix}_Patterns.csv",
        ["pattern_id","pattern_bars","start_time","end_time",
         "measurement_start_time","pattern_high","pattern_low","range_points"])
    candles = read_csv(folder/f"{prefix}_Pattern_Candles.csv",
        ["pattern_id","bar_time","open","high","low","close"])
    ticks = read_csv(folder/f"{prefix}_Ticks.csv", ["time_msc","bid","ask"])

    # MT5 exports bar times as Unix seconds and tick times as Unix milliseconds.
    patterns["measurement_start_time"] = pd.to_datetime(
        pd.to_numeric(patterns["measurement_start_time"]), unit="s", utc=True)
    candles["bar_time"] = pd.to_datetime(
        pd.to_numeric(candles["bar_time"]), unit="s", utc=True)
    ticks["time_msc"] = pd.to_numeric(ticks["time_msc"], errors="coerce")
    for col in ("bid","ask"):
        ticks[col] = pd.to_numeric(ticks[col], errors="coerce")
    ticks = ticks.dropna(subset=["time_msc"]).sort_values("time_msc")
    ticks = ticks.drop_duplicates("time_msc", keep="last")
    tick_ms = ticks["time_msc"].to_numpy(dtype=np.int64)
    bid = ticks["bid"].to_numpy(dtype=float)
    ask = ticks["ask"].to_numpy(dtype=float)

    candle_groups = {pid:g.sort_values("bar_time")
                     for pid,g in candles.groupby("pattern_id")}
    feature_rows, result_rows = [], []

    for p in patterns.itertuples(index=False):
        high, low = float(p.pattern_high), float(p.pattern_low)
        pattern_range = high-low
        if not np.isfinite(pattern_range) or pattern_range <= 0:
            continue
        start_ms = int(p.measurement_start_time.value // 1_000_000)
        feature = {
            "pattern_id":p.pattern_id, "pattern_bars":int(p.pattern_bars),
            "pattern_start_time":p.start_time,
            "measurement_start_time":p.measurement_start_time.isoformat(),
            "pattern_high":high, "pattern_low":low,
            "pattern_range":pattern_range, "range_points":float(p.range_points),
            "measurement_hour_utc":int(p.measurement_start_time.hour),
            "measurement_weekday_utc":int(p.measurement_start_time.dayofweek)
        }
        group = candle_groups.get(p.pattern_id)
        if group is not None:
            for n, (_, row) in enumerate(group.iterrows(), start=1):
                feature.update(candle_features(row, n))
        feature_rows.append(feature)

        bid_result = evaluate_path(tick_ms, bid, start_ms, high, low, pattern_range)
        ask_result = evaluate_path(tick_ms, ask, start_ms, high, low, pattern_range)
        result = {"pattern_id":p.pattern_id}
        for side, values in (("bid",bid_result),("ask",ask_result)):
            result.update({f"{side}_{k}":v for k,v in values.items()})
        result_rows.append(result)

    output = folder/output_name
    output.mkdir(parents=True, exist_ok=True)
    features = pd.DataFrame(feature_rows)
    outcomes = pd.DataFrame(result_rows)
    features.to_csv(output/"Pattern_Features.csv", index=False)
    outcomes.to_csv(output/"Breakout_Results.csv", index=False)
    merged = features.merge(outcomes, on="pattern_id", how="left")
    merged.select_dtypes(include=[np.number]).corr().to_csv(
        output/"Correlation_Matrix.csv")
    summary = [
        ("patterns_in_export",len(patterns)),
        ("patterns_processed",len(features)),
        ("tick_rows",len(ticks)),
        ("tick_first_time_msc",int(tick_ms[0]) if len(tick_ms) else ""),
        ("tick_last_time_msc",int(tick_ms[-1]) if len(tick_ms) else ""),
        ("bid_2r_successes",int(outcomes["bid_reached_2r"].sum()) if len(outcomes) else 0),
        ("ask_2r_successes",int(outcomes["ask_reached_2r"].sum()) if len(outcomes) else 0)
    ]
    pd.DataFrame(summary,columns=["metric","value"]).to_csv(
        output/"Run_Summary.csv",index=False)
    return output

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--folder", default=".")
    parser.add_argument("--prefix", default="XAUUSD_AI_V2")
    parser.add_argument("--output", default="AI_Output")
    args = parser.parse_args()
    result = build_dataset(Path(args.folder), args.prefix, args.output)
    print(f"Dataset created: {result.resolve()}")

if __name__ == "__main__":
    main()
