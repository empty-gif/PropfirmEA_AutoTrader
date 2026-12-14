# AcutixFunded EA Fleet Project

> A collection of MQL5 Expert Advisors for the AcutixFunded One-Step CFD Challenge: three independent strategies + a shared risk shell + documentation

---

## Project Goal

Translate the AcutixFunded One-Step CFD Challenge rules into programmatic hard constraints, with three EAs that compile independently and have no inter-dependencies, plus documentation.

**Current version**: the three strategy EAs share the same lightweight risk shell (single file, ~20 inputs, no external dependencies). A full-featured EA and its detailed manual are kept for further development.

> The goal is not to "guarantee a pass", but to avoid rule-based mistakes such as over-loss, forgetting to flatten, or forgetting the minimum trading days. Profitability still depends on the strategy and the market.

---

## Quick Start

### 1. Prerequisites

- MetaTrader 5 (build 2260+ recommended) and MetaEditor
- An AcutixFunded **One-Step CFD evaluation account** (defaults target the $50,000 tier)
- A stable always-on terminal (VPS recommended) so the per-second equity guard never stops
- Basic knowledge of MQL5 compiling and the MT5 Strategy Tester
- The latest AcutixFunded rules and the portal's day-boundary convention have been verified

### 2. Installation

```bash
# 1. Copy the EA sources (you only need the strategy EA you plan to run)
cp AcutixFunded_SessionBreakout.mq5 /path/to/MT5/MQL5/Experts/
cp AcutixFunded_SMC_ICT.mq5        /path/to/MT5/MQL5/Experts/
cp AcutixFunded_ScalperV8.mq5      /path/to/MT5/MQL5/Experts/

# 2. Optional: lightweight / full-featured EA
cp AcutixFundedEA.mq5              /path/to/MT5/MQL5/Experts/
cp AcutixFundedChallengeEA.mq5     /path/to/MT5/MQL5/Experts/

# 3. No custom .mqh or .set presets: nothing to copy into Include or Presets
# 4. Open each .mq5 in MetaEditor and press F7 to compile
```

### 3. Configuration (pick one EA)

1. In MT5, attach the compiled EA to a chart on the **evaluation account**
2. Recommended chart timeframe: M15 or H1 for Session Breakout / SMC-ICT, M5 for Scalper V8 (the EA reads fixed internal timeframes, so a different chart timeframe still works)
3. **No `.set` presets are shipped**; inputs are declared in the source. In the EA properties dialog check:
   - `InpInitial = 50000` (the only input that must be set explicitly)
   - Keep risk inputs at defaults: 10% target / 4% daily loss / 6% static max drawdown / min 3 trading days / 0.25% risk per trade
   - Set `InpUtcOffsetHours` manually if the UTC offset is wrong (default 99 = auto-detect)
   - Use distinct `InpMagic` values when attaching several EAs to one account
4. Enable "Algo Trading"
5. A log line like `[StrategyName] Started | ... Target 55000.00 | Total floor 47000.00 | UTC offset Xh` confirms a normal start

---

## Project Structure

```
AcutixFundedEA_Project/          <- suggested layout (delivered files are flat in the workspace)
├── README.md                    # this file
│
├── docs/
│   ├── EA_Comparison.md                  # implementation notes, input differences, simplifications, risks
│   ├── AcutixFundedEA_QuickGuide.md      # quick guide for the lightweight EA
│   └── AcutixFundedEA_FullManual.md      # detailed manual for the full-featured EA
│
├── EA/
│   └── MQL5/
│       ├── AcutixFunded_SessionBreakout.mq5   # Asian range breakout
│       ├── AcutixFunded_SMC_ICT.mq5          # structured SMC/ICT approximation
│       ├── AcutixFunded_ScalperV8.mq5        # M5 scalping
│       ├── AcutixFundedEA.mq5                # 11-input lightweight EA
│       └── AcutixFundedChallengeEA.mq5       # 44-input full EA (for further development)
│
└── backtests/                   # reserved: archive your own test reports here
```

> All files currently sit in one working directory with no subfolders; the layout above is optional and does not affect compilation.

---

## Included Strategies

### 1. Session Breakout

Asian range breakout:
- 00:00-06:00 UTC range (15-60 pips, 0.3-2.0 x ATR, ATR > 20-period mean x 0.8)
- London 07-10 / NY 12-15 UTC Kill Zones, M15 close beyond the range + 3 pips buffer
- Breakout bar body >= 50% of range, tick volume > 20-period mean, H4 EMA50/200 alignment
- SL = max(opposite side of range +/- 5 pips, 1.5 x ATR), TP = 1.5R

**Inputs**: 3 trades/day - spread <= 1.5 pips - 1R break-even - no time exit

### 2. SMC / ICT

Structured approximation (the core functions in the source strategy doc were unfinished pseudocode):
- HTF bias (H4 EMA50/200) + BOS (H1 fractal swings) + Order Block + FVG
- Confluence score >= 4, entry only when price retraces into the OB zone
- SL beyond the full OB zone + (spread + 2 pips), TP = 2R

