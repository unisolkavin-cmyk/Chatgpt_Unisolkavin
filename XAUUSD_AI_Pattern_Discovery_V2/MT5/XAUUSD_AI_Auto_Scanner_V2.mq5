//+------------------------------------------------------------------+
//| XAUUSD_AI_Auto_Scanner_V2.mq5                                    |
//| Responsive M15 historical bars, patterns and tick exporter.      |
//| Research only: this EA does not place or manage trades.           |
//+------------------------------------------------------------------+
#property strict
#property version   "2.10"
#property description "XAUUSD AI scanner with progress and cancel controls"

input ENUM_TIMEFRAMES InpTimeframe = PERIOD_M15;
input string InpFilePrefix = "XAUUSD_AI_V2";
input int InpTickChunkDays = 7;

#define TIMER_INTERVAL_SECONDS 1
#define BAR_BATCH_SIZE 1500
#define PATTERN_BATCH_SIZE 350

enum ENUM_EXPORT_MODE { EXPORT_IDLE=0, EXPORT_BARS=1, EXPORT_TICKS=2 };
enum ENUM_BAR_PHASE { PHASE_BARS=0, PHASE_PATTERNS=1 };

string BTN_BARS="XAI_BTN_BARS";
string BTN_TICKS="XAI_BTN_TICKS";
string BTN_CANCEL="XAI_BTN_CANCEL";
string LBL_STATUS="XAI_LBL_STATUS";

ENUM_EXPORT_MODE g_mode=EXPORT_IDLE;
ENUM_BAR_PHASE g_bar_phase=PHASE_BARS;
MqlRates g_rates[];
int g_bar_count=0;
int g_bar_index=0;
int g_pattern_index=0;
long g_pattern_total=0;
long g_pattern_done=0;
long g_bar_done=0;
long g_tick_count=0;
long g_total_work=0;
ulong g_started_ms=0;
ulong g_tick_from_ms=0;
ulong g_tick_to_ms=0;
ulong g_tick_cursor_ms=0;
ulong g_tick_chunk_ms=86400000;
int g_bar_file=INVALID_HANDLE;
int g_pattern_file=INVALID_HANDLE;
int g_candle_file=INVALID_HANDLE;
int g_tick_file=INVALID_HANDLE;
int g_coverage_file=INVALID_HANDLE;
string g_tick_month_file="";
bool g_cancel_requested=false;
string g_status="Ready. Choose an export button.";

int OnInit()
{
   CreateUi();
   EventSetTimer(TIMER_INTERVAL_SECONDS);
   Print("XAUUSD AI Scanner V2.10 initialized on ",_Symbol,
         ". Select Export bars + patterns or Export ticks.");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   CloseAllFiles();
   ObjectDelete(0,BTN_BARS);
   ObjectDelete(0,BTN_TICKS);
   ObjectDelete(0,BTN_CANCEL);
   ObjectDelete(0,LBL_STATUS);
}

void CreateButton(const string name,const string caption,
                  const int x,const int y,const int width,
                  const color background)
{
   ObjectDelete(0,name);
   if(!ObjectCreate(0,name,OBJ_BUTTON,0,0,0))
   {
      Print("Could not create UI button ",name," error ",GetLastError());
      return;
   }
   ObjectSetInteger(0,name,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,name,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,name,OBJPROP_XSIZE,width);
   ObjectSetInteger(0,name,OBJPROP_YSIZE,27);
   ObjectSetString(0,name,OBJPROP_TEXT,caption);
   ObjectSetInteger(0,name,OBJPROP_COLOR,clrWhite);
   ObjectSetInteger(0,name,OBJPROP_BGCOLOR,background);
   ObjectSetInteger(0,name,OBJPROP_SELECTABLE,true);
   ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
}

