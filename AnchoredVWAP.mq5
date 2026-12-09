//+------------------------------------------------------------------+
//|                                                AnchoredVWAP.mq5  |
//|                     Anchored VWAP (real volume, chart window)    |
//+------------------------------------------------------------------+
#property copyright "AnchoredVWAP"
#property version   "1.00"
#property description "Volume Weighted Average Price anchored at a chosen server time."
#property description "Uses real (exchange) volume - intended for futures symbols."
#property indicator_chart_window
#property indicator_buffers 1
#property indicator_plots   1

#property indicator_label1  "VWAP"
#property indicator_type1   DRAW_LINE
#property indicator_color1  clrDodgerBlue
#property indicator_style1  STYLE_SOLID
#property indicator_width1  1

//--- inputs
input group "Anchor"
input datetime         InpAnchorTime = 0;             // Anchor time (0 = start of latest day, server time)
input group "Appearance"
input color            InpColor      = clrDodgerBlue; // Line color
input ENUM_LINE_STYLE  InpStyle      = STYLE_SOLID;   // Line style
input int              InpWidth      = 1;             // Line width (1-5)

//--- indicator buffer
double g_vwap[];

//--- module level state (for incremental updates / rebuild detection)
bool            g_valid       = false;  // state initialised
int             g_anchor_index = -1;    // resolved anchor bar (largest time[i] <= anchor_time)
datetime        g_anchor_time  = 0;     // resolved anchor timestamp
string          g_symbol       = "";    // symbol the state was built for
ENUM_TIMEFRAMES g_period       = PERIOD_CURRENT;
datetime        g_time0        = 0;     // time[0] at last build (detects indexing shift)
double          g_sum_pv       = 0.0;   // sum of TP*V over [anchor_index .. g_sum_end]
double          g_sum_v        = 0.0;   // sum of V over [anchor_index .. g_sum_end]
int             g_sum_end      = -1;    // last bar index included in the running sums

//+------------------------------------------------------------------+
//| Reset all cached state.                                          |
//+------------------------------------------------------------------+
void ResetState()
  {
   g_valid        = false;
   g_anchor_index = -1;
   g_anchor_time  = 0;
   g_time0        = 0;
   g_sum_pv       = 0.0;
   g_sum_v        = 0.0;
   g_sum_end      = -1;
  }

//+------------------------------------------------------------------+
//| Largest index i with time[i] <= t, or 0 when t < time[0].        |
//+------------------------------------------------------------------+
int FindAnchorIndex(const datetime &time[], const int rates_total, const datetime t)
  {
   int lo = 0;
   int hi = rates_total - 1;
   int res = -1;
   while(lo <= hi)
     {
      int mid = lo + (hi - lo) / 2;
      if(time[mid] <= t)
        {
         res = mid;
         lo  = mid + 1;
        }
      else
         hi = mid - 1;
     }
   if(res < 0)
      res = 0; // anchor older than loaded history: clamp to first bar
   return res;
  }

