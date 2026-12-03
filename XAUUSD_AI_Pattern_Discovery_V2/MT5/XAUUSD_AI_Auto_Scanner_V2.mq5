//+------------------------------------------------------------------+
//| XAUUSD_AI_Auto_Scanner_V2.mq5                                    |
//| Responsive M15 patterns and monthly M1 OHLC exporter.              |
//| Research only: this EA does not place or manage trades.           |
//+------------------------------------------------------------------+
#property strict
#property version   "3.00"
#property description "XAUUSD M15 pattern scanner with M1 OHLC outcome data"

input ENUM_TIMEFRAMES InpTimeframe = PERIOD_M15;
input string InpFilePrefix = "XAUUSD_AI_V2";

#define TIMER_INTERVAL_SECONDS 1
#define BAR_BATCH_SIZE 1500
#define PATTERN_BATCH_SIZE 350

enum ENUM_EXPORT_MODE { EXPORT_IDLE=0, EXPORT_BARS=1, EXPORT_M1=2 };
enum ENUM_BAR_PHASE { PHASE_BARS=0, PHASE_PATTERNS=1 };

string BTN_BARS="XAI_BTN_BARS";
string BTN_M1="XAI_BTN_M1";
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
long g_m1_count=0;
long g_total_work=0;
ulong g_started_ms=0;
datetime g_m1_from=0;
datetime g_m1_to=0;
datetime g_m1_cursor=0;
int g_bar_file=INVALID_HANDLE;
int g_pattern_file=INVALID_HANDLE;
int g_candle_file=INVALID_HANDLE;
int g_m1_file=INVALID_HANDLE;
int g_m1_coverage_file=INVALID_HANDLE;
bool g_cancel_requested=false;
string g_status="Ready. Choose an export button.";

int OnInit()
{
   CreateUi();
   EventSetTimer(TIMER_INTERVAL_SECONDS);
   Print("XAUUSD AI Scanner V3.00 initialized on ",_Symbol,
         ". Select Export bars + patterns or Export M1 OHLC.");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   CloseAllFiles();
   ObjectDelete(0,BTN_BARS);
   ObjectDelete(0,BTN_M1);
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
   CreateButton(BTN_M1,"2. EXPORT M1 OHLC",240,20,170,clrDarkSlateBlue);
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
   if(g_mode==EXPORT_M1)
   {
      text_status+=StringFormat("\nCurrent month: %s | M1 bars exported: %I64d",
         TimeToString(g_m1_cursor,TIME_DATE|TIME_MINUTES),g_m1_count);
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
   if(g_m1_file!=INVALID_HANDLE) { FileClose(g_m1_file); g_m1_file=INVALID_HANDLE; }
   if(g_m1_coverage_file!=INVALID_HANDLE) { FileClose(g_m1_coverage_file); g_m1_coverage_file=INVALID_HANDLE; }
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
   else if(sparam==BTN_M1)
      StartM1Export();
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
   else if(g_mode==EXPORT_M1)
      ProcessM1Month();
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

datetime GetNextMonth(const datetime value)
{
   MqlDateTime dt;
   TimeToStruct(value,dt);
   dt.day=1; dt.hour=0; dt.min=0; dt.sec=0;
   dt.mon++;
   if(dt.mon>12) { dt.mon=1; dt.year++; }
   return StructToTime(dt);
}

void StartM1Export()
{
   if(!LoadHistory()) return;
   if(!OpenCsv(InpFilePrefix+"_M1_Bars.csv",g_m1_file)) return;
   if(!OpenCsv(InpFilePrefix+"_M1_Coverage.csv",g_m1_coverage_file)) { CloseAllFiles(); return; }
   FileWrite(g_m1_coverage_file,"month_start","month_end","bars_copied","status","error_code");
   FileWrite(g_m1_file,"symbol","time","open","high","low","close",
             "tick_volume","spread","real_volume");
   g_m1_from=g_rates[0].time;
   g_m1_to=g_rates[g_bar_count-1].time+PeriodSeconds(InpTimeframe)-60;
   g_m1_cursor=g_m1_from;
   g_m1_count=0;
   g_started_ms=GetTickCount64();
   g_cancel_requested=false;
   g_mode=EXPORT_M1;
   UpdateStatus(0.0,"Starting M1 OHLC export");
}

void ProcessM1Month()
{
   if(g_m1_cursor>g_m1_to)
   {
      FinishExport(StringFormat("M1 OHLC export completed. Total M1 bars: %I64d. CSV is in MQL5/Files.",g_m1_count));
      return;
   }

   datetime next_month=GetNextMonth(g_m1_cursor);
   datetime chunk_end=next_month-60;
   if(chunk_end>g_m1_to) chunk_end=g_m1_to;

   MqlRates m1[];
   ArraySetAsSeries(m1,false);
   ResetLastError();
   int copied=CopyRates(_Symbol,PERIOD_M1,g_m1_cursor,chunk_end,m1);
   if(copied<0)
   {
      int copy_error=GetLastError();
      Print("CopyRates M1 error for ",TimeToString(g_m1_cursor,TIME_DATE),
            " error ",copy_error);
      FileWrite(g_m1_coverage_file,(long)g_m1_cursor,(long)chunk_end,0,"COPY_ERROR",copy_error);
   }
   else
   {
      for(int i=0;i<copied;i++)
      {
         FileWrite(g_m1_file,_Symbol,(long)m1[i].time,
            DoubleToString(m1[i].open,_Digits),DoubleToString(m1[i].high,_Digits),
            DoubleToString(m1[i].low,_Digits),DoubleToString(m1[i].close,_Digits),
            (long)m1[i].tick_volume,m1[i].spread,(long)m1[i].real_volume);
      }
      g_m1_count+=(long)copied;
      FileWrite(g_m1_coverage_file,(long)g_m1_cursor,(long)chunk_end,copied,
                (copied==0?"NO_BARS":"OK"),0);
   }

   g_m1_cursor=next_month;
   double total=(double)(g_m1_to-g_m1_from+60);
   double pct=(total>0)?100.0*(double)(g_m1_cursor-g_m1_from)/total:100.0;
   if(pct>100.0) pct=100.0;
   UpdateStatus(pct,"Exporting M1 OHLC");
   if(g_m1_cursor>g_m1_to)
      FinishExport(StringFormat("M1 OHLC export completed. Total M1 bars: %I64d. CSV is in MQL5/Files.",g_m1_count));
}
//+------------------------------------------------------------------+