void CreateUi()
{
   CreateButton(BTN_BARS,"1. EXPORT BARS + PATTERNS",12,20,220,clrDarkGreen);
   CreateButton(BTN_TICKS,"2. EXPORT TICKS",240,20,150,clrDarkSlateBlue);
   CreateButton(BTN_CANCEL,"CANCEL",398,20,90,clrFireBrick);

   ObjectDelete(0,LBL_STATUS);
   ObjectCreate(0,LBL_STATUS,OBJ_LABEL,0,0,0);
   ObjectSetInteger(0,LBL_STATUS,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,LBL_STATUS,OBJPROP_XDISTANCE,14);
   ObjectSetInteger(0,LBL_STATUS,OBJPROP_YDISTANCE,58);
   ObjectSetInteger(0,LBL_STATUS,OBJPROP_COLOR,clrWhite);
   ObjectSetInteger(0,LBL_STATUS,OBJPROP_FONTSIZE,9);
   ObjectSetString(0,LBL_STATUS,OBJPROP_FONT,"Consolas");
   ObjectSetInteger(0,LBL_STATUS,OBJPROP_HIDDEN,true);
   UpdateStatus(0.0,"Ready");
}

void UpdateStatus(const double progress,const string detail)
{
   double elapsed=0.0;
   if(g_started_ms>0)
      elapsed=(double)(GetTickCount64()-g_started_ms)/1000.0;

   string text_status=StringFormat("%s | %.1f%% | Elapsed: %s",
      detail,progress,FormatElapsed(elapsed));
   if(g_mode==EXPORT_TICKS)
   {
      datetime current=(datetime)(g_tick_cursor_ms/1000);
      text_status+=StringFormat("\nCurrent date: %s | Ticks exported: %I64d",
         TimeToString(current,TIME_DATE|TIME_MINUTES),g_tick_count);
   }
   else if(g_mode==EXPORT_BARS)
   {
      datetime current=0;
      if(g_bar_phase==PHASE_BARS && g_bar_index<g_bar_count)
         current=g_rates[g_bar_index].time;
      else if(g_bar_phase==PHASE_PATTERNS && g_pattern_index<g_pattern_total)
      {
         int length=(g_pattern_index<(g_bar_count-2))?2:3;
         int index=(length==2)?(int)g_pattern_index:
                   (int)(g_pattern_index-(g_bar_count-2));
         current=g_rates[index].time;
      }
      text_status+=StringFormat("\nCurrent date: %s | Bars: %d/%d | Patterns: %I64d/%I64d",
         (current>0?TimeToString(current,TIME_DATE|TIME_MINUTES):"Finishing"),
         g_bar_done,g_bar_count,g_pattern_done,g_pattern_total);
   }
   ObjectSetString(0,LBL_STATUS,OBJPROP_TEXT,text_status);
   ChartRedraw();
}

string FormatElapsed(const double seconds)
{
   int total=(int)seconds;
   int hours=total/3600;
   int minutes=(total%3600)/60;
   int secs=total%60;
   return StringFormat("%02d:%02d:%02d",hours,minutes,secs);
}

bool OpenCsv(const string filename,int &handle)
{
   handle=FileOpen(filename,FILE_WRITE|FILE_CSV|FILE_ANSI,',');
   if(handle==INVALID_HANDLE)
   {
      Print("File open failed: ",filename," error ",GetLastError());
      return false;
   }
   return true;
}

void CloseAllFiles()
{
   if(g_bar_file!=INVALID_HANDLE) { FileClose(g_bar_file); g_bar_file=INVALID_HANDLE; }
   if(g_pattern_file!=INVALID_HANDLE) { FileClose(g_pattern_file); g_pattern_file=INVALID_HANDLE; }
   if(g_candle_file!=INVALID_HANDLE) { FileClose(g_candle_file); g_candle_file=INVALID_HANDLE; }
   if(g_tick_file!=INVALID_HANDLE) { FileClose(g_tick_file); g_tick_file=INVALID_HANDLE; }
   if(g_coverage_file!=INVALID_HANDLE) { FileClose(g_coverage_file); g_coverage_file=INVALID_HANDLE; }
   g_tick_month_file="";
}

