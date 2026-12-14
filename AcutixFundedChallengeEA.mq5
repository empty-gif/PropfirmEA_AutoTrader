//+------------------------------------------------------------------+
//| AcutixFundedChallengeEA.mq5                                      |
//| One-Step CFD Challenge: risk guard + replaceable strategy        |
//| Rules: 10% target / 4% daily / 6% static DD / 3 days / 1:100     |
//| See AcutixFundedEA_FullManual.md in the same folder              |
//+------------------------------------------------------------------+
#property copyright "Generated for AcutixFunded CFD Evaluation"
#property version   "1.00"
#property strict
#property description "AcutixFunded One-Step CFD Challenge EA: fixed static drawdown guard, daily equity risk control, profit target and minimum trading days."

#include <Trade\Trade.mqh>
CTrade trade;

//--- Custom enums -------------------------------------------------------
enum EA_LOSS_BASE
  {
   LOSS_BASE_INITIAL  = 0,  // Initial balance (fixed $ allowance)
   LOSS_BASE_DAYSTART = 1   // Day-start equity (floating % allowance)
  };
enum EA_TARGET_BASIS
  {
   TARGET_BASIS_BALANCE = 0, // Target based on closed balance (default / conservative)
   TARGET_BASIS_EQUITY  = 1  // Target based on equity (incl. unrealized PnL; use with care)
  };
enum EA_STATE
  {
   STATE_RUNNING        = 0,
   STATE_TARGET_REACHED = 1,
   STATE_PASSED         = 2,
   STATE_BREACH_DAILY   = 3,
   STATE_BREACH_TOTAL   = 4,
   STATE_CONFIG_ERROR   = 5
  };

//--- Input parameters ---------------------------------------------------------
input group "========== 1. Account and challenge parameters =========="
input double         InpInitialBalance    = 50000.0;            // Initial balance (USD); 0=read balance on first attach
input double         InpDailyLossPct      = 4.0;                // Max daily loss (%)
input double         InpMaxTotalDDPct     = 6.0;                // Static max total drawdown (%)
input double         InpProfitTargetPct   = 10.0;               // Single-phase profit target (%)
input int            InpMinTradingDays    = 3;                  // Minimum trading days
input EA_LOSS_BASE   InpDailyLossBase     = LOSS_BASE_INITIAL;  // Base for the daily loss allowance
input EA_TARGET_BASIS InpTargetBasis      = TARGET_BASIS_BALANCE; // Basis for target evaluation
input double         InpSafetyBufferPct   = 0.25;               // Soft guard buffer (% of initial balance)

input group "========== 2. Risk execution =========="
input bool           InpCloseOnBreach     = true;               // Auto-flatten on breach / target
input bool           InpCloseOnlyMagic    = false;              // true=only this EA's positions (false recommended, account-wide protection)
input bool           InpCloseOnSoftGuard  = true;               // Flatten first when entering the safety buffer
input bool           InpAllowDayFiller    = false;              // Allow tiny-risk day-filler trades if target hit but days short
input int            InpDeviationPoints   = 20;                 // Allowed deviation (points)
input int            InpMagic             = 20261213;           // EA magic number
input string         InpOrderComment      = "AF-CFD-1Stage";    // Order comment
input bool           InpResetStateOnStart = false;              // Clear persisted state on startup (dangerous)

input group "========== 3. Example strategy (replaceable) =========="
input ENUM_TIMEFRAMES InpTF              = PERIOD_H1;          // Strategy timeframe
input int            InpFastEMA          = 50;                 // Fast EMA
input int            InpSlowEMA          = 200;                // Slow EMA
input int            InpATRPeriod        = 14;                 // ATR period
input double         InpSL_ATR           = 1.5;                // SL = ATR x multiplier
input double         InpRR               = 2.0;                // TP/SL ratio
input double         InpRiskPctPerTrade  = 0.25;               // Risk per trade (% of initial balance)
input int            InpMaxTradesPerDay  = 3;                  // Max entries per day
input int            InpMaxPositions     = 1;                  // Max concurrent positions of this EA
input int            InpMaxSpreadPoints  = 20;                 // Max allowed spread (points)
input int            InpStartHour        = 0;                  // Session start (server hour)
input int            InpEndHour          = 23;                 // Session end (server hour)
input bool           InpAllowBuy         = true;
input bool           InpAllowSell        = true;
input double         InpBreakEvenAtR     = 1.0;                // Move SL to break-even at N x R; 0=off
input double         InpMaxLeverage      = 100.0;              // Effective leverage cap (1:100)
input bool           InpEnableLeverageCap= true;               // Enable leverage / notional exposure cap

