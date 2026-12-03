#!/usr/bin/env python3
"""Build XAUUSD AI V2 outcomes from MT5 exports and monthly Parquet ticks."""
from __future__ import annotations
import argparse
from pathlib import Path
import numpy as np
import pandas as pd

def read_csv(path: Path, required: list[str]) -> pd.DataFrame:
    if not path.is_file(): raise FileNotFoundError(f"Required file not found: {path}")
    df=pd.read_csv(path)
    missing=sorted(set(required)-set(df.columns))
    if missing: raise ValueError(f"{path.name}: missing columns {missing}")
    return df

def load_ticks(folder: Path, prefix: str) -> pd.DataFrame:
    parquet=sorted(folder.glob(f"{prefix}_Ticks_????_??.parquet"))
    if parquet:
        frames=[pd.read_parquet(p,columns=["time_msc","bid","ask"]) for p in parquet]
    else:
        monthly=sorted(folder.glob(f"{prefix}_Ticks_????_??.csv"))
        legacy=folder/f"{prefix}_Ticks.csv"
        paths=monthly if monthly else ([legacy] if legacy.is_file() else [])
        if not paths: raise FileNotFoundError(f"No monthly tick files or legacy {legacy.name} found")
        frames=[pd.read_csv(p,usecols=["time_msc","bid","ask"]) for p in paths]
    ticks=pd.concat(frames,ignore_index=True)
    ticks["time_msc"]=pd.to_numeric(ticks["time_msc"],errors="coerce")
    for c in ("bid","ask"): ticks[c]=pd.to_numeric(ticks[c],errors="coerce")
    ticks=ticks.dropna(subset=["time_msc"])
    # Do not deduplicate: distinct ticks may share the same millisecond.
    return ticks.sort_values("time_msc",kind="mergesort").reset_index(drop=True)

def empty_result(status):
    return {"first_breakout":"NONE","reached_2r":False,"invalidated_before_2r":False,
        "time_to_first_breakout_sec":np.nan,"time_to_2r_sec":np.nan,
        "max_favourable_move":np.nan,"max_adverse_move":np.nan,"observation_ticks":0,"status":status}

def evaluate_path(t_ms,prices,start_ms,high,low,pattern_range):
    idx=int(np.searchsorted(t_ms,start_ms,side="left"))
    if idx>=len(t_ms): return empty_result("NO_POST_PATTERN_TICKS")
    ts,px=t_ms[idx:],prices[idx:]
    valid=np.isfinite(px)&(px>0); ts,px=ts[valid],px[valid]
    if not len(px): return empty_result("NO_VALID_QUOTES")
    ups,downs=np.flatnonzero(px>high),np.flatnonzero(px<low)
    iu=int(ups[0]) if len(ups) else None; idn=int(downs[0]) if len(downs) else None
    if iu is None and idn is None:
        r=empty_result("RIGHT_CENSORED"); r["max_price"]=float(px.max()); r["min_price"]=float(px.min())
        r["observation_ticks"]=len(px); return r
    if idn is None or (iu is not None and iu<idn):
        direction,first,target,opposite="BUY",iu,high+2*pattern_range,low
    else: direction,first,target,opposite="SELL",idn,low-2*pattern_range,high
    tail_px,tail_ts=px[first:],ts[first:]
    if direction=="BUY":
        th=np.flatnonzero(tail_px>=target); ih=np.flatnonzero(tail_px<opposite)
    else:
        th=np.flatnonzero(tail_px<=target); ih=np.flatnonzero(tail_px>opposite)
    it=int(th[0]) if len(th) else None; iv=int(ih[0]) if len(ih) else None
    success=it is not None and (iv is None or it<iv)
    failed=iv is not None and (it is None or iv<it)
    stop=min(x for x in (it,iv) if x is not None) if (it is not None or iv is not None) else len(tail_px)-1
    obs=tail_px[:stop+1]
    fav=float(obs.max()-high) if direction=="BUY" else float(low-obs.min())
    adv=float(max(0,high-obs.min())) if direction=="BUY" else float(max(0,obs.max()-low))
    status="SUCCESS_2R" if success else "INVALIDATED_BEFORE_2R" if failed else "RIGHT_CENSORED_AFTER_BREAKOUT"
    return {"first_breakout":direction,"reached_2r":bool(success),"invalidated_before_2r":bool(failed),
        "time_to_first_breakout_sec":float((tail_ts[0]-start_ms)/1000),
        "time_to_2r_sec":float((tail_ts[it]-start_ms)/1000) if success else np.nan,
        "max_favourable_move":fav,"max_adverse_move":adv,"observation_ticks":len(tail_px),"status":status}

