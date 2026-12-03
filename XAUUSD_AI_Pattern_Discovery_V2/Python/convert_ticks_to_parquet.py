#!/usr/bin/env python3
"""Convert monthly MT5 tick CSV files to compressed Parquet, one month at a time."""
import argparse
from pathlib import Path
import pandas as pd

COLS=["time_msc","bid","ask","last","volume","flags"]

def main():
    ap=argparse.ArgumentParser()
    ap.add_argument("--folder",default=".")
    ap.add_argument("--prefix",default="XAUUSD_AI_V2")
    ap.add_argument("--compression",choices=["zstd","snappy","gzip","brotli"],default="zstd")
    a=ap.parse_args(); folder=Path(a.folder)
    files=sorted(folder.glob(f"{a.prefix}_Ticks_????_??.csv"))
    if not files: raise FileNotFoundError(f"No monthly tick CSVs found in {folder}")
    for src in files:
        df=pd.read_csv(src,usecols=lambda c:c in COLS)
        missing=set(COLS)-set(df.columns)
        if missing: raise ValueError(f"{src.name}: missing columns {sorted(missing)}")
        dst=src.with_suffix(".parquet")
        df.to_parquet(dst,index=False,compression=a.compression)
        check=pd.read_parquet(dst,columns=["time_msc"])
        if len(check)!=len(df):
            dst.unlink(missing_ok=True); raise RuntimeError(f"Row count mismatch: {src.name}")
        print(f"{src.name}: {len(df):,} ticks -> {dst.name} ({dst.stat().st_size/1048576:.1f} MiB)")
    print("Conversion verified. Original CSV files were retained.")

if __name__=="__main__": main()
