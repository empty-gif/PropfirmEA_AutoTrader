//+------------------------------------------------------------------+
//| AcutixFunded_ScalperV8.mq5                                       |
//| One-Step CFD $50k risk shell + Scalper V8 (M5 scalping)          |
//| 10% target / 4% daily loss / 6% static DD / min 3 days / 1:100   |
//| Single file, no external dependencies. See EA_Comparison.md      |
//+------------------------------------------------------------------+
#property strict
#include <Trade\Trade.mqh>
CTrade trade;

//--- Common risk inputs (identical across all 3 EAs) --------------------------------
input double InpInitial        = 50000;    // Initial account balance
input double InpTargetPct      = 10;       // Profit target %
input double InpDailyPct       = 4;        // Max daily loss %
input double InpDDPct          = 6;        // Static max drawdown %
input int    InpMinDays        = 3;        // Minimum trading days
input double InpRiskPct        = 0.25;     // Base risk per trade, % of initial balance
input double InpBuffer         = 100;      // Pause entries when this close to a floor (USD)
input int    InpMaxPositions   = 1;        // Max concurrent positions
input int    InpUtcOffsetHours = 99;       // Server offset from UTC in hours; 99=auto-detect
input int    InpMagic          = 20261213; // Magic number (change when attaching to multiple charts)
input bool   InpPanel          = true;     // Show chart panel

//--- Strategy-specific inputs --------------------------------------------------
input double InpMaxSpreadPips   = 1.0;   // Max spread (pips)
input int    InpMaxTradesDay    = 8;     // Max entries per day
input double InpBreakEvenR      = 0.5;   // Move SL to break-even at N x R; 0=off
input int    InpTimeExitMin     = 20;    // Exit after 20 min if TP not reached and near break-even
input double InpSLPips          = 7;     // Stop loss (pips, EURUSD baseline)
input double InpTPPips          = 10;    // Take profit (pips, EURUSD baseline)
input int    InpMinScore        = 3;     // Minimum signal score
input bool   InpUseReversal     = false; // Enable REVERSAL entries (high risk)
input bool   InpUseCompounding  = true;  // Dynamic risk on win/loss streaks

//--- Shared globals --------------------------------------------------------
string P;
double B0, Target, TotalFloor, DayStart, DayFloor, g_point;
int    State=0, Days=0, TradesToday=0;
datetime LastBar=0;
string EA_NAME="Scalper V8";
string EA_TAG="AF-SC";
#define TF       PERIOD_M5
#define TF_HR    PERIOD_H1
#define RSI_P    14
#define EMA_F    21
#define EMA_S    50
#define ATR_P    14
#define LOOK     12
#define LP_H1    9
#define LP_H2    12
#define NP_H1    14
#define NP_H2    17
int hRSI=INVALID_HANDLE,hEMAf=INVALID_HANDLE,hEMAs=INVALID_HANDLE,hATR=INVALID_HANDLE;
int g_streak=0;
datetime g_pauseUntil=0;

//--- Persistence / time conversion ------------------------------------------------
double G(string k,double d=0){ return(GlobalVariableCheck(P+k)?GlobalVariableGet(P+k):d); }
void   S(string k,double v) { GlobalVariableSet(P+k,v); }
double DayTag(){ MqlDateTime t; TimeToStruct(TimeTradeServer(),t); return((double)(t.year*10000+t.mon*100+t.day)); }
int    UtcOffsetSec(){ return(InpUtcOffsetHours!=99 ? InpUtcOffsetHours*3600 : (int)(TimeTradeServer()-TimeGMT())); }
datetime UtcNow(){ return(TimeTradeServer()-UtcOffsetSec()); }
datetime ServerFromUtc(datetime u){ return(u+UtcOffsetSec()); }
double PipSize(){ return(10.0*g_point); }
double SpreadPips(){ return((double)SymbolInfoInteger(_Symbol,SYMBOL_SPREAD)*g_point/PipSize()); }
int    UtcHour(){ MqlDateTime t; TimeToStruct(UtcNow(),t); return(t.hour); }

//--- Flatten / halt ------------------------------------------------------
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
   string msg="["+EA_NAME+"] "+why+" | Balance="+DoubleToString(AccountInfoDouble(ACCOUNT_BALANCE),2)
              +" Equity="+DoubleToString(AccountInfoDouble(ACCOUNT_EQUITY),2);
   Print(msg); Alert(msg);
  }

//--- Core: 3 floors and evaluation (identical across all 3 EAs) -------------------------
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

