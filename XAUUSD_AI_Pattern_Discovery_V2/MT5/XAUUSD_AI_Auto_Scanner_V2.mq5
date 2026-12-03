//+------------------------------------------------------------------+
//| XAUUSD_AI_Auto_Scanner_V2.mq5                                    |
//| Exhaustive M15 2/3-candle pattern scanner and tick exporter.     |
//| Research/export EA only. It NEVER places trades.                  |
//+------------------------------------------------------------------+
#property strict
#property version "2.00"
#property description "XAUUSD AI automatic historical pattern scanner"

input ENUM_TIMEFRAMES InpTimeframe = PERIOD_M15;
input string InpFilePrefix = "XAUUSD_AI_V2";
input int InpTickChunkDays = 1;
input bool InpExportTicks = true;

string BUTTON_NAME = "XAU_AI_SCAN_EXPORT_BUTTON";
bool scan_running = false;

int OnInit()
{
   CreateScanButton();
   Print("XAUUSD AI Scanner V2 initialized.");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   ObjectDelete(0, BUTTON_NAME);
}

void CreateScanButton()
{
   ObjectDelete(0, BUTTON_NAME);
   if(!ObjectCreate(0, BUTTON_NAME, OBJ_BUTTON, 0, 0, 0))
   {
      Print("Button creation failed: ", GetLastError());
      return;
   }
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_XDISTANCE, 12);
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_YDISTANCE, 24);
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_XSIZE, 190);
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_YSIZE, 30);
   ObjectSetString(0, BUTTON_NAME, OBJPROP_TEXT, "SCAN + EXPORT AI DATA");
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_COLOR, clrWhite);
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_BGCOLOR, clrDarkGreen);
   ObjectSetInteger(0, BUTTON_NAME, OBJPROP_SELECTABLE, false);
}

void OnChartEvent(const int id, const long &lparam,
                  const double &dparam, const string &sparam)
{
   if(id != CHARTEVENT_OBJECT_CLICK || sparam != BUTTON_NAME || scan_running)
      return;

   scan_running = true;
   ObjectSetString(0, BUTTON_NAME, OBJPROP_TEXT, "EXPORTING...");
   ChartRedraw();
   RunScanExport();
   ObjectSetString(0, BUTTON_NAME, OBJPROP_TEXT, "SCAN + EXPORT AI DATA");
   ChartRedraw();
   scan_running = false;
}

bool OpenCsv(const string filename, int &handle)
{
   handle = FileOpen(filename, FILE_WRITE | FILE_CSV | FILE_ANSI, ',');
   if(handle == INVALID_HANDLE)
   {
      Print("File open failed: ", filename, " Error: ", GetLastError());
      return false;
   }
   return true;
}

bool ExportBarsAndPatterns(const string symbol, MqlRates &rates[], const int count)
{
   int bars = INVALID_HANDLE, patterns = INVALID_HANDLE, candles = INVALID_HANDLE;
   if(!OpenCsv(InpFilePrefix + "_M15_Bars.csv", bars))
      return false;
   if(!OpenCsv(InpFilePrefix + "_Patterns.csv", patterns))
   {
      FileClose(bars);
      return false;
   }
   if(!OpenCsv(InpFilePrefix + "_Pattern_Candles.csv", candles))
   {
      FileClose(bars);
      FileClose(patterns);
      return false;
   }

   FileWrite(bars, "symbol","time","open","high","low","close",
             "tick_volume","spread","real_volume");
   for(int i = 0; i < count; i++)
   {
      FileWrite(bars, symbol, (long)rates[i].time,
         DoubleToString(rates[i].open,_Digits),
         DoubleToString(rates[i].high,_Digits),
         DoubleToString(rates[i].low,_Digits),
         DoubleToString(rates[i].close,_Digits),
         (long)rates[i].tick_volume, rates[i].spread,
         (long)rates[i].real_volume);
   }

   FileWrite(patterns, "pattern_id","symbol","timeframe","pattern_bars",
      "start_time","end_time","measurement_start_time","pattern_high",
      "pattern_low","range_points","digits","point");
   FileWrite(candles, "pattern_id","bar_index","bar_time","open","high",
      "low","close","tick_volume","spread");

   // ArraySetAsSeries(false): index 0 is oldest.
   // Each pattern must have a following measurement candle.
   for(int length = 2; length <= 3; length++)
   {
      for(int i = 0; i + length < count; i++)
      {
         double pattern_high = -DBL_MAX;
         double pattern_low = DBL_MAX;
         for(int j = 0; j < length; j++)
         {
            pattern_high = MathMax(pattern_high, rates[i+j].high);
            pattern_low = MathMin(pattern_low, rates[i+j].low);
         }

         string pid = StringFormat("%s_%d_%I64d",
                                   symbol, length, (long)rates[i].time);
         FileWrite(patterns, pid, symbol, EnumToString(InpTimeframe), length,
            (long)rates[i].time, (long)rates[i+length-1].time,
            (long)rates[i+length].time,
            DoubleToString(pattern_high,_Digits),
            DoubleToString(pattern_low,_Digits),
            DoubleToString((pattern_high-pattern_low)/_Point,1),
            _Digits, DoubleToString(_Point,_Digits));

         for(int j = 0; j < length; j++)
         {
            int k = i+j;
            FileWrite(candles, pid, k, (long)rates[k].time,
               DoubleToString(rates[k].open,_Digits),
               DoubleToString(rates[k].high,_Digits),
               DoubleToString(rates[k].low,_Digits),
               DoubleToString(rates[k].close,_Digits),
               (long)rates[k].tick_volume, rates[k].spread);
         }
      }
   }

   FileClose(bars);
   FileClose(patterns);
   FileClose(candles);
   return true;
}

