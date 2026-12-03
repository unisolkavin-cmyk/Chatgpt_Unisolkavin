#!/usr/bin/env python3
"""Build XAUUSD AI V3 features and outcomes using M15 patterns and M1 OHLC."""
from __future__ import annotations
import argparse
from pathlib import Path
import numpy as np
import pandas as pd

def read_csv(path: Path, required: list[str]) -> pd.DataFrame:
    if not path.is_file():
        raise FileNotFoundError(f"Required file not found: {path}")
    df=pd.read_csv(path)
    missing=sorted(set(required)-set(df.columns))
    if missing:
        raise ValueError(f"{path.name}: missing columns {missing}")
    return df

def evaluate_ohlc_path(times, highs, lows, start_time, pattern_high, pattern_low):
    """M1 OHLC labels; same-bar ordering conflicts are explicitly ambiguous."""
    width=pattern_high-pattern_low
    if width<=0:
        return {"direction":"NONE","reached_2r":False,"invalidated_before_2r":False,
                "time_to_breakout_min":np.nan,"time_to_2r_min":np.nan,
                "max_favourable_move":np.nan,"max_adverse_move":np.nan,
                "observation_bars":0,"status":"INVALID_PATTERN_RANGE"}
    i=int(np.searchsorted(times,start_time,side="left"))
    if i>=len(times):
        return empty_result("NO_POST_PATTERN_M1_BARS")
    t=times[i:]; h=highs[i:]; l=lows[i:]
    valid=np.isfinite(h)&np.isfinite(l)
    t,h,l=t[valid],h[valid],l[valid]
    if not len(t):
        return empty_result("NO_VALID_M1_BARS")
    up=h>pattern_high
    down=l<pattern_low
    both=up&down
    first_both=np.flatnonzero(both)
    first_up=np.flatnonzero(up)
    first_down=np.flatnonzero(down)
    candidates=[x[0] for x in (first_up,first_down) if len(x)]
    if not candidates:
        return empty_result("RIGHT_CENSORED")
    first=min(candidates)
    if both[first]:
        return ambiguous_result(len(t),"AMBIGUOUS_FIRST_BREAKOUT")
    direction="BUY" if up[first] else "SELL"
    target=pattern_high+2*width if direction=="BUY" else pattern_low-2*width
    # From the breakout bar onward, OHLC cannot order target and invalidation intrabar.
    for j in range(first,len(t)):
        target_hit=(h[j]>=target) if direction=="BUY" else (l[j]<=target)
        invalid_hit=(l[j]<pattern_low) if direction=="BUY" else (h[j]>pattern_high)
        if target_hit and invalid_hit:
            return {"direction":direction,"reached_2r":False,"invalidated_before_2r":False,
                "time_to_breakout_min":float((t[first]-start_time)/60),
                "time_to_2r_min":np.nan,"max_favourable_move":np.nan,
                "max_adverse_move":np.nan,"observation_bars":int(j-first+1),
                "status":"AMBIGUOUS_TARGET_AND_INVALIDATION_SAME_BAR"}
        if target_hit:
            obs_h=h[first:j+1]; obs_l=l[first:j+1]
            fav=float(np.max(obs_h)-pattern_high) if direction=="BUY" else float(pattern_low-np.min(obs_l))
            adv=float(max(0,pattern_high-np.min(obs_l))) if direction=="BUY" else float(max(0,np.max(obs_h)-pattern_low))
            return {"direction":direction,"reached_2r":True,"invalidated_before_2r":False,
                "time_to_breakout_min":float((t[first]-start_time)/60),
                "time_to_2r_min":float((t[j]-start_time)/60),
                "max_favourable_move":fav,"max_adverse_move":adv,
                "observation_bars":int(j-first+1),"status":"SUCCESS_2R"}
        if invalid_hit:
            obs_h=h[first:j+1]; obs_l=l[first:j+1]
            fav=float(np.max(obs_h)-pattern_high) if direction=="BUY" else float(pattern_low-np.min(obs_l))
            adv=float(max(0,pattern_high-np.min(obs_l))) if direction=="BUY" else float(max(0,np.max(obs_h)-pattern_low))
            return {"direction":direction,"reached_2r":False,"invalidated_before_2r":True,
                "time_to_breakout_min":float((t[first]-start_time)/60),
                "time_to_2r_min":np.nan,"max_favourable_move":fav,
                "max_adverse_move":adv,"observation_bars":int(j-first+1),
                "status":"INVALIDATED_BEFORE_2R"}
    obs_h=h[first:]; obs_l=l[first:]
    fav=float(np.max(obs_h)-pattern_high) if direction=="BUY" else float(pattern_low-np.min(obs_l))
    adv=float(max(0,pattern_high-np.min(obs_l))) if direction=="BUY" else float(max(0,np.max(obs_h)-pattern_low))
    return {"direction":direction,"reached_2r":False,"invalidated_before_2r":False,
        "time_to_breakout_min":float((t[first]-start_time)/60),"time_to_2r_min":np.nan,
        "max_favourable_move":fav,"max_adverse_move":adv,
        "observation_bars":int(len(t)-first),"status":"RIGHT_CENSORED_AFTER_BREAKOUT"}