input group "========== 4. Day boundary and notifications =========="
input int            InpDayOffsetHours   = 0;                  // Day-boundary offset (hours); 0=broker server day
input bool           InpEnableAlert      = true;               // Popup alerts
input bool           InpEnablePush       = false;              // Push to mobile (requires MetaQuotes ID)
input bool           InpEnableSound      = true;               // Sound alerts
input string         InpSoundFile        = "alert.wav";
input bool           InpShowPanel        = true;               // Chart info panel
input bool           InpVerboseLog       = true;               // Verbose logging

//--- Global internal variables -----------------------------------------------------
string   g_prefix        = "";
double   g_initBalance   = 0.0;
int      g_state         = STATE_RUNNING;
bool     g_softGuard     = false;
double   g_dayStartEquity= 0.0;
int      g_dayCount      = 0;
int      g_tradesToday   = 0;
datetime g_lastBarTime   = 0;
bool     g_startupOK     = false;

double   g_totalFloor = 0.0, g_dailyFloor = 0.0;
double   g_guardTotal = 0.0, g_guardDaily = 0.0, g_target = 0.0;
int      g_digits  = 5;
double   g_point   = 0.00001;

int      hFast = INVALID_HANDLE, hSlow = INVALID_HANDLE, hATR = INVALID_HANDLE;
datetime g_lastPanelLog = 0;

//+------------------------------------------------------------------+
//| Persistence helpers (MQL5 global variables hold doubles only)                            |
//+------------------------------------------------------------------+
string GV(string key)                 { return(g_prefix + key); }
double GetGV(string key, double def=0){ return(GlobalVariableCheck(GV(key)) ? GlobalVariableGet(GV(key)) : def); }
void   SetGV(string key, double v)    { GlobalVariableSet(GV(key), v); }

void ResetAllGV()
  {
   for(int i=GlobalVariablesTotal()-1; i>=0; i--)
     {
      string nm=GlobalVariableName(i);
      if(StringFind(nm,g_prefix)==0) GlobalVariableDel(nm);
     }
   Print("[AFCE] All persisted state for this EA cleared.");
  }

datetime ServerNow() { return((datetime)(TimeTradeServer() + InpDayOffsetHours*3600)); }

double DayTag(datetime t)
  {
   MqlDateTime st;
   TimeToStruct(t,st);
   return((double)(st.year*10000 + st.mon*100 + st.day));
  }

string StateName(int s)
  {
   switch(s)
     {
      case STATE_RUNNING:        return("Running RUNNING");
      case STATE_TARGET_REACHED: return("Target reached TARGET_REACHED");
      case STATE_PASSED:         return("Challenge passed PASSED");
      case STATE_BREACH_DAILY:   return("Daily floor breached BREACH_DAILY");
      case STATE_BREACH_TOTAL:   return("Total floor breached BREACH_TOTAL");
      case STATE_CONFIG_ERROR:   return("Config error CONFIG_ERROR");
     }
   return("UNKNOWN");
  }

//+------------------------------------------------------------------+
//| Notifications                                                              |
//+------------------------------------------------------------------+
void Notify(string msg, bool important=false)
  {
   Print(msg);
   if(important)
     {
      if(InpEnableAlert) Alert(msg);
      if(InpEnableSound) PlaySound(InpSoundFile);
      if(InpEnablePush)  SendNotification(msg);
     }
  }

