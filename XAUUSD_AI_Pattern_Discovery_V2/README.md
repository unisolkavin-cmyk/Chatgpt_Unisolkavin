# XAUUSD AI Pattern Discovery V2

Scans XAUUSD M15 history for all consecutive 2- and 3-candle patterns, retaining overlaps. Labels use the first strict tick breach, then compare the 2R target against opposite-boundary invalidation. Bid and Ask are evaluated separately.

## MT5 export

1. Copy the MQ5 file to MT5 `MQL5/Experts/`, compile in MetaEditor (F7), and attach to an XAUUSD chart.
2. Click **EXPORT BARS + PATTERNS**.
3. Click **EXPORT TICKS** separately. Tick files are split by calendar month; each requested time chunk is logged in a coverage CSV.
4. Files are in `MQL5/Files/`.

Expected tick files: `XAUUSD_AI_V2_Ticks_YYYY_MM.csv` and `XAUUSD_AI_V2_Tick_Coverage.csv`. Coverage statuses are OK, NO_TICKS, COPY_ERROR, or FILE_OPEN_ERROR. Investigate errors; a zero-tick period is not equivalent to a confirmed complete history range. Same-millisecond ticks are preserved.

## Convert and build

Copy exports into this Python folder. Install dependencies:

```bat
py -m pip install -r requirements.txt
```

Convert monthly CSVs to compressed Parquet (original CSVs are kept):

```bat
py convert_ticks_to_parquet.py --folder . --prefix XAUUSD_AI_V2 --compression zstd
```

Build features and outcomes:

```bat
py build_dataset.py --folder . --prefix XAUUSD_AI_V2
```

The builder prefers monthly Parquet, then monthly CSV, then the legacy single tick CSV. It preserves distinct ticks sharing a millisecond timestamp.

## Limitations

Only broker/terminal-available tick history can be exported. MQ5 compilation must be verified in MetaEditor; it has not been compiled in this environment. Bid/Ask labels are not execution simulation (fees, slippage, swaps, latency and fills are omitted). Use chronological splits with purging/embargo for overlapping samples; correlation is descriptive, not predictive evidence.