bool ExportTicks(const string symbol, const datetime from_time,
                 const datetime to_time)
{
   int handle = INVALID_HANDLE;
   if(!OpenCsv(InpFilePrefix + "_Ticks.csv", handle))
      return false;

   FileWrite(handle, "time_msc","bid","ask","last","volume","flags");

   ulong from_msc = (ulong)from_time * 1000;
   ulong to_msc = (ulong)to_time * 1000 + 999;
   ulong chunk_ms = (ulong)MathMax(1, InpTickChunkDays) * 86400000;
   ulong last_written = 0;
   MqlTick ticks[];

   for(ulong chunk_start = from_msc; chunk_start <= to_msc; )
   {
      ulong chunk_end = chunk_start + chunk_ms - 1;
      if(chunk_end > to_msc)
         chunk_end = to_msc;

      ResetLastError();
      int copied = CopyTicksRange(symbol, ticks, COPY_TICKS_ALL,
                                  chunk_start, chunk_end);
      if(copied < 0)
      {
         Print("CopyTicksRange error at ", chunk_start,
              " Error: ", GetLastError());
      }
      else
      {
         for(int i = 0; i < copied; i++)
         {
            if((long)ticks[i].time_msc <= (long)last_written)
               continue;
            FileWrite(handle, (long)ticks[i].time_msc,
               DoubleToString(ticks[i].bid,_Digits),
               DoubleToString(ticks[i].ask,_Digits),
               DoubleToString(ticks[i].last,_Digits),
               (long)ticks[i].volume, (int)ticks[i].flags);
            last_written = ticks[i].time_msc;
         }
      }

      if(chunk_end >= to_msc)
         break;
      chunk_start = chunk_end + 1;
   }

   FileClose(handle);
   Print("Tick export completed. Last tick time_msc=", last_written);
   return true;
}

void RunScanExport()
{
   string symbol = _Symbol;
   int available_bars = Bars(symbol, InpTimeframe);
   if(available_bars <= 3)
   {
      Print("Insufficient history. Bars() returned ", available_bars);
      return;
   }

   MqlRates rates[];
   ArraySetAsSeries(rates, false);
   ResetLastError();
   int copied = CopyRates(symbol, InpTimeframe, 0, available_bars, rates);
   if(copied <= 3)
   {
      Print("CopyRates failed. Copied=", copied, " Error=", GetLastError());
      return;
   }

   Print("Loaded ", copied, " bars. Oldest=", TimeToString(rates[0].time),
         " Newest=", TimeToString(rates[copied-1].time));

   if(!ExportBarsAndPatterns(symbol, rates, copied))
   {
      Print("Bar/pattern export failed.");
      return;
   }

   if(InpExportTicks)
      ExportTicks(symbol, rates[1].time,
                  rates[copied-1].time + PeriodSeconds(InpTimeframe));

   Print("XAUUSD AI V2 scan/export completed. Bars=", copied,
         ". Files are in MQL5/Files.");
}
//+------------------------------------------------------------------+
