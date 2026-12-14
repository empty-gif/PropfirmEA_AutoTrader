//+------------------------------------------------------------------+
//| AcutixFundedEA.mq5                                               |
//| AcutixFunded One-Step CFD $50k - lightweight EA                  |
//| 10% target / 4% daily loss / 6% static DD / min 3 days / 1:100   |
//| Single file, 11 inputs. See AcutixFundedEA_QuickGuide.md         |
//+------------------------------------------------------------------+
#property strict
#include <Trade\Trade.mqh>
CTrade trade;

input double InpInitial      = 50000;    // Initial account balance
input double InpTargetPct    = 10;       // Profit target %
input double InpDailyPct     = 4;        // Max daily loss %
input double InpDDPct        = 6;        // Static max drawdown %
input int    InpMinDays      = 3;        // Minimum trading days
input double InpRiskPct      = 0.25;     // Risk per trade, % of initial balance
input double InpBuffer       = 100;      // Pause entries when this close to a floor (USD)
input int    InpMaxSpread    = 20;       // Max spread (points)
input int    InpMaxTradesDay = 3;        // Max entries per day
input int    InpMagic        = 20261213; // Magic number
input bool   InpPanel        = true;     // Show chart panel

//--- Fixed example-strategy settings: replace TryEntry() to use your own strategy
#define FAST   50
#define SLOW   200
#define ATRP   14
#define SLATR  1.5
#define RR     2.0
#define TF     PERIOD_H1

string P;                                   // Global-variable prefix (isolated per account)
double B0, Target, TotalFloor, DayStart, DayFloor;
int    State=0;                              // 0=running 1=halted
int    Days=0, TradesToday=0;
datetime LastBar=0;
int    hFast=INVALID_HANDLE, hSlow=INVALID_HANDLE, hATR=INVALID_HANDLE;

//--- Only 4 values are persisted
double G(string k,double d=0){ return(GlobalVariableCheck(P+k)?GlobalVariableGet(P+k):d); }
void   S(string k,double v) { GlobalVariableSet(P+k,v); }
double DayTag(){ MqlDateTime t; TimeToStruct(TimeTradeServer(),t); return((double)(t.year*10000+t.mon*100+t.day)); }

//+------------------------------------------------------------------+
void Flat()
  {
   for(int i=PositionsTotal()-1;i>=0;i--)
     { ulong t=PositionGetTicket(i); if(t>0) trade.PositionClose(t,20); }
   for(int i=OrdersTotal()-1;i>=0;i--)
     { ulong t=OrderGetTicket(i);    if(t>0) trade.OrderDelete(t); }
  }

void Halt(string why)
  {
   State=1; S("State",1);
   Flat();
   string msg="[AF-Lite] "+why+" | Balance="+DoubleToString(AccountInfoDouble(ACCOUNT_BALANCE),2)
              +" Equity="+DoubleToString(AccountInfoDouble(ACCOUNT_EQUITY),2);
   Print(msg); Alert(msg);
  }

//--- Core: compute 3 floors and evaluate
void Check()
  {
   double eq =AccountInfoDouble(ACCOUNT_EQUITY);
   double bal=AccountInfoDouble(ACCOUNT_BALANCE);
   double tag=DayTag();
   if(G("DayTag",0)!=tag){ S("DayTag",tag); S("DayStart",eq); TradesToday=0; }
   DayStart  =G("DayStart",eq);
   DayFloor  =DayStart-B0*InpDailyPct/100.0;
   Days      =(int)G("Days",0);
   State     =(int)G("State",0);

   if(State!=0) return;
   if(eq<=TotalFloor){ Halt("Static max drawdown floor hit "+DoubleToString(TotalFloor,2)); return; }
   if(eq<=DayFloor)  { Halt("Daily loss floor hit "+DoubleToString(DayFloor,2));    return; }
   if(bal>=Target)
     {
      if(Days>=InpMinDays) Halt("Challenge complete: target reached with "+IntegerToString(Days)+" trading days. Log in to the portal to confirm");
      else                 Halt("Target reached "+DoubleToString(Target,2)+", but only "+IntegerToString(Days)+"/"+IntegerToString(InpMinDays)+" trading days. Place 1 tiny manual trade per day; the portal is authoritative");
     }
  }

//+------------------------------------------------------------------+
double Lots(double d)
  {
   double ts=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   double tv=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_VALUE);
   if(ts<=0 || tv<=0) return(0);
   double step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   double vmin=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   double vmax=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
   double lossPerLot=(d/ts)*tv;
   if(lossPerLot<=0) return(0);
   if(step<=0) step=vmin;
   double lots=MathFloor((B0*InpRiskPct/100.0/lossPerLot)/step)*step;
   return(NormalizeDouble(MathMax(vmin,MathMin(vmax,lots)),2));
  }

int MyPositions()
  {
   int c=0;
   for(int i=PositionsTotal()-1;i>=0;i--)
     {
      ulong t=PositionGetTicket(i);
      if(t>0 && PositionSelectByTicket(t)
         && PositionGetString(POSITION_SYMBOL)==_Symbol
         && (long)PositionGetInteger(POSITION_MAGIC)==InpMagic) c++;
     }
   return(c);
  }

void NoteDay()
  {
   double tag=DayTag();
   if(G("LastDay",0)!=tag){ S("LastDay",tag); S("Days",(double)(Days+1)); Days++; }
   TradesToday++;
   Print("[AF-Lite] Trading day recorded "+DoubleToString(tag,0)+", total "+IntegerToString(Days)+"/"+IntegerToString(InpMinDays));
  }