//+------------------------------------------------------------------+
//| Flatten positions + delete orders                                                        |
//+------------------------------------------------------------------+
void CloseAllAndClean(bool closeAll)
  {
   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      ulong ticket=PositionGetTicket(i);
      if(ticket==0 || !PositionSelectByTicket(ticket)) continue;
      if(!closeAll && (long)PositionGetInteger(POSITION_MAGIC)!=InpMagic) continue;
      if(!trade.PositionClose(ticket,(ulong)InpDeviationPoints))
         PrintFormat("[AFCE] Position close failed ticket=%I64u retcode=%d %s",
                     ticket,trade.ResultRetcode(),trade.ResultRetcodeDescription());
     }
   for(int i=OrdersTotal()-1; i>=0; i--)
     {
      ulong ticket=OrderGetTicket(i);
      if(ticket==0 || !OrderSelect(ticket)) continue;
      if(!closeAll && (long)OrderGetInteger(ORDER_MAGIC)!=InpMagic) continue;
      if(!trade.OrderDelete(ticket))
         PrintFormat("[AFCE] Order delete failed ticket=%I64u retcode=%d",ticket,trade.ResultRetcode());
     }
  }

void HaltAll(int newState, string reason)
  {
   g_state=newState;
   SetGV("State",(double)newState);
   if(InpCloseOnBreach) CloseAllAndClean(!InpCloseOnlyMagic);
   Notify(StringFormat("[AFCE] State=%s | %s | Balance=%.2f Equity=%.2f",
                       StateName(newState),reason,
                       AccountInfoDouble(ACCOUNT_BALANCE),
                       AccountInfoDouble(ACCOUNT_EQUITY)),true);
  }

//+------------------------------------------------------------------+
//| Trading day / trade count tracking                                                  |
//+------------------------------------------------------------------+
void RecordTradingDay(datetime when)
  {
   double tag=DayTag(when);
   int n=(int)GetGV("DayCount",0);
   for(int i=0;i<n;i++)
      if(GetGV("Day_"+IntegerToString(i),-1)==tag) return;
   SetGV("Day_"+IntegerToString(n),tag);
   SetGV("DayCount",(double)(n+1));
   g_dayCount=n+1;
   PrintFormat("[AFCE] Trading day recorded %.0f, total %d days / need %d days",tag,g_dayCount,InpMinTradingDays);
  }

void BumpTradesToday()
  {
   double tag=DayTag(ServerNow());
   if(GetGV("TradesDayTag",0)!=tag)
     {
      SetGV("TradesDayTag",tag);
      SetGV("TradesToday",0);
     }
   int n=(int)GetGV("TradesToday",0)+1;
   SetGV("TradesToday",(double)n);
   g_tradesToday=n;
  }

int CountMagicPositions()
  {
   int c=0;
   for(int i=PositionsTotal()-1;i>=0;i--)
     {
      ulong t=PositionGetTicket(i);
      if(t==0 || !PositionSelectByTicket(t)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC)==InpMagic) c++;
     }
   return(c);
  }

//+------------------------------------------------------------------+
//| Startup self-check                                                          |
//+------------------------------------------------------------------+
bool StartupChecks()
  {
   bool ok=true;
   if(InpInitialBalance<0)                       { Print("[AFCE] Config error: InpInitialBalance cannot be negative"); ok=false; }
   if(InpDailyLossPct<=0 || InpDailyLossPct>=100){ Print("[AFCE] Config error: daily loss percent out of range"); ok=false; }
   if(InpMaxTotalDDPct<=0 || InpMaxTotalDDPct>=100){ Print("[AFCE] Config error: total drawdown percent out of range"); ok=false; }
   if(InpProfitTargetPct<=0)                    { Print("[AFCE] Config error: profit target must be > 0"); ok=false; }
   if(InpDailyLossPct>=InpMaxTotalDDPct)        { Print("[AFCE] Config error: daily allowance must be smaller than total drawdown (4% < 6%)"); ok=false; }
   if(InpMinTradingDays<1)                      { Print("[AFCE] Config error: minimum trading days must be >= 1"); ok=false; }
   if(InpFastEMA>=InpSlowEMA)                   { Print("[AFCE] Config error: fast EMA period must be smaller than slow EMA"); ok=false; }
   if(InpRiskPctPerTrade<=0 || InpRiskPctPerTrade>2.0){ Print("[AFCE] Config error: risk per trade should be in (0, 2]%"); ok=false; }
   if(InpStartHour<0||InpStartHour>23||InpEndHour<0||InpEndHour>23){ Print("[AFCE] Config error: session hours out of range"); ok=false; }

   long tradeMode=SymbolInfoInteger(_Symbol,SYMBOL_TRADE_MODE);
   if(tradeMode==SYMBOL_TRADE_MODE_DISABLED){ Print("[AFCE] Symbol is not tradable"); ok=false; }

   if((long)AccountInfoInteger(ACCOUNT_TRADE_MODE)==ACCOUNT_TRADE_MODE_REAL)
      Print("[AFCE] Warning: this is a live account. AcutixFunded evaluation and funded accounts run in simulated environments; verify you attached the EA correctly.");
   if(!(bool)AccountInfoInteger(ACCOUNT_TRADE_EXPERT))
      Print("[AFCE] Warning: algo trading is disabled on the account. Enable 'Algo Trading' in MT5.");
   if(!(bool)TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !(bool)MQLInfoInteger(MQL_TRADE_ALLOWED))
      Print("[AFCE] Warning: automated trading is disabled in the terminal or for this EA.");
   return(ok);
  }