**Inputs**: 3 trades/day - spread <= 1.5 pips - 1R break-even - M15 check cadence

### 3. Scalper V8

M5 four-signal scoring, highest score wins: Momentum(3) / Micro-Breakout(3) / Pullback EMA(4) / Reversal(2, off by default); entry requires >= 3 points.
- London Peak 09-12 / NY Peak 14-17 UTC
- Dynamic risk on streaks: 3 wins x1.25, 5 wins x1.50, 2 losses x0.70, 3 losses -> 5 min pause
- Time exit after 20 minutes if the target is not reached and price is near break-even

**Inputs**: 8 trades/day - spread <= 1.0 pip - SL 7 / TP 10 pips - 0.5R break-even

> Multi-TP partial closes are all merged into a single TP plus break-even stop; Scalper Turbo mode, Dashboard V2 and automatic multi-symbol switching were dropped for simplicity and risk control. See `EA_Comparison.md`.

---

## Supported Accounts and Rules

**Defaults target the $50,000 One-Step CFD Challenge (popular tier)**:

| Rule | Value | EA implementation |
|------|-------|-------------------|
| Profit target | +10% = $5,000 -> 55,000 | Auto-flatten and halt on target |
| Max daily loss | 4% = $2,000 | Equity <= day-start equity - 2,000 |
| Max total drawdown | 6% = $3,000, **fixed static drawdown** | Floor fixed at 47,000; baseline never trails up |
| Min trading days | 3 trading days (no max challenge duration) | Deduplicated count of this EA's trading days |
| Max leverage | up to 1:100 | Notional / equity checked before every order |
| Consistency rule | none | No consistency or daily-profit-evenness constraints |
| News / EAs / weekend holding | allowed | No news filter, no Friday flatten |
| Challenge structure | one step, no phase 2 | Halts on target; no phase-2 simulation |
| Profit split | starts at 90%, up to 100% | Outside the EA's scope |
| Evaluation fee | $140.00 (was $233.33, 40% off) | 100% refunded with the first funded payout |
| Payouts | 24h global crypto / bank wire | Outside the EA's scope |
| Per-trader cap | combine up to $400,000 active CFD capital | Outside the EA's scope |

**Other tiers**: $10,000 / $25,000 / $50,000 / $100,000 / $200,000. Changing `InpInitial` is enough to run, but **percentages and minimum days must be re-verified with the official portal**; do not assume they match the $50k tier.

**Important boundary**: CFD accounts use fixed static drawdown; Futures accounts use **EOD trailing drawdown calculated only at end of day** on NinjaTrader 8 / NinjaScript. **The MQL5 EAs in this project apply to CFD accounts only.**

---

## Recommended Workflow

```
PHASE 1 (Compile and verify)
├── Compile the three EAs with F7 in MetaEditor
├── Strategy Tester: real tick model + variable spread + 50000 initial + 1:100 leverage
├── Verify the UTC hour and spread shown on the panel
└── Read the "Simplified / not implemented" list in EA_Comparison.md

PHASE 2 (Forward test)
├── Attach to the evaluation account, watch the panel 1 day with algo trading off
├── Enable algo trading with InpRiskPct lowered to 0.1% for 2 days
├── Restore 0.25% once day boundary, panel, alerts and day count are correct
└── Pick one strategy for the live run (or attach several charts; flatten is account-wide)

PHASE 3 (Challenge complete)
├── 10% target hit -> EA flattens and halts
├── Fewer than 3 trading days -> 1 tiny manual trade per day; portal is authoritative
├── Log in to confirm the result and wait for the funded account
└── Evaluation fee 100% refunded with the first payout

PHASE 4 (Optional extension)
├── Other account tier: change InpInitial and re-verify the rules
├── Replace TryEntry() with your own strategy per EA_Comparison.md
└── Use the full EA and detailed manual as a development reference
```

> Returns, pass rates, account counts and capital size are **not project promises**, so no numeric phase targets are set.

---

## Risk Management

### Circuit Breakers

```
Guard    Pause entries within 100 USD of a floor (InpBuffer)
Basis    Equity (incl. floating loss), recomputed on OnTick + 1s timer
Day      Broker server day; day-start equity is resampled on rollover
Floor 1  Equity <= day-start equity - 2000: flatten + halt + alert
Floor 2  Equity <= 47000 (static, constant): flatten + halt + alert
Target   Balance >= 55000: flatten + halt + alert
State    Stored in terminal global variables; restarting the EA cannot bypass it
```

> Halt-state keys are prefixed `AF<account>_<EATag>_`, so the three EAs do not overwrite each other; however `Flat()` flattens **all account positions** on any breach (floors are account-wide).

### Input Differences Across the Three Strategies

