# Three Strategy EAs - Comparison Notes

One **independent, single-file, dependency-free** MQL5 EA was generated for each of the three strategy docs (the source docs themselves are not shipped with this project). All three share the same AcutixFunded risk shell; only the strategy logic differs.

| File | Source doc | Strategy core |
|---|---|---|
| `AcutixFunded_SessionBreakout.mq5` | `Session_Breakout.md` | 00:00-06:00 UTC Asian range -> London/NY Kill Zone breakout |
| `AcutixFunded_SMC_ICT.mq5` | `SMC_ICT_Strategy.md` | HTF bias + BOS + Order Block + FVG confluence |
| `AcutixFunded_ScalperV8.mq5` | `Scalper_Strategy.md` | Four M5 signal types, scoring + dynamic risk + 20-minute time exit |

---

## 1. What All Three Share (Risk Shell)

Same structure as the earlier lightweight EA: **one file, ~20 inputs, no custom include headers**:

```
Target       = 50000 x 1.10 = 55000
Total floor  = 50000 x 0.94 = 47000   <- static, baseline is the initial balance, never trails up
Daily floor  = day-start equity - 2000
Entry guard  = each floor + 100 USD
```

- Decisions use **equity** (including floating loss); day boundary follows the **broker server day**; state is stored in terminal global variables.
- Both `OnTick` and a 1-second timer recompute, so a growing floating loss without new ticks cannot slip through.
- Breach / target -> flatten positions and delete orders + halt + popup; state survives restarts.
- Base risk 0.25% of initial balance per trade; lots derived from `SYMBOL_TRADE_TICK_SIZE / TICK_VALUE`; effective leverage <= 1:100 checked before ordering.
- Break-even stop and time exit are handled centrally by the shell (`InpBreakEvenR` / `InpTimeExitMin`).
- **No news filter**: the official rules explicitly allow trading major news; the News Filter in the source docs belongs to other prop firms and was removed.

**Key parameter replacement**: the FTMO / E8 / The5ers / Funding Pips settings in the source docs (9% total drawdown, 2% risk per trade, 1.5% risk, Turbo, etc.) are discarded and unified as **4% daily loss / 6% static total drawdown / 10% target / 3 trading days / 1:100 / 0.25% risk per trade**. The "consistency requirements" in the docs are not implemented either - AcutixFunded has no consistency rule.

**Timezone handling**: the docs define sessions in UTC while MT5 chart bars use server time. The EA derives the offset from `TimeTradeServer() - TimeGMT()`, converts UTC session boundaries to server time and then reads bars; `InpUtcOffsetHours` allows a manual override (default 99 = auto). The floor day boundary still uses the server day, as in the lightweight EA.

**Multiple EAs on one account**: each EA has its own `EA_TAG`, so global-variable prefixes do not collide. But `Flat()` flattens **all account positions** (floors are account-wide), and after any breach the other EAs halt on their next recomputation. Change `InpMagic` when attaching to several charts.

---

## 2. Session Breakout

**Implementation**: M15 reads today's 00:00-06:00 UTC high/low -> range validity (15-60 pips, 0.3-2.0 x ATR(H1), ATR > 20-period mean x 0.8) -> inside London 07-10 / NY 12-15 UTC, an M15 close beyond `range high/low + 3 pips` -> breakout bar body >= 50% of range, direction matches, tick volume > 20-period mean, spread < 1.5 pips, H4 EMA50/200 alignment.

**SL / TP**: `SL = max(opposite side of range +/- 5 pips, 1.5 x ATR)` (the doc requires the wider of the two); single TP = 1.5R.

**Simplified / not implemented**:
- Multi-TP (40% @1:1 / 30% @1.5 x range / 30% trailing) -> merged into a single TP + 1R break-even
- Pullback-entry variant, Failed Breakout (Fade), Range Expansion variant -> only the main breakout entry
- News filter (allowed officially); volume uses tick volume as a proxy (no real FX volume)
- The doc's `range.size >= atr*0.3` mixes units; changed to a price-unit comparison

**Input differences**: 3 trades/day, spread 1.5 pips, break-even 1R, no time exit.

---

## 3. SMC / ICT

The core functions in the source doc (`UpdateMarketStructure`, etc.) are unfinished pseudocode, so this is a **runnable structured approximation**:

| Doc concept | Implementation |
|---|---|
| HTF Bias (H4/D1) | H4 EMA50 vs EMA200, +2 points |
| BOS | H1 fractal swings, close beyond nearest swing high/low, +1 |
| Order Block | High-Low of the last opposite candle before the impulse |
| FVG in OB | H1 three-candle gap overlapping the OB zone, +2 |
| Kill Zone | London 07-10 / NY 12-15 UTC, +1 |
| Back in OB (50% optimum) | Price inside the OB zone, +2 |
| Volatility filter | ATR(14) > 20-period mean |
| SL / TP | Beyond full OB zone + (spread + 2 pips); TP = 2R |