//+------------------------------------------------------------------+
//| Derived floors                                                          |
//+------------------------------------------------------------------+
void ComputeLevels()
  {
   double dailyBase=(InpDailyLossBase==LOSS_BASE_DAYSTART)?g_dayStartEquity:g_initBalance;
   if(dailyBase<=0) dailyBase=g_initBalance;
   g_dailyFloor = dailyBase - dailyBase*InpDailyLossPct/100.0;
   g_totalFloor = g_initBalance*(1.0-InpMaxTotalDDPct/100.0);
   double buf   = g_initBalance*InpSafetyBufferPct/100.0;
   g_guardDaily = g_dailyFloor + buf;
   g_guardTotal = g_totalFloor + buf;
   g_target     = g_initBalance*(1.0+InpProfitTargetPct/100.0);
  }

//+------------------------------------------------------------------+
//| Risk engine (called on every tick and every 1s timer)                          |
//+------------------------------------------------------------------+
void RiskEngine()
  {
   double equity =AccountInfoDouble(ACCOUNT_EQUITY);
   double balance=AccountInfoDouble(ACCOUNT_BALANCE);
   double nowTag =DayTag(ServerNow());
   double storedTag=GetGV("DayTag",0);

   if(storedTag==0 || storedTag!=nowTag)
     {
      SetGV("DayTag",nowTag);
      SetGV("DayStartEquity",equity);
      SetGV("TradesToday",0);
      g_dayStartEquity=equity;
      g_tradesToday=0;
      if(storedTag!=0 && InpVerboseLog)
         PrintFormat("[AFCE] New trading day %.0f, day-start equity=%.2f",nowTag,equity);
     }
   else
     {
      g_dayStartEquity=GetGV("DayStartEquity",equity);
      g_tradesToday=(int)GetGV("TradesToday",0);
     }
   g_dayCount=(int)GetGV("DayCount",0);
   ComputeLevels();

   if(g_state==STATE_CONFIG_ERROR) return;
   if(g_state==STATE_BREACH_DAILY || g_state==STATE_BREACH_TOTAL || g_state==STATE_PASSED) return;

   //--- 1) Hard floors: 6% static max DD / 4% daily equity loss ---
   if(equity<=g_totalFloor)
     {
      HaltAll(STATE_BREACH_TOTAL,StringFormat("Equity %.2f hit the static max drawdown floor %.2f",equity,g_totalFloor));
      return;
     }
   if(equity<=g_dailyFloor)
     {
      HaltAll(STATE_BREACH_DAILY,StringFormat("Equity %.2f hit the daily loss floor %.2f",equity,g_dailyFloor));
      return;
     }

   //--- 2) Soft guard: halt near a floor to avoid spread/slippage breaches ---
   if(equity<=g_guardTotal || equity<=g_guardDaily)
     {
      if(!g_softGuard)
        {
         g_softGuard=true;
         if(InpCloseOnSoftGuard) CloseAllAndClean(!InpCloseOnlyMagic);
         Notify(StringFormat("[AFCE] Safety buffer entered: equity %.2f, daily guard %.2f / total guard %.2f; entries paused.",
                             equity,g_guardDaily,g_guardTotal),false);
        }
     }
   else g_softGuard=false;

   //--- 3) Profit target ---
   double basis=(InpTargetBasis==TARGET_BASIS_BALANCE)?balance:equity;
   if(g_state==STATE_RUNNING && basis>=g_target)
     {
      g_state=STATE_TARGET_REACHED;
      SetGV("State",(double)g_state);
      if(InpCloseOnBreach) CloseAllAndClean(!InpCloseOnlyMagic);
      Notify(StringFormat("[AFCE] Profit target %.2f reached (basis %.2f); equity-protection mode, no new entries; %d/%d trading days recorded.",
                          g_target,basis,g_dayCount,InpMinTradingDays),true);
     }

   //--- 4) Target + minimum trading days -> challenge complete ---
   if(g_state==STATE_TARGET_REACHED && g_dayCount>=InpMinTradingDays)
     {
      g_state=STATE_PASSED;
      SetGV("State",(double)g_state);
      if(InpCloseOnBreach) CloseAllAndClean(!InpCloseOnlyMagic);
      Notify(StringFormat("[AFCE] All challenge conditions met: target %.2f reached + %d trading days. Flatten positions, then confirm in the portal and request the funded account.",
                          g_target,g_dayCount),true);
     }
  }