def candle_features(row,n):
    o,h,l,c=(float(row[k]) for k in ("open","high","low","close")); rng=max(h-l,1e-12)
    return {f"c{n}_body":abs(c-o),f"c{n}_signed_body":c-o,f"c{n}_range":h-l,
        f"c{n}_upper_wick":h-max(o,c),f"c{n}_lower_wick":min(o,c)-l,
        f"c{n}_body_to_range":abs(c-o)/rng,f"c{n}_close_location":(c-l)/rng}

def build_dataset(folder,prefix,output_name):
    read_csv(folder/f"{prefix}_M15_Bars.csv",["time","open","high","low","close","tick_volume","spread"])
    patterns=read_csv(folder/f"{prefix}_Patterns.csv",["pattern_id","pattern_bars","start_time","end_time","measurement_start_time","pattern_high","pattern_low","range_points"])
    candles=read_csv(folder/f"{prefix}_Pattern_Candles.csv",["pattern_id","bar_time","open","high","low","close"])
    ticks=load_ticks(folder,prefix)
    patterns["measurement_start_time"]=pd.to_datetime(pd.to_numeric(patterns["measurement_start_time"]),unit="s",utc=True)
    candles["bar_time"]=pd.to_datetime(pd.to_numeric(candles["bar_time"]),unit="s",utc=True)
    tm=ticks["time_msc"].to_numpy(dtype=np.int64); bid=ticks["bid"].to_numpy(dtype=float); ask=ticks["ask"].to_numpy(dtype=float)
    groups={pid:g.sort_values("bar_time") for pid,g in candles.groupby("pattern_id")}
    feats=[]; results=[]
    for p in patterns.itertuples(index=False):
        hi,lo=float(p.pattern_high),float(p.pattern_low); rng=hi-lo
        if not np.isfinite(rng) or rng<=0: continue
        start=int(p.measurement_start_time.value//1_000_000)
        f={"pattern_id":p.pattern_id,"pattern_bars":int(p.pattern_bars),"pattern_start_time":p.start_time,
            "measurement_start_time":p.measurement_start_time.isoformat(),"pattern_high":hi,"pattern_low":lo,
            "pattern_range":rng,"range_points":float(p.range_points),
            "measurement_hour_utc":int(p.measurement_start_time.hour),
            "measurement_weekday_utc":int(p.measurement_start_time.dayofweek)}
        g=groups.get(p.pattern_id)
        if g is not None:
            for n,(_,row) in enumerate(g.iterrows(),1): f.update(candle_features(row,n))
        feats.append(f); r={"pattern_id":p.pattern_id}
        for side,vals in (("bid",evaluate_path(tm,bid,start,hi,lo,rng)),("ask",evaluate_path(tm,ask,start,hi,lo,rng))):
            r.update({f"{side}_{k}":v for k,v in vals.items()})
        results.append(r)
    out=folder/output_name; out.mkdir(parents=True,exist_ok=True)
    features=pd.DataFrame(feats); outcomes=pd.DataFrame(results)
    features.to_csv(out/"Pattern_Features.csv",index=False); outcomes.to_csv(out/"Breakout_Results.csv",index=False)
    features.merge(outcomes,on="pattern_id",how="left").select_dtypes(include=[np.number]).corr().to_csv(out/"Correlation_Matrix.csv")
    coverage=folder/f"{prefix}_Tick_Coverage.csv"
    coverage_n=max(0,len(pd.read_csv(coverage))-1) if coverage.exists() else 0
    summary=[("patterns_in_export",len(patterns)),("patterns_processed",len(features)),("tick_rows",len(ticks)),
        ("tick_first_time_msc",int(tm[0]) if len(tm) else ""),("tick_last_time_msc",int(tm[-1]) if len(tm) else ""),
        ("tick_month_files",len(list(folder.glob(f"{prefix}_Ticks_????_??.parquet"))) or len(list(folder.glob(f"{prefix}_Ticks_????_??.csv")))),
        ("tick_coverage_chunks",coverage_n),("bid_2r_successes",int(outcomes["bid_reached_2r"].sum()) if len(outcomes) else 0),
        ("ask_2r_successes",int(outcomes["ask_reached_2r"].sum()) if len(outcomes) else 0)]
    pd.DataFrame(summary,columns=["metric","value"]).to_csv(out/"Run_Summary.csv",index=False)
    return out

def main():
    ap=argparse.ArgumentParser(); ap.add_argument("--folder",default="."); ap.add_argument("--prefix",default="XAUUSD_AI_V2"); ap.add_argument("--output",default="AI_Output")
    a=ap.parse_args(); result=build_dataset(Path(a.folder),a.prefix,a.output); print(f"Dataset created: {result.resolve()}")

if __name__=="__main__": main()