void FinishExport(const string message)
{
   CloseAllFiles();
   EventKillTimer();
   g_mode=EXPORT_IDLE;
   g_status=message;
   UpdateStatus(100.0,message);
   Print(message);
   EventSetTimer(TIMER_INTERVAL_SECONDS);
}

void CancelExport()
{
   if(g_mode==EXPORT_IDLE)
      return;
   g_cancel_requested=true;
   FinishExport("Export cancelled by user. Partial CSV files were closed.");
}

void OnChartEvent(const int id,const long &lparam,
                  const double &dparam,const string &sparam)
{
   if(id!=CHARTEVENT_OBJECT_CLICK)
      return;

   if(sparam==BTN_CANCEL)
   {
      CancelExport();
      return;
   }
   if(g_mode!=EXPORT_IDLE)
   {
      Print("An export is already running. Press CANCEL before starting another.");
      return;
   }
   if(sparam==BTN_BARS)
      StartBarsExport();
   else if(sparam==BTN_TICKS)
      StartTicksExport();
}

void OnTimer()
{
   if(g_mode==EXPORT_IDLE)
      return;
   if(g_cancel_requested)
   {
      CancelExport();
      return;
   }

   if(g_mode==EXPORT_BARS)
      ProcessBarsBatch();
   else if(g_mode==EXPORT_TICKS)
      ProcessTickChunk();
}

bool LoadHistory()
{
   int available=Bars(_Symbol,InpTimeframe);
   if(available<=3)
   {
      Print("Insufficient history. Bars() returned ",available,
            ". Scroll back/download more history in MT5 and retry.");
      return false;
   }
   ArraySetAsSeries(g_rates,false);
   ResetLastError();
   g_bar_count=CopyRates(_Symbol,InpTimeframe,0,available,g_rates);
   if(g_bar_count<=3)
   {
      Print("CopyRates failed. copied=",g_bar_count," error=",GetLastError());
      return false;
   }
   Print("Loaded ",g_bar_count," bars. Oldest=",
         TimeToString(g_rates[0].time)," Newest=",
         TimeToString(g_rates[g_bar_count-1].time));
   return true;
}

void StartBarsExport()
{
   if(!LoadHistory())
      return;

   if(!OpenCsv(InpFilePrefix+"_M15_Bars.csv",g_bar_file))
      return;
   if(!OpenCsv(InpFilePrefix+"_Patterns.csv",g_pattern_file))
   {
      CloseAllFiles();
      return;
   }
   if(!OpenCsv(InpFilePrefix+"_Pattern_Candles.csv",g_candle_file))
   {
      CloseAllFiles();
      return;
   }

   FileWrite(g_bar_file,"symbol","time","open","high","low","close",
      "tick_volume","spread","real_volume");
   FileWrite(g_pattern_file,"pattern_id","symbol","timeframe","pattern_bars",
      "start_time","end_time","measurement_start_time","pattern_high",
      "pattern_low","range_points","digits","point");
   FileWrite(g_candle_file,"pattern_id","bar_index","bar_time","open","high",
      "low","close","tick_volume","spread");

   g_bar_index=0;
   g_pattern_index=0;
   g_bar_done=0;
   g_pattern_done=0;
   g_pattern_total=(long)(g_bar_count-2)+(long)(g_bar_count-3);
   g_total_work=(long)g_bar_count+g_pattern_total;
   g_bar_phase=PHASE_BARS;
   g_started_ms=GetTickCount64();
   g_cancel_requested=false;
   g_mode=EXPORT_BARS;
   UpdateStatus(0.0,"Starting bars + patterns");
}