//+------------------------------------------------------------------+
//| Position management: break-even stop                                                 |
//+------------------------------------------------------------------+
void ManagePositions()
  {
   if(InpBreakEvenAtR<=0) return;
   double minDist=(int)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*g_point;
   if(minDist<=0) minDist=g_point;

   for(int i=PositionsTotal()-1;i>=0;i--)
     {
      ulong t=PositionGetTicket(i);
      if(t==0 || !PositionSelectByTicket(t)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if((long)PositionGetInteger(POSITION_MAGIC)!=InpMagic) continue;

      ENUM_POSITION_TYPE type=(ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double op =PositionGetDouble(POSITION_PRICE_OPEN);
      double sl =PositionGetDouble(POSITION_SL);
      double tp =PositionGetDouble(POSITION_TP);
      double px =(type==POSITION_TYPE_BUY)?SymbolInfoDouble(_Symbol,SYMBOL_BID)
                                          :SymbolInfoDouble(_Symbol,SYMBOL_ASK);
      double r  =(sl==0)?0.0:MathAbs(op-sl);
      if(r<=0) continue;
      double gain=(type==POSITION_TYPE_BUY)?px-op:op-px;
      if(gain<r*InpBreakEvenAtR) continue;

      double newSL=(type==POSITION_TYPE_BUY)?op+minDist:op-minDist;
      bool improve=(type==POSITION_TYPE_BUY)?(sl==0 || newSL>sl):(sl==0 || newSL<sl);
      if(improve && trade.PositionModify(_Symbol,newSL,tp) && InpVerboseLog)
         PrintFormat("[AFCE] Break-even SL move ticket=%I64u -> %.5f",t,newSL);
     }
  }

//+------------------------------------------------------------------+
//| Lots / leverage                                                        |
//+------------------------------------------------------------------+
double CalcLots(double slDist)
  {
   double tickSize =SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   double tickValue=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_VALUE);
   if(tickSize<=0 || tickValue<=0) return(0.0);
   double lossPerLot=(slDist/tickSize)*tickValue;
   if(lossPerLot<=0) return(0.0);

   double riskMoney=g_initBalance*InpRiskPctPerTrade/100.0;
   double lots=riskMoney/lossPerLot;

   double step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   double minV=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   double maxV=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
   if(step<=0) step=minV;
   lots=MathFloor(lots/step)*step;
   lots=MathMax(minV,MathMin(maxV,lots));
   return(NormalizeDouble(lots,2));
  }

bool LeverageOK(double lots, double price, ENUM_ORDER_TYPE ot)
  {
   if(!InpEnableLeverageCap) return(true);
   double equity=AccountInfoDouble(ACCOUNT_EQUITY);
   if(equity<=0) return(false);
   double contract=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_CONTRACT_SIZE);
   double notional=lots*contract*price;          // approx: quote currency = account currency
   double eff=notional/equity;
   if(eff>InpMaxLeverage)
     {
      if(InpVerboseLog) PrintFormat("[AFCE] Order rejected: effective leverage %.2f > cap %.2f",eff,InpMaxLeverage);
      return(false);
     }
   double margin=0.0;
   if(OrderCalcMargin(ot,_Symbol,lots,price,margin) && margin>equity*0.8)
     {
      if(InpVerboseLog) PrintFormat("[AFCE] Order rejected: estimated margin %.2f > 80%% of equity",margin);
      return(false);
     }
   return(true);
  }

