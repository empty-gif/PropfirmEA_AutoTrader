//+------------------------------------------------------------------+
//| AcutixFunded_SessionBreakout.mq5                                 |
//| One-Step CFD $50k risk shell + Session Breakout (Asian range)    |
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
input double InpMaxSpreadPips   = 1.5;   // Max spread (pips)
input int    InpMaxTradesDay    = 3;     // Max entries per day
input double InpBreakEvenR      = 1.0;   // Move SL to break-even at N x R; 0=off
input int    InpTimeExitMin     = 0;     // Time exit in minutes; 0=off
input double InpMinRangePips    = 15;    // Min Asian range (pips)
input double InpMaxRangePips    = 60;    // Max Asian range (pips)
input double InpBreakoutBuffer  = 3;     // Breakout buffer (pips)
input double InpMomentumPct     = 50;    // Breakout bar body >= % of range
input double InpTP_RR           = 1.5;   // TP as R multiple
input bool   InpUseHTFFilter    = true;  // Enable H4 EMA trend filter

//--- Shared globals --------------------------------------------------------
string P;
double B0, Target, TotalFloor, DayStart, DayFloor, g_point;
int    State=0, Days=0, TradesToday=0;
datetime LastBar=0;
string EA_NAME="Session Breakout";
string EA_TAG="AF-SB";
#define TF_RANGE   PERIOD_M15
#define TF_HTF     PERIOD_H4
#define TF_ATR     PERIOD_H1
#define ATRP       14
#define EMA_FAST   50
#define EMA_SLOW   200
#define RANGE_ATR_MIN 0.3
#define RANGE_ATR_MAX 2.0
#define SL_BUFFER_PIPS 5.0
#define LONDON_H1 7
#define LONDON_H2 10
#define NY_H1 12
#define NY_H2 15
int hEMAf=INVALID_HANDLE,hEMAs=INVALID_HANDLE,hATR=INVALID_HANDLE;
struct AsianRange { double high; double low; double size; datetime t0; datetime t1; bool valid; };
AsianRange g_range;
double g_atr=0;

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
   hEMAf=iMA (_Symbol,TF_HTF,EMA_FAST,0,MODE_EMA,PRICE_CLOSE);
   hEMAs=iMA (_Symbol,TF_HTF,EMA_SLOW,0,MODE_EMA,PRICE_CLOSE);
   hATR =iATR(_Symbol,TF_ATR,ATRP);
   return(hEMAf!=INVALID_HANDLE && hEMAs!=INVALID_HANDLE && hATR!=INVALID_HANDLE);
  }
void OnDeinitEx()
  {
   if(hEMAf!=INVALID_HANDLE) IndicatorRelease(hEMAf);
   if(hEMAs!=INVALID_HANDLE) IndicatorRelease(hEMAs);
   if(hATR !=INVALID_HANDLE) IndicatorRelease(hATR);
  }

double AtrVal(int shift=0)
  { double a[]; ArraySetAsSeries(a,true); return(CopyBuffer(hATR,0,shift,1,a)==1?a[0]:0); }

bool InKillZone()
  {
   int h=UtcHour();
   return((h>=LONDON_H1 && h<LONDON_H2) || (h>=NY_H1 && h<NY_H2));
  }