//+------------------------------------------------------------------+
//| Custom indicator initialisation.                                 |
//+------------------------------------------------------------------+
int OnInit()
  {
   SetIndexBuffer(0, g_vwap, INDICATOR_DATA);

   int width = InpWidth;
   if(width < 1)
      width = 1;
   if(width > 5)
      width = 5;

   PlotIndexSetString(0, PLOT_LABEL, "VWAP");
   PlotIndexSetInteger(0, PLOT_LINE_COLOR, InpColor);
   PlotIndexSetInteger(0, PLOT_LINE_STYLE, InpStyle);
   PlotIndexSetInteger(0, PLOT_LINE_WIDTH, width);
   PlotIndexSetInteger(0, PLOT_DRAW_BEGIN, 0);
   PlotIndexSetDouble(0, PLOT_EMPTY_VALUE, EMPTY_VALUE);

   IndicatorSetString(INDICATOR_SHORTNAME, "AnchoredVWAP");
   IndicatorSetInteger(INDICATOR_DIGITS, _Digits);

   g_symbol = _Symbol;
   g_period = (ENUM_TIMEFRAMES)_Period;
   ResetState();

   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Custom indicator calculation.                                    |
//+------------------------------------------------------------------+
int OnCalculate(const int rates_total,
                const int prev_calculated,
                const datetime &time[],
                const double &open[],
                const double &high[],
                const double &low[],
                const double &close[],
                const long &tick_volume[],
                const long &volume[],
                const int &spread[])
  {
   if(rates_total <= 0)
      return(0);
   if(ArraySize(g_vwap) < rates_total)
      return(0);

   const int last = rates_total - 1;

   //--- resolve the anchor timestamp from the newest chart bar (never TimeCurrent)
   datetime anchor_time;
   if(InpAnchorTime == 0)
     {
      MqlDateTime dt;
      if(!TimeToStruct(time[last], dt))
         return(0);
      dt.hour = 0;
      dt.min  = 0;
      dt.sec  = 0;
      anchor_time = StructToTime(dt);
     }
   else
      anchor_time = InpAnchorTime;

   //--- future anchor: nothing to draw
   const datetime latest_end = time[last] + PeriodSeconds(_Period);
   if(anchor_time >= latest_end)
     {
      if(prev_calculated <= 0 || prev_calculated > rates_total)
         ArrayInitialize(g_vwap, EMPTY_VALUE);
      else
        {
         int from = prev_calculated - 1;
         if(from < 0)
            from = 0;
         for(int i = from; i < rates_total; i++)
            g_vwap[i] = EMPTY_VALUE;
        }
      ResetState();
      return(rates_total);
     }

   //--- anchor bar
   const int anchor_index = FindAnchorIndex(time, rates_total, anchor_time);

   //--- decide between full rebuild and incremental update
   bool rebuild = false;
   if(!g_valid || prev_calculated == 0)
      rebuild = true;
   else if(g_symbol != _Symbol || g_period != (ENUM_TIMEFRAMES)_Period)
      rebuild = true;
   else if(anchor_index != g_anchor_index || anchor_time != g_anchor_time)
      rebuild = true;
   else if(rates_total < prev_calculated)
      rebuild = true;                    // history truncated
   else if(time[0] != g_time0)
      rebuild = true;                    // older bars added, indexing shifted

   if(rebuild)
     {
      ArrayInitialize(g_vwap, EMPTY_VALUE);
      g_symbol       = _Symbol;
      g_period       = (ENUM_TIMEFRAMES)_Period;
      g_anchor_time  = anchor_time;
      g_anchor_index = anchor_index;
      g_time0        = time[0];
      g_sum_pv       = 0.0;
      g_sum_v        = 0.0;
      g_sum_end      = anchor_index - 1;
      g_valid        = true;
     }

   //--- accumulate closed bars exactly once (bars anchor_index .. rates_total-2)
   const int last_closed = rates_total - 2;
   for(int i = g_sum_end + 1; i <= last_closed; i++)
     {
      if(i < anchor_index)
         continue;
      const double tp = (high[i] + low[i] + close[i]) / 3.0;
      const double v  = (double)volume[i];
      g_sum_pv += tp * v;
      g_sum_v  += v;
      g_vwap[i] = (g_sum_v > 0.0) ? g_sum_pv / g_sum_v : EMPTY_VALUE;
      g_sum_end = i;
     }

   //--- forming bar: recomputed on every tick from the closed-bar sums
   if(last >= anchor_index)
     {
      const double tp  = (high[last] + low[last] + close[last]) / 3.0;
      const double v   = (double)volume[last];
      const double spv = g_sum_pv + tp * v;
      const double sv  = g_sum_v + v;
      g_vwap[last] = (sv > 0.0) ? spv / sv : EMPTY_VALUE;
     }

   return(rates_total);
  }
//+------------------------------------------------------------------+