//--- Lots / positions / trading days --------------------------------------------
double Lots(double d,double mult=1.0)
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
   double lots=MathFloor((B0*InpRiskPct/100.0*mult/lossPerLot)/step)*step;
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
   Print("["+EA_NAME+"] Trading day recorded "+DoubleToString(tag,0)+", total "+IntegerToString(Days)+"/"+IntegerToString(InpMinDays));
  }

//--- Common order wrapper --------------------------------------------------------
void Open(int sig,double slDist,double tpDist,double mult=1.0)
  {
   int    dig=(int)SymbolInfoInteger(_Symbol,SYMBOL_DIGITS);
   double minD=(int)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*g_point;
   if(slDist<minD) slDist=minD;
   double price=(sig>0)?SymbolInfoDouble(_Symbol,SYMBOL_ASK):SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double sl=NormalizeDouble((sig>0)?price-slDist:price+slDist,dig);
   double tp=NormalizeDouble((sig>0)?price+tpDist:price-tpDist,dig);
   double lots=Lots(slDist,mult);
   if(lots<=0) return;
   // 1:100 effective leverage cap (approx: quote currency = account currency)
   double eq=AccountInfoDouble(ACCOUNT_EQUITY);
   double notional=lots*SymbolInfoDouble(_Symbol,SYMBOL_TRADE_CONTRACT_SIZE)*price;
   if(eq>0 && notional/eq>100.0) return;
   bool ok=(sig>0)?trade.Buy(lots,_Symbol,0.0,sl,tp,EA_TAG)
                  :trade.Sell(lots,_Symbol,0.0,sl,tp,EA_TAG);
   if(ok){ NoteDay(); Print("["+EA_NAME+"] Open "+(sig>0?"BUY":"SELL")+" "+DoubleToString(lots,2)
                           +" @ "+DoubleToString(price,dig)+" SL="+DoubleToString(sl,dig)
                           +" TP="+DoubleToString(tp,dig)); }
   else Print("["+EA_NAME+"] Order failed retcode="+IntegerToString((int)trade.ResultRetcode()));
  }