// 00:00-06:00 UTC Asian range (UTC converted to chart server time)
bool RangeOfToday(AsianRange &r)
  {
   r.valid=false;
   MqlDateTime dt; TimeToStruct(UtcNow(),dt);
   dt.hour=0; dt.min=0; dt.sec=0;
   datetime utc0=StructToTime(dt);
   if(UtcNow()<utc0+6*3600) return(false);        // No trading until the range is complete
   datetime t0=ServerFromUtc(utc0);
   datetime t1=ServerFromUtc(utc0+6*3600);
   int sB=iBarShift(_Symbol,TF_RANGE,t0);
   int eB=iBarShift(_Symbol,TF_RANGE,t1);
   if(sB<0 || eB<0 || sB<=eB) return(false);
   int count=sB-eB+1;
   double hi[],lo[];
   ArraySetAsSeries(hi,true); ArraySetAsSeries(lo,true);
   if(CopyHigh(_Symbol,TF_RANGE,eB,count,hi)!=count) return(false);
   if(CopyLow (_Symbol,TF_RANGE,eB,count,lo)!=count) return(false);
   r.high=hi[ArrayMaximum(hi)];
   r.low =lo[ArrayMinimum(lo)];
   r.size=(r.high-r.low)/PipSize();
   r.t0=t0; r.t1=t1;
   g_atr=AtrVal();
   double rangePrice=r.high-r.low;
   if(g_atr<=0 || rangePrice<=0) return(false);
   if(r.size<InpMinRangePips || r.size>InpMaxRangePips) return(false);
   if(rangePrice<g_atr*RANGE_ATR_MIN || rangePrice>g_atr*RANGE_ATR_MAX) return(false);
   double ab[]; ArraySetAsSeries(ab,true);
   if(CopyBuffer(hATR,0,0,20,ab)==20)              // Volatility filter: ATR > 20-period mean x 0.8
     { double sum=0; for(int i=0;i<20;i++) sum+=ab[i]; if(g_atr<sum/20*0.8) return(false); }
   r.valid=true;
   return(true);
  }

void TryEntry()
  {
   if(State!=0 || TradesToday>=InpMaxTradesDay || MyPositions()>=InpMaxPositions) return;
   if(!InKillZone() || SpreadPips()>InpMaxSpreadPips) return;
   double eq=AccountInfoDouble(ACCOUNT_EQUITY);
   if(eq<=DayFloor+InpBuffer || eq<=TotalFloor+InpBuffer) return;
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED)) return;
   if(!AccountInfoInteger(ACCOUNT_TRADE_EXPERT)) return;
   datetime bt=iTime(_Symbol,TF_RANGE,0);
   if(bt==LastBar) return;
   LastBar=bt;
   if(!RangeOfToday(g_range)) return;

   MqlRates r[];
   ArraySetAsSeries(r,true);
   if(CopyRates(_Symbol,TF_RANGE,1,2,r)!=2) return;
   double c1=r[0].close, o1=r[0].open;
   double buf=InpBreakoutBuffer*PipSize();
   double candleSize=MathAbs(c1-o1);
   if(candleSize<(g_range.high-g_range.low)*InpMomentumPct/100.0) return;

   int sig=0;
   if(c1>g_range.high+buf && c1>o1) sig= 1;
   if(c1<g_range.low -buf && c1<o1) sig=-1;
   if(sig==0) return;

   // Volume filter: breakout bar tick volume > 20-period mean
   MqlRates v[]; ArraySetAsSeries(v,true);
   if(CopyRates(_Symbol,TF_RANGE,1,20,v)==20)
     { double sum=0; for(int i=0;i<20;i++) sum+=v[i].tick_volume; if(v[0].tick_volume<=sum/20) return; }

   // H4 EMA trend filter
   double f[],s[]; ArraySetAsSeries(f,true); ArraySetAsSeries(s,true);
   if(InpUseHTFFilter && CopyBuffer(hEMAf,0,0,1,f)==1 && CopyBuffer(hEMAs,0,0,1,s)==1)
     { if(sig>0 && f[0]<s[0]) return; if(sig<0 && f[0]>s[0]) return; }

   double price=(sig>0)?SymbolInfoDouble(_Symbol,SYMBOL_ASK):SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double slBuf=SL_BUFFER_PIPS*PipSize();
   double slRef=(sig>0)?(g_range.low-slBuf):(g_range.high+slBuf);
   double slDist=MathMax(MathAbs(price-slRef),1.5*g_atr);   // Docs: use the wider of the two
   if(slDist<=0) return;
   Open(sig,slDist,slDist*InpTP_RR);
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