//--- Example strategy: H1 dual-EMA filter + breakout + ATR stop (replaceable)
void TryEntry()
  {
   if(State!=0 || TradesToday>=InpMaxTradesDay || MyPositions()>=1) return;
   if((int)SymbolInfoInteger(_Symbol,SYMBOL_SPREAD)>InpMaxSpread) return;
   double eq=AccountInfoDouble(ACCOUNT_EQUITY);
   if(eq<=DayFloor+InpBuffer || eq<=TotalFloor+InpBuffer) return;   // Simple buffer
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED)) return;
   if(!AccountInfoInteger(ACCOUNT_TRADE_EXPERT)) return;

   datetime bt=iTime(_Symbol,TF,0);
   if(bt==LastBar) return;
   LastBar=bt;
   if(BarsCalculated(hFast)<SLOW+10 || BarsCalculated(hSlow)<SLOW+10 || BarsCalculated(hATR)<ATRP+10) return;

   double f[],s[],a[];
   ArraySetAsSeries(f,true); ArraySetAsSeries(s,true); ArraySetAsSeries(a,true);
   if(CopyBuffer(hFast,0,1,3,f)!=3 || CopyBuffer(hSlow,0,1,3,s)!=3 || CopyBuffer(hATR,0,1,2,a)!=2) return;
   double atr=a[0], c1=iClose(_Symbol,TF,1), h2=iHigh(_Symbol,TF,2), l2=iLow(_Symbol,TF,2);
   if(atr<=0) return;

   int sig=0;
   if(f[0]>s[0] && c1>f[0] && c1>h2) sig= 1;
   if(f[0]<s[0] && c1<f[0] && c1<l2) sig=-1;
   if(sig==0) return;

   int    dig =(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
   double pt  =SymbolInfoDouble(_Symbol,SYMBOL_POINT);
   double dist=atr*SLATR;
   double minD=(int)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*pt;
   if(dist<minD) dist=minD;
   double price=(sig>0)?SymbolInfoDouble(_Symbol,SYMBOL_ASK):SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double sl=NormalizeDouble((sig>0)?price-dist:price+dist,dig);
   double tp=NormalizeDouble((sig>0)?price+dist*RR:price-dist*RR,dig);
   double lots=Lots(dist);
   if(lots<=0) return;

   bool ok=(sig>0)?trade.Buy(lots,_Symbol,0.0,sl,tp,"AF-Simple")
                  :trade.Sell(lots,_Symbol,0.0,sl,tp,"AF-Simple");
   if(ok){ NoteDay(); Print("[AF-Lite] Open "+(sig>0?"BUY":"SELL")+" "+DoubleToString(lots,2)+" @ "+DoubleToString(price,dig)); }
   else Print("[AF-Lite] Order failed retcode="+IntegerToString((int)trade.ResultRetcode()));
  }

//+------------------------------------------------------------------+
void Panel()
  {
   if(!InpPanel) return;
   double eq=AccountInfoDouble(ACCOUNT_EQUITY), bal=AccountInfoDouble(ACCOUNT_BALANCE);
   Comment("===== AcutixFunded Lite =====\n",
           "State    : ",(State==0?"Running":"Halted (no new entries)"),"\n",
           "Target   : ",DoubleToString(Target,2),"  |  Current ",DoubleToString(bal,2),"\n",
           "Daily floor : ",DoubleToString(DayFloor,2),"  (left ",DoubleToString(eq-DayFloor,2),")\n",
           "Total floor : ",DoubleToString(TotalFloor,2),"  (left ",DoubleToString(eq-TotalFloor,2),")\n",
           "Days     : ",IntegerToString(Days),"/",IntegerToString(InpMinDays),
                 "  |  Entries today ",IntegerToString(TradesToday),"/",IntegerToString(InpMaxTradesDay),"\n",
           "----------------------------\n",
           "Rules: 10% target | 4% daily loss | 6% static DD | 3 days | 1:100\n",
           "Allowed: news / EAs / weekend holding / no consistency rule");
  }

//+------------------------------------------------------------------+
int OnInit()
  {
   P="AF"+IntegerToString((long)AccountInfoInteger(ACCOUNT_LOGIN))+"_";
   B0=InpInitial;
   Target=B0*(1+InpTargetPct/100.0);
   TotalFloor=B0*(1-InpDDPct/100.0);          // Static: baseline is always the initial balance
   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetDeviationInPoints(20);
   trade.SetTypeFillingBySymbol(_Symbol);
   hFast=iMA(_Symbol,TF,FAST,0,MODE_EMA,PRICE_CLOSE);
   hSlow=iMA(_Symbol,TF,SLOW,0,MODE_EMA,PRICE_CLOSE);
   hATR =iATR(_Symbol,TF,ATRP);
   if(hFast==INVALID_HANDLE||hSlow==INVALID_HANDLE||hATR==INVALID_HANDLE) return(INIT_FAILED);
   EventSetTimer(1);
   Print("[AF-Lite] Started | Initial ",DoubleToString(B0,2),
         " | Target ",DoubleToString(Target,2),
         " | Total floor ",DoubleToString(TotalFloor,2),
         " | Days recorded ",IntegerToString((int)G("Days",0))," trading days");
   return(INIT_SUCCEEDED);
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(hFast!=INVALID_HANDLE) IndicatorRelease(hFast);
   if(hSlow!=INVALID_HANDLE) IndicatorRelease(hSlow);
   if(hATR !=INVALID_HANDLE) IndicatorRelease(hATR);
   Comment("");
  }

void OnTick()  { Check(); Panel(); TryEntry(); }
void OnTimer() { Check(); Panel(); TryEntry(); }   // Floors still checked on equity when no ticks arrive
//+------------------------------------------------------------------+