//+------------------------------------------------------------------+
//| Whether new entries are allowed                                                     |
//+------------------------------------------------------------------+
bool CanOpenNewTrade()
  {
   if(!g_startupOK || g_softGuard) return(false);
   if(g_state!=STATE_RUNNING && !(g_state==STATE_TARGET_REACHED && InpAllowDayFiller)) return(false);
   if(!(bool)TerminalInfoInteger(TERMINAL_TRADE_ALLOWED)) return(false);
   if(!(bool)MQLInfoInteger(MQL_TRADE_ALLOWED)) return(false);
   if(!(bool)AccountInfoInteger(ACCOUNT_TRADE_EXPERT)) return(false);
   if(g_tradesToday>=InpMaxTradesPerDay) return(false);
   if(CountMagicPositions()>=InpMaxPositions) return(false);
   return(true);
  }

//+------------------------------------------------------------------+
//| Example strategy: H1 trend filter + breakout + ATR stop (replaceable)               |
//+------------------------------------------------------------------+
void TryStrategy()
  {
   if(!CanOpenNewTrade()) return;

   datetime now=ServerNow();
   MqlDateTime st; TimeToStruct(now,st);
   if(InpStartHour<=InpEndHour)
     { if(st.hour<InpStartHour || st.hour>InpEndHour) return; }
   else
     { if(st.hour<InpStartHour && st.hour>InpEndHour) return; }

   long spread=(long)SymbolInfoInteger(_Symbol,SYMBOL_SPREAD);
   if(spread>InpMaxSpreadPoints) return;

   datetime bt=iTime(_Symbol,InpTF,0);
   if(bt==g_lastBarTime) return;
   g_lastBarTime=bt;
   SetGV("LastBarTime",(double)bt);

   if(BarsCalculated(hFast)<InpSlowEMA+10 || BarsCalculated(hSlow)<InpSlowEMA+10
      || BarsCalculated(hATR)<InpATRPeriod+10) return;

   double f[],s[],a[];
   ArraySetAsSeries(f,true); ArraySetAsSeries(s,true); ArraySetAsSeries(a,true);
   if(CopyBuffer(hFast,0,1,3,f)!=3) return;
   if(CopyBuffer(hSlow,0,1,3,s)!=3) return;
   if(CopyBuffer(hATR ,0,1,2,a)!=2) return;

   double atr=a[0];
   double c1=iClose(_Symbol,InpTF,1);
   double h2=iHigh (_Symbol,InpTF,2);
   double l2=iLow  (_Symbol,InpTF,2);
   if(atr<=0) return;

   int sig=0;
   if(InpAllowBuy  && f[0]>s[0] && c1>f[0] && c1>h2) sig= 1;
   if(InpAllowSell && f[0]<s[0] && c1<f[0] && c1<l2) sig=-1;
   if(sig==0) return;

   double slDist=atr*InpSL_ATR;
   double minDist=(int)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*g_point;
   if(slDist<minDist) slDist=minDist;

   double price=(sig>0)?SymbolInfoDouble(_Symbol,SYMBOL_ASK):SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double sl=(sig>0)?price-slDist:price+slDist;
   double tp=(sig>0)?price+slDist*InpRR:price-slDist*InpRR;
   sl=NormalizeDouble(sl,g_digits);
   tp=NormalizeDouble(tp,g_digits);

   double lots=CalcLots(slDist);
   if(lots<=0) return;
   ENUM_ORDER_TYPE ot=(sig>0)?ORDER_TYPE_BUY:ORDER_TYPE_SELL;
   if(!LeverageOK(lots,price,ot)) return;

   bool ok=(sig>0)?trade.Buy(lots,_Symbol,0.0,sl,tp,InpOrderComment)
                  :trade.Sell(lots,_Symbol,0.0,sl,tp,InpOrderComment);
   if(ok)
     {
      if(InpVerboseLog)
         PrintFormat("[AFCE] Open %s %.2f lots @ %.5f SL=%.5f TP=%.5f risk=%.2f %s",
                     (sig>0?"BUY":"SELL"),lots,price,sl,tp,
                     InpRiskPctPerTrade,AccountInfoString(ACCOUNT_CURRENCY));
      if(g_state==STATE_TARGET_REACHED && InpAllowDayFiller)
         Print("[AFCE] Day-filler mode: this trade only adds a trading day; risk is capped by the engine.");
     }
   else
      PrintFormat("[AFCE] Order failed retcode=%d %s",
                  trade.ResultRetcode(),trade.ResultRetcodeDescription());
  }