A score >= `InpMinScore` (default 4) is required; structure is rechecked on every M15 new bar.

**Simplified / not implemented** (significant trade-offs, please note):
- **Setup B** (Liquidity Sweep + OB), **Setup C** (CHoCH + First Pullback), SMC x Session Breakout combo -> not implemented
- M1/M5 LTF CHoCH confirmation -> approximated with the M15 check cadence
- Full confluence table (Round Number / PDH-PDL / Session H/L / Fib 61.8) -> not implemented
- Multi-TP 40/30/30, TP3 trailing, break-even after TP1 -> single 2R + 1R break-even
- 1.5% / 0.75% risk sizing -> unified 0.25%, derived from SL distance by `Lots()` (better fit for the 6% static floor)
- News filter, journaling template, backtesting guidelines -> outside an EA's scope

---

## 4. Scalper V8

**Implementation**: score each new M5 bar, take the highest-scoring signal:

| Signal | Base | Condition |
|---|---|---|
| MOMENTUM | 3 | Body > 40% of hourly range, RSI 45-55 |
| MICRO-BREAKOUT | 3 | Close beyond prior 12-bar high/low + ATR buffer, previous bar had not broken out |
| PULLBACK EMA | 4 | EMA21 > EMA50, Low touches EMA21 and closes above (or mirrored) |
| REVERSAL | 2 | RSI < 25 / > 75 + pin bar (off by default) |

Bonuses: EMA alignment +1, RSI confirmation +1; entry requires >= `InpMinScore` (default 3). Bonus sessions: London Peak 09-12 / NY Peak 14-17 UTC; SL 7 pips, TP 10 pips; 0.5R break-even; time exit after 20 minutes if the target is not reached and price is near break-even.

**Compounding** (on by default): 3 wins x1.25, 5 wins x1.50, 2 losses x0.70, 3 losses -> 5-minute pause and reset. `OnTradeTransaction` reads actual closed PnL to update streaks.

**Input differences**: 8 trades/day (8 x 0.25% = 2% max daily risk, still inside the 4% daily floor), spread 1.0 pip, break-even 0.5R, time exit 20 minutes.

**Simplified / not implemented**:
- **Mode Turbo** (x1.3 risk, 20 trades/day, score threshold 2) -> removed, conflicts with AcutixFunded risk control and the simplicity goal
- 50% partial close @1:1, ATR x 0.4 trailing -> single TP + break-even + time exit
- Dashboard V2, automatic multi-symbol switching -> use the shell panel; attach several charts and adjust `InpSLPips/InpTPPips` for other symbols
- Doc's per-symbol multipliers: GBPUSD x1.2, USDJPY x1.1, XAUUSD x2.0 -> set `InpSLPips=8.4/7.7/14`, `InpTPPips=12/11/20` manually and widen `InpMaxSpreadPips` accordingly
- Per-firm presets -> unified AcutixFunded parameters

---

## 5. Installation and Use

1. Put the three `.mq5` files into `MQL5/Experts/` and compile each with F7 in MetaEditor (no inter-dependencies; compile only the one you need).
2. Attach to a chart on the **evaluation account** and enable "Algo Trading". Use a chart timeframe matching the strategy (M15 or H1 for Breakout/SMC, M5 for Scalper); the EA reads fixed internal timeframes, so a different chart timeframe still works.
3. Confirm `InpInitial=50000`; set `InpUtcOffsetHours` manually if the UTC offset is wrong.
4. A log line like `[StrategyName] Started | ... Target 55000.00 | Total floor 47000.00 | UTC offset Xh` confirms a normal start.
5. Run one Strategy Tester pass (real ticks, variable spread), then one live day to verify the panel's UTC hour and spread.

Floors, trading-day counting, target halt, multi-EA caveats and state reset match `AcutixFundedEA_QuickGuide.md`.

---

## 6. Risk Notice

- The "expected statistics" in the source docs (55-62% win rate, PF 1.4-2.2, 12-15% monthly, 250 trades/month, etc.) are **the authors' targets, not backtest results and not a performance promise of these EAs**.
- The SMC EA is a structured approximation and differs materially from the full ICT methodology; Scalper's Turbo mode and trade frequency were scaled back to AcutixFunded rules, so live frequency will be noticeably lower than described.
- AcutixFunded discloses that evaluation and funded accounts run in simulated trading environments; CFTC Rule 4.41 notes inherent limitations of simulated performance; CFDs / forex / Futures are high-risk instruments.
- Network outages, terminal disconnects, spread widening and gaps can prevent timely flattening; a VPS with an always-on terminal is recommended.
- The EA does not talk to the portal; challenge confirmation, funded account delivery and payouts are manual steps. Rules and percentages follow the latest official AcutixFunded announcements.