//--- Shared position management: break-even + time exit -------------------------------
void Manage()
  {
   double minD=(int)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*g_point;
   if(minD<=0) minD=g_point;
   for(int i=PositionsTotal()-1;i>=0;i--)
     {
      ulong t=PositionGetTicket(i);
      if(t==0 || !PositionSelectByTicket(t)) continue;
      if((long)PositionGetInteger(POSITION_MAGIC)!=InpMagic) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      ENUM_POSITION_TYPE tp_=(ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double op=PositionGetDouble(POSITION_PRICE_OPEN);
      double sl=PositionGetDouble(POSITION_SL);
      double tpx=PositionGetDouble(POSITION_TP);
      double px =(tp_==POSITION_TYPE_BUY)?SymbolInfoDouble(_Symbol,SYMBOL_BID):SymbolInfoDouble(_Symbol,SYMBOL_ASK);
      double r=MathAbs(op-sl);
      double gain=(tp_==POSITION_TYPE_BUY)?px-op:op-px;
      if(r<=0) continue;
      if(InpBreakEvenR>0 && gain>=r*InpBreakEvenR)
        {
         double nsl=(tp_==POSITION_TYPE_BUY)?op+minD:op-minD;
         bool imp=(tp_==POSITION_TYPE_BUY)?(sl==0 || nsl>sl):(sl==0 || nsl<sl);
         if(imp) trade.PositionModify(_Symbol,nsl,tpx);
        }
      if(InpTimeExitMin>0)
        {
         datetime pt=(datetime)PositionGetInteger(POSITION_TIME);
         if((TimeTradeServer()-pt)/60>=InpTimeExitMin && gain<r*0.3) trade.PositionClose(t,20);
        }
     }
  }

//--- Panel ------------------------------------------------------------
void Panel()
  {
   if(!InpPanel) return;
   double eq=AccountInfoDouble(ACCOUNT_EQUITY), bal=AccountInfoDouble(ACCOUNT_BALANCE);
   Comment("===== "+EA_NAME+" =====\n",
           "State    : ",(State==0?"Running":"Halted (no new entries)"),"\n",
           "Target   : ",DoubleToString(Target,2),"  |  Current ",DoubleToString(bal,2),"\n",
           "Daily floor : ",DoubleToString(DayFloor,2),"  (left ",DoubleToString(eq-DayFloor,2),")\n",
           "Total floor : ",DoubleToString(TotalFloor,2),"  (left ",DoubleToString(eq-TotalFloor,2),")\n",
           "Days     : ",IntegerToString(Days),"/",IntegerToString(InpMinDays),
                 "  |  Entries today ",IntegerToString(TradesToday),"/",IntegerToString(InpMaxTradesDay),"\n",
           "UTC hour : ",IntegerToString(UtcHour()),"  |  Spread ",DoubleToString(SpreadPips(),2)," pips\n",
           "----------------------------\n",
           "Rules: 10% target | 4% daily loss | 6% static DD | 3 days | 1:100");
  }

//--- Strategy functions (differ per EA) ------------------------------------------
bool OnInitEx()
  {
   hRSI =iRSI(_Symbol,TF,RSI_P,PRICE_CLOSE);
   hEMAf=iMA (_Symbol,TF,EMA_F,0,MODE_EMA,PRICE_CLOSE);
   hEMAs=iMA (_Symbol,TF,EMA_S,0,MODE_EMA,PRICE_CLOSE);
   hATR =iATR(_Symbol,TF,ATR_P);
   return(hRSI!=INVALID_HANDLE && hEMAf!=INVALID_HANDLE && hEMAs!=INVALID_HANDLE && hATR!=INVALID_HANDLE);
  }
void OnDeinitEx()
  {
   if(hRSI !=INVALID_HANDLE) IndicatorRelease(hRSI);
   if(hEMAf!=INVALID_HANDLE) IndicatorRelease(hEMAf);
   if(hEMAs!=INVALID_HANDLE) IndicatorRelease(hEMAs);
   if(hATR !=INVALID_HANDLE) IndicatorRelease(hATR);
  }

bool InKillZone()
  {
   int h=UtcHour();
   return((h>=LP_H1 && h<LP_H2) || (h>=NP_H1 && h<NP_H2));   // London Peak + NY Peak
  }

double RiskMult()
  {
   if(!InpUseCompounding) return(1.0);
   if(g_streak>=5) return(1.50);
   if(g_streak>=3) return(1.25);
   if(g_streak<=-2) return(0.70);
   return(1.0);
  }

void TryEntry()
  {
   if(State!=0 || TradesToday>=InpMaxTradesDay || MyPositions()>=InpMaxPositions) return;
   if(!InKillZone() || SpreadPips()>InpMaxSpreadPips) return;
   if(TimeTradeServer()<g_pauseUntil) return;             // 3 consecutive losses -> 5 min pause
   double eq=AccountInfoDouble(ACCOUNT_EQUITY);
   if(eq<=DayFloor+InpBuffer || eq<=TotalFloor+InpBuffer) return;
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED)) return;
   if(!AccountInfoInteger(ACCOUNT_TRADE_EXPERT)) return;
   datetime bt=iTime(_Symbol,TF,0);
   if(bt==LastBar) return;
   LastBar=bt;

   MqlRates r[]; ArraySetAsSeries(r,true);
   if(CopyRates(_Symbol,TF,1,LOOK+2,r)<LOOK+2) return;
   double rv[],ef[],es[],av[];
   ArraySetAsSeries(rv,true); ArraySetAsSeries(ef,true);
   ArraySetAsSeries(es,true); ArraySetAsSeries(av,true);
   if(CopyBuffer(hRSI,0,1,1,rv)!=1 || CopyBuffer(hEMAf,0,1,1,ef)!=1 ||
      CopyBuffer(hEMAs,0,1,1,es)!=1 || CopyBuffer(hATR,0,1,1,av)!=1) return;
   double rsi=rv[0], atr=av[0];
   double body=MathAbs(r[0].close-r[0].open);
   double hourRange=iHigh(_Symbol,TF_HR,1)-iLow(_Symbol,TF_HR,1);
   if(hourRange<=0 || atr<=0) return;

   int bestSig=0, bestScore=0;
   // 1) MOMENTUM (base 3)
   if(body>0.4*hourRange && rsi>=45 && rsi<=55)
     {
      int sg=(r[0].close>r[0].open)?1:-1;
      int sc=3+((sg>0)?(ef[0]>es[0]?1:0)+(rsi>50?1:0)
                      :(ef[0]<es[0]?1:0)+(rsi<50?1:0));
      if(sc>bestScore){ bestScore=sc; bestSig=sg; }
     }
   // 2) MICRO-BREAKOUT (base 3)
   double hh=-1e300,ll=1e300;
   for(int i=1;i<=LOOK;i++){ if(r[i].high>hh) hh=r[i].high; if(r[i].low<ll) ll=r[i].low; }
   if(r[0].close>hh+atr*0.1 && r[1].close<=hh)
     {
      int sc=3+((ef[0]>es[0])?1:0)+((rsi>50)?1:0);
      if(sc>bestScore){ bestScore=sc; bestSig=1; }
     }
   if(r[0].close<ll-atr*0.1 && r[1].close>=ll)
     {
      int sc=3+((ef[0]<es[0])?1:0)+((rsi<50)?1:0);
      if(sc>bestScore){ bestScore=sc; bestSig=-1; }
     }
   // 3) PULLBACK EMA (base 4)
   if(ef[0]>es[0] && r[0].low<=ef[0] && r[0].close>ef[0])
     {
      int sc=4+((rsi>50)?1:0);
      if(sc>bestScore){ bestScore=sc; bestSig=1; }
     }
   if(ef[0]<es[0] && r[0].high>=ef[0] && r[0].close<ef[0])
     {
      int sc=4+((rsi<50)?1:0);
      if(sc>bestScore){ bestScore=sc; bestSig=-1; }
     }
   // 4) REVERSAL (base 2, optional)
   if(InpUseReversal)
     {
      double lowerWick=MathMin(r[0].open,r[0].close)-r[0].low;
      double upperWick=r[0].high-MathMax(r[0].open,r[0].close);
      if(rsi<25 && lowerWick>2*body && r[0].close>r[0].open)
        { if(2>bestScore){ bestScore=2; bestSig=1; } }
      if(rsi>75 && upperWick>2*body && r[0].close<r[0].open)
        { if(2>bestScore){ bestScore=2; bestSig=-1; } }
     }
   if(bestSig==0 || bestScore<InpMinScore) return;
   Open(bestSig,InpSLPips*PipSize(),InpTPPips*PipSize(),RiskMult());
  }