| Parameter | Session Breakout | SMC / ICT | Scalper V8 |
|-----------|------------------|-----------|------------|
| Main timeframe | M15 | H1 structure / M15 cadence | M5 |
| Max entries/day | 3 | 3 | 8 |
| Max spread | 1.5 pips | 1.5 pips | 1.0 pip |
| Stop loss | max(opposite side of range, 1.5 x ATR) | beyond OB zone | 7 pips |
| Take profit | 1.5R | 2R | 10 pips |
| Break-even | 1R | 1R | 0.5R |
| Time exit | off | off | 20 minutes |
| Dynamic risk | none | none | Compounding (on by default) |

**Shared shell**: `InpInitial=50000` - `InpTargetPct=10` - `InpDailyPct=4` - `InpDDPct=6` - `InpMinDays=3` - `InpRiskPct=0.25` - `InpBuffer=100` - `InpMaxPositions=1` - 1:100 effective leverage cap.

---

## Backtesting

### Setup

```bash
# No custom CLI: run backtests in the MT5 Strategy Tester
# EA       : one of the three
# Symbol   : same as live (spread, contract specs affect lot sizing)
# Model    : every tick based on real ticks
# Spread   : use real/variable spread, not a fixed 1 point
# Deposit  : 50000, currency matching the evaluation account
# Leverage : 1:100
# Optimize : strategy inputs only, never the risk percentages
```

### Acceptance Criteria

| Metric | Criterion |
|--------|-----------|
| Net profit | Triggers the 10% target halt (balance >= 55,000) |
| Profit factor | > 1.5 |
| Win rate | > 50% |
| Expectancy | > 0 (positive) |
| Max drawdown | Well below the 6% static floor |
| Max daily loss | Well below the 4% daily floor |
| Trading days | >= 3 |
| Floors | Never hit |

> No backtest result files ship with this project. Run your own tests in the MT5 Strategy Tester and archive the reports under `backtests/`. Figures such as "target win rate 52-62%, PF 1.3-2.2, 12-15% per month" in the original strategy docs are the authors' targets, not performance promises.

---

## Monitoring

### EA Panel

The panel shows in real time:
- State (Running / Halted)
- Target 55,000 and current balance
- Daily floor, static total floor and remaining headroom for each
- Trading days `n/3`, entries today `n/limit`
- UTC hour and current spread (pips)

### Alerts

- Breach / target / challenge complete: `Print` log + `Alert` popup
- Log prefixes: `[AF-Lite]` or `[Session Breakout]` / `[SMC-ICT]` / `[Scalper V8]`
- Trading-day records, entries and halt reasons all go to MT5 "Toolbox -> Experts" log

> The lightweight shell has no mobile push, email or file logging; the full EA supports Alert / sound / push toggles.

---

## FAQ

### How much starting capital is needed?

The evaluation fee is $140.00 (was $233.33), 100% refunded with the first payout. The EAs and docs are provided at no extra software cost.

### Can the EA guarantee a pass?

No. It only translates the rules into hard constraints to avoid rule-based mistakes; profitability depends on the strategy, market and execution environment.

### What if the target is hit before 3 trading days?

The EA flattens, halts and prompts you. Place 1 tiny manual trade per day (no consistency rule, so this does not affect the challenge); **the portal's day count is authoritative** - the EA counts only its own trades.

### Static drawdown vs EOD trailing drawdown?

The static baseline is always the initial balance (47,000 never moves); EOD trailing moves the baseline up with end-of-day equity. Only the former is implemented here, for CFD accounts; Futures accounts need separate EOD logic in NinjaScript.

### Can several EAs run on one account?

Yes (EA strategies are allowed). Each has its own global-variable prefix, but flattening on breach is account-wide; use distinct `InpMagic`, different symbols and smaller `InpMaxPositions`.

### Is state lost after restarting MT5?

No. Initial balance, state, day-start equity and the trading-day set live in terminal global variables. Reset by deleting the prefixed variables, and only when changing accounts or starting a new challenge; resetting after a breach **does not change the official result**.

### Can it run $10,000 / $200,000 tiers or Futures accounts?

Changing `InpInitial` works, but percentages and minimum days must be re-verified with the official portal; Futures accounts are not supported (EOD trailing drawdown + NinjaTrader 8).

### Are backtest results included?

No. Run your own tests with the settings above and archive the reports under `backtests/`.

### What if the rules change?

The AcutixFunded portal and its latest announcements are authoritative. The EA does not communicate with the portal; confirming the challenge, receiving the funded account and requesting payouts are manual steps.

---

## Disclaimer

Trading carries risk. CFDs, forex and exchange-traded Futures are high-risk instruments and may not suit all investors. AcutixFunded discloses that **all evaluation and funded accounts operate in simulated trading environments**, and CFTC Rule 4.41 notes that simulated/hypothetical performance results have inherent limitations and do not represent future live trading results.

This project is for technical reference only and is not investment advice, solicitation, or a promise of returns. Network outages, terminal disconnects, spread widening and gaps can prevent the EA from flattening in time; a stable VPS with a 24/7 terminal is recommended. Rules, percentages, fees and day-boundary conventions follow the latest AcutixFunded announcements. Users bear full trading and compliance responsibility.
