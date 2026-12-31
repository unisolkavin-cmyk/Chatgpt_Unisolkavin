# ETF P/E Strategy Monitor (Render + Streamlit)

This is an initial deployable web application for the ETF valuation monitor. It provides:
- CSV import for daily index P/E observations and ETF closing prices.
- Five-year rolling median charts and current valuation signals.
- Telegram alerts when an index P/E crosses from at/above its five-year rolling median to below it.
- PostgreSQL persistence on Render.

## Important data-source note
This release does **not** scrape NSE or another website automatically. Upload normalized CSV files in the dashboard. A durable, permitted official data-feed adapter must be configured separately before unattended daily alerts can be considered live. The cron job only evaluates data already stored in PostgreSQL; it does not fetch new P/E observations.

## CSV formats

P/E file (one row per index per date):
```csv
date,index_name,pe
2026-12-29,NIFTY 50,20.59
2026-12-29,NIFTY Midcap 150,31.20
2026-12-29,NIFTY Smallcap 250,29.10
2026-12-29,NASDAQ-100 Forward,24.50
```

ETF prices:
```csv
date,symbol,close
2026-12-29,NIFTYBEES,286.10
2026-12-29,MIDCAPETF,220.50
```

The P/E parser accepts dates in ISO format or common day-first formats. Price CSV requires date, symbol, close.

## Deploy to Render

1. Push this folder to GitHub.
2. In Render, choose **New > Blueprint** and select this repository and the `render.yaml` file.
3. Review the services and database, then deploy.
4. In the web service and cron job environment settings, set:
   - `TELEGRAM_BOT_TOKEN`: token from Telegram's @BotFather.
   - `TELEGRAM_CHAT_ID`: your personal chat ID or group chat ID.
5. Open the Streamlit URL, upload the normalized P/E and ETF price CSV files.

## Telegram setup

1. Open Telegram and message @BotFather.
2. Run `/newbot` and copy the token.
3. Open your new bot and send it `/start`.
4. Obtain your chat ID using a trusted Telegram bot/API method, then set it as a Render secret.
5. Never commit bot tokens or chat IDs to GitHub.

## Alert rule

For each index, calculate the median of available daily P/E observations in the trailing five calendar years (up to the latest stored observation). Alert only on a transition from not-below to below. The first cron run initializes the state without sending a historical alert.

The cron schedule is 13:30 UTC (19:00 IST), Monday to Friday. It evaluates the latest data already in the database. If no fresh P/E data was imported, no new alert is generated.

## Limitations / next steps

- No automated NSE/Nasdaq ingestion is included yet; source-specific access, terms, reliability and schema must be verified.
- Nasdaq uses Forward P/E and must be supplied as `NASDAQ-100 Forward`.
- The median is computed over daily observations; the first signal requires at least 200 observations in its five-year window.
- The app currently displays valuation signals and data coverage. The full portfolio backtest, monthly cash carry-forward simulator, and authentication can be added after the data-feed pipeline is validated.
- For production, configure Render access controls or add app authentication before exposing portfolio information.