void ProcessBarsBatch()
{
   if(g_bar_phase==PHASE_BARS)
   {
      int stop=g_bar_index+BAR_BATCH_SIZE;
      if(stop>g_bar_count) stop=g_bar_count;
      for(;g_bar_index<stop;g_bar_index++)
      {
         MqlRates r=g_rates[g_bar_index];
         FileWrite(g_bar_file,_Symbol,(long)r.time,
            DoubleToString(r.open,_Digits),DoubleToString(r.high,_Digits),
            DoubleToString(r.low,_Digits),DoubleToString(r.close,_Digits),
            (long)r.tick_volume,r.spread,(long)r.real_volume);
         g_bar_done++;
      }
      if(g_bar_index>=g_bar_count)
         g_bar_phase=PHASE_PATTERNS;
   }
   else
   {
      long stop=g_pattern_index+PATTERN_BATCH_SIZE;
      if(stop>g_pattern_total) stop=g_pattern_total;
      for(;g_pattern_index<stop;g_pattern_index++)
         WriteOnePattern(g_pattern_index);
      g_pattern_done=g_pattern_index;
   }

   long completed=g_bar_done+g_pattern_done;
   double pct=(g_total_work>0)?100.0*(double)completed/(double)g_total_work:100.0;
   UpdateStatus(pct,"Exporting bars + patterns");

   if(g_bar_phase==PHASE_PATTERNS && g_pattern_index>=g_pattern_total)
      FinishExport("Bars + patterns export completed. CSV files are in MQL5/Files.");
}

void WriteOnePattern(const long ordinal)
{
   int two_count=g_bar_count-2;
   int length=(ordinal<two_count)?2:3;
   int index=(length==2)?(int)ordinal:(int)(ordinal-two_count);
   double high=-DBL_MAX;
   double low=DBL_MAX;
   for(int j=0;j<length;j++)
   {
      high=MathMax(high,g_rates[index+j].high);
      low=MathMin(low,g_rates[index+j].low);
   }

   string pid=StringFormat("%s_%d_%I64d",_Symbol,length,
                           (long)g_rates[index].time);
   FileWrite(g_pattern_file,pid,_Symbol,EnumToString(InpTimeframe),length,
      (long)g_rates[index].time,(long)g_rates[index+length-1].time,
      (long)g_rates[index+length].time,
      DoubleToString(high,_Digits),DoubleToString(low,_Digits),
      DoubleToString((high-low)/_Point,1),_Digits,
      DoubleToString(_Point,_Digits));

   for(int j=0;j<length;j++)
   {
      int k=index+j;
      MqlRates r=g_rates[k];
      FileWrite(g_candle_file,pid,k,(long)r.time,
         DoubleToString(r.open,_Digits),DoubleToString(r.high,_Digits),
         DoubleToString(r.low,_Digits),DoubleToString(r.close,_Digits),
         (long)r.tick_volume,r.spread);
   }
}

bool OpenMonthlyTickFile(const ulong timestamp_ms)
{
   MqlDateTime dt;
   TimeToStruct((datetime)(timestamp_ms/1000),dt);
   string filename=StringFormat("%s_Ticks_%04d_%02d.csv",InpFilePrefix,dt.year,dt.mon);
   if(filename==g_tick_month_file && g_tick_file!=INVALID_HANDLE) return true;
   if(g_tick_file!=INVALID_HANDLE) { FileClose(g_tick_file); g_tick_file=INVALID_HANDLE; }
   if(!OpenCsv(filename,g_tick_file)) return false;
   FileWrite(g_tick_file,"time_msc","bid","ask","last","volume","flags");
   g_tick_month_file=filename;
   return true;
}

ulong MonthEndMilliseconds(const ulong timestamp_ms)
{
   MqlDateTime dt;
   TimeToStruct((datetime)(timestamp_ms/1000),dt);
   dt.day=1; dt.hour=0; dt.min=0; dt.sec=0;
   dt.mon++;
   if(dt.mon>12) { dt.mon=1; dt.year++; }
   return (ulong)StructToTime(dt)*1000-1;
}