//+------------------------------------------------------------------+
//| Chart panel                                                          |
//+------------------------------------------------------------------+
void UpdatePanel()
  {
   if(!InpShowPanel) return;
   double equity =AccountInfoDouble(ACCOUNT_EQUITY);
   double balance=AccountInfoDouble(ACCOUNT_BALANCE);
   double basis  =(InpTargetBasis==TARGET_BASIS_BALANCE)?balance:equity;
   string s="";
   s+="==================================================\n";
   s+="  AcutixFunded | One-Step CFD Challenge Guard EA  v1.00\n";
   s+="==================================================\n";
   s+=StringFormat(" State      : %s%s\n",StateName(g_state),g_softGuard?"  [Safety buffer - entries paused]":"");
   s+=StringFormat(" Initial     : %s %.2f\n",AccountInfoString(ACCOUNT_CURRENCY),g_initBalance);
   s+=StringFormat(" Bal/Equity  : %.2f / %.2f\n",balance,equity);
   s+="--------------------------------------------------\n";
   s+=StringFormat(" Target      : %.2f   Current %.2f   Progress %.1f%%\n",
                   g_target,basis,MathMax(0.0,(basis/g_initBalance-1.0)*100.0/InpProfitTargetPct*100.0));
   s+=StringFormat(" Daily floor : %.2f   Headroom %.2f\n",g_dailyFloor,equity-g_dailyFloor);
   s+=StringFormat(" Total floor : %.2f   Headroom %.2f\n",g_totalFloor,equity-g_totalFloor);
   s+=StringFormat(" Soft guard  : daily %.2f / total %.2f (buffer %.2f%%)\n",
                   g_guardDaily,g_guardTotal,InpSafetyBufferPct);
   s+=StringFormat(" Day start   : %.2f   Entries today %d/%d\n",
                   g_dayStartEquity,g_tradesToday,InpMaxTradesPerDay);
   s+=StringFormat(" Days        : %d / %d (this EA's trades only)\n",g_dayCount,InpMinTradingDays);
   s+=StringFormat(" Positions   : %d / %d   Leverage cap 1:%.0f\n",
                   CountMagicPositions(),InpMaxPositions,InpMaxLeverage);
   s+=StringFormat(" Day boundary: server day +%d h   Ref day %.0f\n",
                   InpDayOffsetHours,DayTag(ServerNow()));
   s+="--------------------------------------------------\n";
   s+=" Rules: 10% target | 4% daily loss | 6% static max DD | min 3 days\n";
   s+=" Allowed: news trading / EAs / weekend holding / no consistency rule\n";
   s+="  See AcutixFundedEA_FullManual.md\n";
   Comment(s);
  }