// Win/loss streak tracking (for Compounding)
void OnTradeTransaction(const MqlTradeTransaction &t,const MqlTradeRequest &q,const MqlTradeResult &res)
  {
   if(t.type!=TRADE_TRANSACTION_DEAL_ADD) return;
   if(!HistoryDealSelect(t.deal)) return;
   if(HistoryDealGetString(t.deal,DEAL_SYMBOL)!=_Symbol) return;
   if((long)HistoryDealGetInteger(t.deal,DEAL_MAGIC)!=(long)InpMagic) return;
   if((long)HistoryDealGetInteger(t.deal,DEAL_ENTRY)!=DEAL_ENTRY_OUT) return;
   double p=HistoryDealGetDouble(t.deal,DEAL_PROFIT)
           +HistoryDealGetDouble(t.deal,DEAL_SWAP)
           +HistoryDealGetDouble(t.deal,DEAL_COMMISSION);
   if(p>=0) g_streak=(g_streak>0)?g_streak+1:1;
   else     g_streak=(g_streak<0)?g_streak-1:-1;
   if(g_streak<=-3){ g_pauseUntil=TimeTradeServer()+300; g_streak=0; }
  }

//--- Lifecycle --------------------------------------------------------
int OnInit()
  {
   P="AF"+IntegerToString((long)AccountInfoInteger(ACCOUNT_LOGIN))+"_"+EA_TAG+"_";
   g_point=SymbolInfoDouble(_Symbol,SYMBOL_POINT);
   if(g_point<=0) g_point=0.00001;
   B0=InpInitial;
   Target=B0*(1+InpTargetPct/100.0);
   TotalFloor=B0*(1-InpDDPct/100.0);          // Static: baseline is always the initial balance
   trade.SetExpertMagicNumber((ulong)InpMagic);
   trade.SetDeviationInPoints(20);
   trade.SetTypeFillingBySymbol(_Symbol);
   if(!OnInitEx()) return(INIT_FAILED);
   EventSetTimer(1);
   Print("["+EA_NAME+"] Started | Initial ",DoubleToString(B0,2),
         " | Target ",DoubleToString(Target,2),
         " | Total floor ",DoubleToString(TotalFloor,2),
         " | UTC offset ",IntegerToString(UtcOffsetSec()/3600),"h",
         " | Days recorded ",IntegerToString((int)G("Days",0))," trading days");
   return(INIT_SUCCEEDED);
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   OnDeinitEx();
   Comment("");
  }

void OnTick()  { Check(); Panel(); Manage(); TryEntry(); }
void OnTimer() { Check(); Panel(); Manage(); TryEntry(); }   // Floors still checked on equity when no ticks arrive
//+------------------------------------------------------------------+
