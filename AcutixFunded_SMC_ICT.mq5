//+------------------------------------------------------------------+
//| AcutixFunded_SMC_ICT.mq5                                         |
//| One-Step CFD $50k risk shell + SMC/ICT Institutional Flow        |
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
input int    InpMinScore        = 4;     // Minimum confluence score
input int    InpSwingLookback   = 50;    // Swing lookback bars
input double InpTP_RR           = 2.0;   // TP as R multiple
input bool   InpUseFVG          = true;  // Enable FVG confluence
input bool   InpUseHTFFilter    = true;  // Enable H4 trend bias

//--- Shared globals --------------------------------------------------------
string P;
double B0, Target, TotalFloor, DayStart, DayFloor, g_point;
int    State=0, Days=0, TradesToday=0;
datetime LastBar=0;
string EA_NAME="SMC-ICT";
string EA_TAG="AF-SMC";
#define TF_WORK  PERIOD_H1
#define TF_LTF   PERIOD_M15
#define TF_HTF   PERIOD_H4
#define TF_ATR   PERIOD_H1
#define EMA_FAST 50
#define EMA_SLOW 200
#define ATRP     14
#define LONDON_H1 7
#define LONDON_H2 10
#define NY_H1 12
#define NY_H2 15
int hEMAf=INVALID_HANDLE,hEMAs=INVALID_HANDLE,hATR=INVALID_HANDLE;
struct OBZone { double hi; double lo; double mid; bool bull; bool valid; };
OBZone g_ob;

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

bool InKillZone()
  {
   int h=UtcHour();
   return((h>=LONDON_H1 && h<LONDON_H2) || (h>=NY_H1 && h<NY_H2));
  }

// Fractal swings -> nearest swing high / low (BOS reference)
void Swings(double &sh,double &sl)
  {
   sh=0; sl=0;
   int n=InpSwingLookback;
   MqlRates r[]; ArraySetAsSeries(r,true);
   if(CopyRates(_Symbol,TF_WORK,1,n+4,r)<n+4) return;
   for(int i=2;i<n+2;i++)
     {
      if(sh==0 && r[i].high>r[i+1].high && r[i].high>r[i+2].high &&
                  r[i].high>r[i-1].high && r[i].high>r[i-2].high) sh=r[i].high;
      if(sl==0 && r[i].low <r[i+1].low  && r[i].low <r[i+2].low  &&
                  r[i].low <r[i-1].low  && r[i].low <r[i-2].low ) sl=r[i].low;
      if(sh>0 && sl>0) break;
     }
  }

// Last opposite candle before the impulse -> Order Block
bool FindOB(int sig,OBZone &ob)
  {
   ob.valid=false;
   MqlRates r[]; ArraySetAsSeries(r,true);
   if(CopyRates(_Symbol,TF_WORK,1,10,r)<10) return(false);
   for(int i=0;i<8;i++)
     {
      bool opposite=(sig>0)?(r[i].close<r[i].open):(r[i].close>r[i].open);
      if(opposite)
        {
         ob.hi=r[i].high; ob.lo=r[i].low; ob.mid=(ob.hi+ob.lo)/2;
         ob.bull=(sig>0); ob.valid=true; return(true);
        }
     }
   return(false);
  }

// Whether a 3-candle FVG overlaps the OB zone (simplified confluence)
bool FVGInOB(OBZone &ob)
  {
   MqlRates r[]; ArraySetAsSeries(r,true);
   int n=20;
   if(CopyRates(_Symbol,TF_WORK,1,n+2,r)<n+2) return(false);
   for(int i=1;i<n;i++)
     {
      double c1h=r[i+2].high, c1l=r[i+2].low;
      double c3h=r[i].high,   c3l=r[i].low;
      double upper=0,lower=0;
      if(ob.bull && c3l>c1h){ lower=c1h; upper=c3l; }
      if(!ob.bull && c3h<c1l){ lower=c3h; upper=c1l; }
      if(upper>lower && upper>=ob.lo && lower<=ob.hi) return(true);
     }
   return(false);
  }

void TryEntry()
  {
   if(State!=0 || TradesToday>=InpMaxTradesDay || MyPositions()>=InpMaxPositions) return;
   if(!InKillZone() || SpreadPips()>InpMaxSpreadPips) return;
   double eq=AccountInfoDouble(ACCOUNT_EQUITY);
   if(eq<=DayFloor+InpBuffer || eq<=TotalFloor+InpBuffer) return;
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED)) return;
   if(!AccountInfoInteger(ACCOUNT_TRADE_EXPERT)) return;
   datetime bt=iTime(_Symbol,TF_LTF,0);
   if(bt==LastBar) return;
   LastBar=bt;

   // Volatility filter: ATR > 20-period mean
   double ab[]; ArraySetAsSeries(ab,true);
   if(CopyBuffer(hATR,0,0,20,ab)!=20) return;
   double sum=0; for(int i=0;i<20;i++) sum+=ab[i];
   if(ab[0]<sum/20) return;

   // HTF Bias (H4 EMA50/200)
   double f[],s[]; ArraySetAsSeries(f,true); ArraySetAsSeries(s,true);
   if(CopyBuffer(hEMAf,0,0,1,f)!=1 || CopyBuffer(hEMAs,0,0,1,s)!=1) return;
   int bias=(f[0]>s[0])?1:-1;
   if(InpUseHTFFilter && bias==0) return;

   // BOS confirmation (H1 working timeframe)
   double sh,sl; Swings(sh,sl);
   if(sh<=0 || sl<=0) return;
   MqlRates r[]; ArraySetAsSeries(r,true);
   if(CopyRates(_Symbol,TF_WORK,1,2,r)!=2) return;
   double c1=r[0].close;
   bool bos=false;
   if(bias>0 && c1>sh) bos=true;
   if(bias<0 && c1<sl) bos=true;
   if(!bos) return;

   if(!FindOB(bias,g_ob)) return;

   // Price retraces into the OB zone (near 50% optimum)
   double price=(bias>0)?SymbolInfoDouble(_Symbol,SYMBOL_ASK):SymbolInfoDouble(_Symbol,SYMBOL_BID);
   bool inZone=(price>=g_ob.lo && price<=g_ob.hi);

   // Simplified confluence score: bias+2 / BOS+1 / FVG+2 / KillZone+1 / back-in-OB+2
   int score=2+1+1+(inZone?2:0);
   if(InpUseFVG && FVGInOB(g_ob)) score+=2;
   if(!inZone || score<InpMinScore) return;

   double slDist=MathAbs(price-((bias>0)?g_ob.lo-(SpreadPips()+2)*PipSize()
                                       :g_ob.hi+(SpreadPips()+2)*PipSize()));
   if(slDist<=0) return;
   Open(bias,slDist,slDist*InpTP_RR);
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
