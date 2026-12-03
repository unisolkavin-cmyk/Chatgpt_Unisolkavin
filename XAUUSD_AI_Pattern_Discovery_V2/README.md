# XAUUSD AI Pattern Discovery V2

This project scans XAUUSD M15 history for every consecutive 2-candle and 3-candle window. Overlapping windows are deliberately retained. It exports MT5 bars, pattern definitions, source candles, and available Bid/Ask ticks.

## Confirmed labelling rule

Let `R = pattern_high - pattern_low`.

- First strict tick above pattern high selects BUY.
- First strict tick below pattern low selects SELL.
- BUY 2R target = `pattern_high + 2*R`.
- SELL 2R target = `pattern_low - 2*R`.
- The opposite pattern boundary is the invalidation boundary.
- Success means the 2R target is reached before the opposite boundary is breached.
- Failed and incomplete/right-censored observations are retained.
- Bid and Ask paths are evaluated separately.

## MT5 installation

1. MT5 -> File -> Open Data Folder.
2. Copy `MT5/XAUUSD_AI_Auto_Scanner_V2.mq5` into `MQL5/Experts/`.
3. Open MetaEditor and compile with F7.
4. Attach the EA to an XAUUSD chart. The EA requests M15 history regardless of chart timeframe.
5. Allow the terminal to download history, then click **SCAN + EXPORT AI DATA**.
6. CSV files are written to `MQL5/Files/`.

Expected exports:
- `XAUUSD_AI_V2_M15_Bars.csv`
- `XAUUSD_AI_V2_Patterns.csv`
- `XAUUSD_AI_V2_Pattern_Candles.csv`
- `XAUUSD_AI_V2_Ticks.csv`

## Python dataset builder

Install Python packages:
```bat
py -m pip install pandas numpy
```
Copy the four CSV exports into the `Python` folder and run:
```bat
py build_dataset.py --folder . --prefix XAUUSD_AI_V2
```
Output files are created in `AI_Output/`.

Run unit tests from the project root:
```bat
py -m unittest discover -s Tests -v
```

## Important limitations

- The scanner can only export the history available from your MT5 broker/terminal. Tick history may be shorter than bar history.
- The MQ5 source must be compiled in MetaEditor and tested on your broker terminal; it has not been compiled in this environment.
- Very long tick histories can produce very large CSV files and lengthy export times.
- MT5 bar timestamps are Unix seconds; tick timestamps are Unix milliseconds. Python parses both as UTC epoch values to align them.
- Bid/Ask path labels are market-data observations, not a full execution simulation. Spread-aware entries/exits, commissions, slippage, swaps and fills are not modelled.
- If history ends before target or invalidation, the observation is right-censored/incomplete, not a failed pattern.
- Overlapping samples remain in the dataset. Use chronological train/validation/test splits with purging/embargo to prevent leakage.
- Correlation is descriptive, not proof of predictive power. Do not use future outcome columns as model input features.