def empty_result(status):
    return {"direction":"NONE","reached_2r":False,"invalidated_before_2r":False,
        "time_to_breakout_min":np.nan,"time_to_2r_min":np.nan,
        "max_favourable_move":np.nan,"max_adverse_move":np.nan,
        "observation_bars":0,"status":status}

def ambiguous_result(count,status):
    return {"direction":"AMBIGUOUS","reached_2r":False,"invalidated_before_2r":False,
        "time_to_breakout_min":np.nan,"time_to_2r_min":np.nan,
        "max_favourable_move":np.nan,"max_adverse_move":np.nan,
        "observation_bars":int(count),"status":status}

def candle_features(row,n):
    o,h,l,c=(float(row[k]) for k in ("open","high","low","close"))
    rng=max(h-l,1e-12)
    return {f"c{n}_body":abs(c-o),f"c{n}_signed_body":c-o,
        f"c{n}_range":h-l,f"c{n}_upper_wick":h-max(o,c),
        f"c{n}_lower_wick":min(o,c)-l,
        f"c{n}_body_to_range":abs(c-o)/rng,
        f"c{n}_close_location":(c-l)/rng}

def build_dataset(folder,prefix,output_name):
    patterns=read_csv(folder/f"{prefix}_Patterns.csv",
        ["pattern_id","pattern_bars","start_time","end_time","measurement_start_time","pattern_high","pattern_low","range_points"])
    candles=read_csv(folder/f"{prefix}_Pattern_Candles.csv",
        ["pattern_id","bar_time","open","high","low","close"])
    m1=read_csv(folder/f"{prefix}_M1_Bars.csv",["time","open","high","low","close"])
    patterns["measurement_start_time"]=pd.to_datetime(pd.to_numeric(patterns["measurement_start_time"]),unit="s",utc=True)
    candles["bar_time"]=pd.to_datetime(pd.to_numeric(candles["bar_time"]),unit="s",utc=True)
    m1["time"]=pd.to_datetime(pd.to_numeric(m1["time"]),unit="s",utc=True)
    m1=m1.sort_values("time").drop_duplicates("time",keep="last").reset_index(drop=True)
    mt=m1["time"].astype("int64").to_numpy()//1_000_000_000
    mh=m1["high"].to_numpy(dtype=float); ml=m1["low"].to_numpy(dtype=float)
    groups={pid:g.sort_values("bar_time") for pid,g in candles.groupby("pattern_id")}
    feature_rows=[]; result_rows=[]
    for p in patterns.itertuples(index=False):
        hi,lo=float(p.pattern_high),float(p.pattern_low); width=hi-lo
        if not np.isfinite(width) or width<=0: continue
        start=int(p.measurement_start_time.timestamp())
        f={"pattern_id":p.pattern_id,"pattern_bars":int(p.pattern_bars),
            "pattern_start_time":p.start_time,"measurement_start_time":p.measurement_start_time.isoformat(),
            "pattern_high":hi,"pattern_low":lo,"pattern_range":width,
            "range_points":float(p.range_points),
            "measurement_hour_utc":int(p.measurement_start_time.hour),
            "measurement_weekday_utc":int(p.measurement_start_time.dayofweek)}
        g=groups.get(p.pattern_id)
        if g is not None:
            for n,(_,row) in enumerate(g.iterrows(),1): f.update(candle_features(row,n))
        feature_rows.append(f)
        result={"pattern_id":p.pattern_id}
        result.update(evaluate_ohlc_path(mt,mh,ml,start,hi,lo))
        result_rows.append(result)
    out=folder/output_name; out.mkdir(parents=True,exist_ok=True)
    features=pd.DataFrame(feature_rows); outcomes=pd.DataFrame(result_rows)
    features.to_csv(out/"Pattern_Features.csv",index=False)
    outcomes.to_csv(out/"Breakout_Results.csv",index=False)
    features.merge(outcomes,on="pattern_id",how="left").select_dtypes(include=[np.number]).corr().to_csv(out/"Correlation_Matrix.csv")
    summary=[("patterns_in_export",len(patterns)),("patterns_processed",len(features)),
        ("m1_bars",len(m1)),("m1_first_time",m1["time"].iloc[0].isoformat() if len(m1) else ""),
        ("m1_last_time",m1["time"].iloc[-1].isoformat() if len(m1) else ""),
        ("success_2r",int(outcomes["reached_2r"].sum()) if len(outcomes) else 0),
        ("invalidated_before_2r",int(outcomes["invalidated_before_2r"].sum()) if len(outcomes) else 0),
        ("ambiguous",int(outcomes["status"].str.startswith("AMBIGUOUS").sum()) if len(outcomes) else 0)]
    pd.DataFrame(summary,columns=["metric","value"]).to_csv(out/"Run_Summary.csv",index=False)
    return out

def main():
    ap=argparse.ArgumentParser()
    ap.add_argument("--folder",default="."); ap.add_argument("--prefix",default="XAUUSD_AI_V2")
    ap.add_argument("--output",default="AI_Output"); a=ap.parse_args()
    out=build_dataset(Path(a.folder),a.prefix,a.output)
    print(f"Dataset created: {out.resolve()}")

if __name__=="__main__": main()
