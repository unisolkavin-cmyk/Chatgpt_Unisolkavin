# XAUUSD AI Pattern Discovery V3 — M1 OHLC

This version removes all dependency on historical tick exports. M15 bars define the 2-candle and 3-candle patterns; M1 OHLC bars evaluate the subsequent price path.

## MT5 export

1. Copy `MT5/XAUUSD_AI_Auto_Scanner_V2.mq5` into `MQL5/Experts/`, compile with F7, and attach to an XAUUSD chart.
2. Click **EXPORT BARS + PATTERNS** to export M15 bars, patterns and their source candles.
3. Click **EXPORT M1 OHLC** to export one M1 CSV covering the same M15 historical date range. M1 is fetched month by month to avoid loading the entire history into memory.
4. Files are written to `MQL5/Files/`.

Expected files:
- `XAUUSD_AI_V2_M15_Bars.csv`
- `XAUUSD_AI_V2_Patterns.csv`
- `XAUUSD_AI_V2_Pattern_Candles.csv`
- `XAUUSD_AI_V2_M1_Bars.csv`
- `XAUUSD_AI_V2_M1_Coverage.csv` (one row per monthly M1 history request; inspect COPY_ERROR and NO_BARS months)

## Build dataset

Copy these four CSV files into the Python folder. Install dependencies and run:

```bat
py -m pip install -r requirements.txt
py build_dataset.py --folder . --prefix XAUUSD_AI_V2
```

## OHLC outcome rules and limitations

- First strict M1 High above pattern high selects BUY; first strict M1 Low below pattern low selects SELL.
- If one M1 candle breaches both pattern boundaries before direction is established, label it `AMBIGUOUS_FIRST_BREAKOUT`.
- BUY target is pattern high + 2R; invalidation is a strict M1 Low below pattern low. SELL target is pattern low - 2R; invalidation is a strict M1 High above pattern high.
- If target and invalidation are both touched in the same M1 candle, label it `AMBIGUOUS_TARGET_AND_INVALIDATION_SAME_BAR`; do not guess the intrabar sequence.
- A target touch uses High >= target for BUY and Low <= target for SELL.
- This is OHLC-barrier analysis, not tick-level execution simulation. It cannot resolve intraminute order, bid/ask spread, slippage, commissions, swaps or fills.
- MT5 can only export history available from the broker/terminal. Check first and last M1 timestamps against the M15 range; missing M1 history can create censored observations.
- Use chronological train/validation/test splits with purging/embargo because pattern windows overlap. Do not use future outcome fields as model inputs.
- MQ5 compilation must be verified in MetaEditor; it has not been compiled in this environment.