//+------------------------------------------------------------------+
//| Event entry points                                                          |
//+------------------------------------------------------------------+
int OnInit()
  {
   g_prefix=StringFormat("AFCE_%I64d_%s_",(long)AccountInfoInteger(ACCOUNT_LOGIN),_Symbol);
   g_digits=(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
   g_point =SymbolInfoDouble(_Symbol,SYMBOL_POINT);
   if(g_point<=0) g_point=0.00001;

   if(InpResetStateOnStart) ResetAllGV();

   if(InpInitialBalance>0) g_initBalance=InpInitialBalance;
   else
     {
      double saved=GetGV("InitBalance",0);
      g_initBalance=(saved>0)?saved:AccountInfoDouble(ACCOUNT_BALANCE);
     }
   SetGV("InitBalance",g_initBalance);

   if(!GlobalVariableCheck(GV("State"))) SetGV("State",(double)STATE_RUNNING);
   g_state=(int)GetGV("State",STATE_RUNNING);
   g_dayStartEquity=GetGV("DayStartEquity",AccountInfoDouble(ACCOUNT_EQUITY));
   g_dayCount=(int)GetGV("DayCount",0);
   g_lastBarTime=(datetime)GetGV("LastBarTime",0);
   ComputeLevels();

   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetDeviationInPoints((ulong)InpDeviationPoints);
   trade.SetTypeFillingBySymbol(_Symbol);

   hFast=iMA (_Symbol,InpTF,InpFastEMA,0,MODE_EMA,PRICE_CLOSE);
   hSlow=iMA (_Symbol,InpTF,InpSlowEMA,0,MODE_EMA,PRICE_CLOSE);
   hATR =iATR(_Symbol,InpTF,InpATRPeriod);
   if(hFast==INVALID_HANDLE || hSlow==INVALID_HANDLE || hATR==INVALID_HANDLE)
     { Print("[AFCE] Failed to create indicator handles"); g_startupOK=false; g_state=STATE_CONFIG_ERROR; return(INIT_FAILED); }

   g_startupOK=StartupChecks();
   if(!g_startupOK)
     {
      g_state=STATE_CONFIG_ERROR;
      SetGV("State",(double)g_state);
      Notify("[AFCE] Startup self-check failed; the EA will not open positions. Check the Experts log and inputs.",true);
      return(INIT_PARAMETERS_INCORRECT);
     }
   if(g_state==STATE_CONFIG_ERROR)
     {
      g_state=STATE_RUNNING;
      SetGV("State",(double)g_state);
      Print("[AFCE] Self-check recovered; state reset from CONFIG_ERROR to RUNNING (floors and day count kept).");
     }

   EventSetTimer(1);
   PrintFormat("[AFCE] Startup complete | Account=%I64d Symbol=%s Initial=%.2f Target=%.2f Daily floor=%.2f Total floor=%.2f State=%s",
               (long)AccountInfoInteger(ACCOUNT_LOGIN),_Symbol,g_initBalance,
               g_target,g_dailyFloor,g_totalFloor,StateName(g_state));
   if(g_state!=STATE_RUNNING)
      Print("[AFCE] Loaded persisted state: EA is halted. To reset, set InpResetStateOnStart=true and re-attach (make sure the rules allow it).");
   return(INIT_SUCCEEDED);
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(hFast!=INVALID_HANDLE) IndicatorRelease(hFast);
   if(hSlow!=INVALID_HANDLE) IndicatorRelease(hSlow);
   if(hATR !=INVALID_HANDLE) IndicatorRelease(hATR);
   Comment("");
   PrintFormat("[AFCE] EA removed reason=%d; persisted state kept.",reason);
  }

void OnTick()
  {
   RiskEngine();
   UpdatePanel();
   ManagePositions();
   TryStrategy();
  }

void OnTimer()
  {
   // Equity guard still active without ticks (key protection when floating loss grows)
   RiskEngine();
   UpdatePanel();
   ManagePositions();
  }

void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
  {
   if(trans.type!=TRADE_TRANSACTION_DEAL_ADD) return;
   if(!HistoryDealSelect(trans.deal)) return;
   if(HistoryDealGetString(trans.deal,DEAL_SYMBOL)!=_Symbol) return;
   if((long)HistoryDealGetInteger(trans.deal,DEAL_MAGIC)!=(long)InpMagic) return;
   long entry=(long)HistoryDealGetInteger(trans.deal,DEAL_ENTRY);
   if(entry!=DEAL_ENTRY_IN && entry!=DEAL_ENTRY_INOUT) return;
   datetime t=(datetime)HistoryDealGetInteger(trans.deal,DEAL_TIME);
   RecordTradingDay(t);
   BumpTradesToday();
  }
//+------------------------------------------------------------------+