void StartTicksExport()
{
   if(!LoadHistory())
      return;
   if(!OpenCsv(InpFilePrefix+"_Tick_Coverage.csv",g_coverage_file)) return;
   FileWrite(g_coverage_file,"chunk_start_msc","chunk_end_msc","ticks_copied","status","error_code");

   FileWrite(g_tick_file,"time_msc","bid","ask","last","volume","flags");
   g_tick_from_ms=(ulong)g_rates[0].time*1000;
   g_tick_to_ms=(ulong)(g_rates[g_bar_count-1].time+
                        PeriodSeconds(InpTimeframe))*1000+999;
   g_tick_cursor_ms=g_tick_from_ms;
   int chunk_days=InpTickChunkDays;
   if(chunk_days<1) chunk_days=1;
   g_tick_chunk_ms=(ulong)chunk_days*86400000;
   g_tick_month_file="";
   g_tick_count=0;
   g_started_ms=GetTickCount64();
   g_cancel_requested=false;
   g_mode=EXPORT_TICKS;
   UpdateStatus(0.0,"Starting tick export");
}

void ProcessTickChunk()
{
   if(g_tick_cursor_ms>g_tick_to_ms)
   {
      FinishExport(StringFormat("Tick export completed. Total ticks exported: %I64d. Check broker tick-history coverage.",g_tick_count));
      return;
   }

   ulong chunk_end=g_tick_cursor_ms+g_tick_chunk_ms-1;
   ulong month_end=MonthEndMilliseconds(g_tick_cursor_ms);
   if(chunk_end>month_end) chunk_end=month_end;
   if(chunk_end>g_tick_to_ms) chunk_end=g_tick_to_ms;
   if(!OpenMonthlyTickFile(g_tick_cursor_ms))
   {
      FileWrite(g_coverage_file,(long)g_tick_cursor_ms,(long)chunk_end,0,"FILE_OPEN_ERROR",GetLastError());
      FinishExport("Tick export stopped: could not open monthly tick CSV.");
      return;
   }

   MqlTick ticks[];
   ResetLastError();
   int copied=CopyTicksRange(_Symbol,ticks,COPY_TICKS_ALL,
                             g_tick_cursor_ms,chunk_end);
   if(copied<0)
   {
      int copy_error=GetLastError();
      Print("CopyTicksRange error for ",TimeToString((datetime)(g_tick_cursor_ms/1000)),
            " error ",copy_error);
      FileWrite(g_coverage_file,(long)g_tick_cursor_ms,(long)chunk_end,0,"COPY_ERROR",copy_error);
   }
   else
   {
      // Do not deduplicate by time_msc: multiple legitimate ticks can share
      // the same millisecond timestamp. Chunk ranges are non-overlapping.
      for(int i=0;i<copied;i++)
      {
         FileWrite(g_tick_file,(long)ticks[i].time_msc,
            DoubleToString(ticks[i].bid,_Digits),
            DoubleToString(ticks[i].ask,_Digits),
            DoubleToString(ticks[i].last,_Digits),
            (long)ticks[i].volume,(int)ticks[i].flags);
      }
      g_tick_count+=(long)copied;
      FileWrite(g_coverage_file,(long)g_tick_cursor_ms,(long)chunk_end,copied,
                (copied==0?"NO_TICKS":"OK"),0);
   }

   g_tick_cursor_ms=chunk_end+1;
   double pct=100.0*(double)(g_tick_cursor_ms-g_tick_from_ms)/
                    (double)(g_tick_to_ms-g_tick_from_ms+1);
   if(pct>100.0) pct=100.0;
   UpdateStatus(pct,"Exporting ticks");
   if(g_tick_cursor_ms>g_tick_to_ms)
      FinishExport(StringFormat("Tick export completed. Total ticks exported: %I64d. Check broker tick-history coverage.",g_tick_count));
}
//+------------------------------------------------------------------+
