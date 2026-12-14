# AcutixFunded Challenge EA - User Manual

**Version**: v1.00
**Deliverables**: `AcutixFundedChallengeEA.mq5` (MetaTrader 5 / MQL5 EA source) + this manual
**Applies to**: AcutixFunded **One-Step CFD Challenge - $50,000 account** (fixed static drawdown)
**Platform**: AcutixFunded

---

## 0. Read This First (Important Notice)

1. This EA is a **rule guard + one replaceable example strategy**, not a "guaranteed pass" program. No EA can guarantee a passed challenge or a funded account.
2. Rule mapping is based on the official site and the "One-Step CFD Challenge - $50,000 account" parameters; **rules, conventions, account sizes and fees may change at any time, and the AcutixFunded portal plus the latest announcements are authoritative**. Verify the table in Chapter 1 line by line before first use.
3. AcutixFunded explicitly discloses that **all evaluation and funded accounts operate in simulated trading environments** backed by institutional liquidity and CME market feeds; CFDs, forex and exchange-traded Futures are high-risk instruments that may not suit all investors; CFTC Rule 4.41 notes that hypothetical or simulated performance results have certain limitations. [Risk disclosure: Chapter 13]
4. The EA runs **locally in the MT5 terminal**. It does not connect to the AcutixFunded portal, read challenge status, request payouts, or submit applications. It does exactly two things: **enforces risk on the local account equity** and **runs one example strategy**.
5. There are 4 key convention assumptions you must verify yourself (Chapter 5.6): day-boundary timezone, daily loss base, target evaluation basis, and floors based on equity vs balance. Defaults are the most conservative choices, but where they differ from the official rules, the official rules win - just change the inputs.

---

## 1. Rule Mapping: Official Rules -> EA Implementation

### 1.1 Account Parameters ($50,000 One-Step CFD Challenge)

| Official parameter | Official value | EA implementation | Default input |
|---|---|---|---|
| Single-phase profit target | **$5,000 (10%)** | `g_target = initial balance x (1 + 10%)`, auto-flatten and equity-protection mode on target | `InpProfitTargetPct=10.0` |
| Max daily loss | **$2,000 (4%)**, 4% daily equity risk protection | Based on **equity**: `day-start equity - allowance` is the daily floor | `InpDailyLossPct=4.0`, `InpDailyLossBase=LOSS_BASE_INITIAL` |
| Max total drawdown | **$3,000 (6%)**, fixed 6% max drawdown floor, **fixed static drawdown** | `g_totalFloor = initial balance x (1 - 6%)`, **baseline never trails up with profit** (static), based on equity | `InpMaxTotalDDPct=6.0` |
| Min trading days | **3 trading days**, no maximum challenge duration | Counts distinct trading days involving this EA's trades; target must be combined with the day count to mark PASSED | `InpMinTradingDays=3` |
| Max leverage | **up to 1:100** | Checks `notional / equity <= 100` and margin < 80% of equity before ordering | `InpMaxLeverage=100.0` |
| Trader profit split | starts at 90%, **up to 100%** | Outside the EA's scope; see Chapter 10.5 for payouts | - |
| Fee refund policy | **100% full refund**, returned with the first funded profit split | Outside the EA's scope; evaluation fee $140.00 (was $233.33, 40% off), fully refunded at first payout | - |
| Consistency rule | **None**; trading style, lot size and strategy unrestricted | EA **imposes** no consistency / daily-profit-evenness constraints | - |
| Major news trading | NFP/FOMC and other high-impact releases allowed | EA **has no news filter**; `InpStartHour=0/InpEndHour=23` allows all hours | - |
| EA strategies | EAs / NinjaScript / automation allowed | This EA is MQL5 and can run alongside other EAs on one account (risk is account-wide) | - |
| Weekend holding | allowed | EA **has no Friday flatten logic**; positions can be held over the weekend | - |
| Payouts | 24h global crypto and bank wire | Outside the EA's scope | - |
| Challenge structure | One-step, **no phase 2**, funded account issued directly | EA enters PASSED after the target; no phase-2 simulation | - |
| Per-trader cap | combine up to **$400,000** active CFD capital | Outside the EA's scope | - |

### 1.2 Additional Disclosures

- **CFD accounts**: fixed static drawdown; **Futures accounts**: trailing drawdown calculated only at end of day (EOD), never intraday. This EA **targets CFD accounts only** and does not implement EOD trailing drawdown; for Futures accounts use a NinjaScript version and rewrite the risk engine.
- Complimentary CME/COMEX/NYMEX real-time data (Futures accounts), Tier-1 0.0-pip ECN liquidity (CFD instruments), E-Mini (ES/NQ) and Micro (MES/MNQ) contract switching, 90% -> 100% profit split.
- The official "zero hidden consistency traps" positioning matches the EA having no consistency constraints.

### 1.3 Other Account Sizes

The site offers $10,000 / $25,000 / **$50,000 (popular)** / $100,000 / $200,000. This manual and the defaults **target the $50,000 tier only**. For other tiers set `InpInitialBalance` to the matching amount; **whether the percentages remain 10%/4%/6% and the minimum remains 3 days must be verified tier by tier on the official site** - do not assume.

---

## 2. Deliverables and Layout

| File | Description |
|---|---|
| `AcutixFundedChallengeEA.mq5` | MQL5 source, one file, no external dependencies (only the built-in `Trade\Trade.mqh`) |
| `AcutixFundedEA_FullManual.md` | This manual |

The compiled `AcutixFundedChallengeEA.ex5` is produced by MetaEditor and is not part of the source delivery.

**Code structure index** (for further development):

| Block | Lines / functions | Purpose |
|---|---|---|
| Inputs | `input group 1~4` | All adjustable conventions |
| Persistence | `GV / GetGV / SetGV / ResetAllGV` | State across restarts |
| Notifications | `Notify` | Log / popup / sound / push |
| Flatten | `CloseAllAndClean / HaltAll` | Breach and target execution |
| Day counting | `RecordTradingDay / BumpTradesToday` | 3 days and per-day trade count |
| Self-check | `StartupChecks` | Input and terminal environment validation |
| **Risk engine** | **`RiskEngine / ComputeLevels`** | **Core, usually unchanged** |
| Position management | `ManagePositions` | Break-even stop |
| Lots / leverage | `CalcLots / LeverageOK` | Quantitative risk |
| Entry gating | `CanOpenNewTrade` | State-machine gate |
| **Example strategy** | **`TryStrategy`** | **Replace here to use your own strategy** |
| Panel | `UpdatePanel` | Chart Comment panel |
| Events | `OnInit / OnDeinit / OnTick / OnTimer / OnTradeTransaction` | Lifecycle |

---

## 3. Quick Start (5 Steps)

1. **Compile**: put the `.mq5` into `<MT5 data folder>/MQL5/Experts/` (a subfolder such as `Experts/AcutixFunded/` is recommended), open it in MetaEditor and press F7. MT5 build 2260+ is required (the `input group` syntax is used).
2. **Attach**: drag the EA onto any chart on the **evaluation account** (EURUSD suggested; chart timeframe does not matter since the EA reads `InpTF` internally) and enable "Algo Trading".
3. **Set inputs** (only these 4 on first use):
   - `InpInitialBalance = 50000` (use the matching amount for a different tier)
   - Confirm `InpDailyLossPct=4`, `InpMaxTotalDDPct=6`, `InpProfitTargetPct=10`, `InpMinTradingDays=3`
   - `InpDayOffsetHours`: set the timezone offset per the official "trading day" definition (default 0 = broker server day)
   - Notifications: `InpEnableAlert=true`; enable `InpEnablePush` for mobile push (requires a MetaQuotes ID configured in MT5)
4. **Check the Experts log**: `[AFCE] Startup complete | ... Target=55000.00 Daily floor=48000.00 Total floor=47000.00` means all is normal.
5. **Check the panel**: the top-left of the chart shows state, target progress, remaining headroom on both floors and the trading-day count. Enable algo trading only after confirming these.

> **Recommendation**: run one Strategy Tester pass per Chapter 9, then a 1-2 day live run on the simulated/evaluation account with reduced inputs while watching the panel, and only then go live.

---

## 4. Complete Input Reference

### 4.1 Account and Challenge Parameters

| Input | Default | Description |
|---|---|---|
| `InpInitialBalance` | 50000.0 | Initial balance. 0 = read the current balance on first attach and persist it. **Always set this explicitly if the account already has trades**, otherwise the baseline gets contaminated |
| `InpDailyLossPct` | 4.0 | Max daily loss % |
| `InpMaxTotalDDPct` | 6.0 | Static max total drawdown % |
| `InpProfitTargetPct` | 10.0 | Profit target % |
| `InpMinTradingDays` | 3 | Minimum trading days |
| `InpDailyLossBase` | `LOSS_BASE_INITIAL` | `INITIAL` = fixed allowance (4% x initial balance = $2,000); `DAYSTART` = floating, based on day-start equity (4% x day-start equity) |
| `InpTargetBasis` | `TARGET_BASIS_BALANCE` | `BALANCE` = target based on closed balance (default / conservative); `EQUITY` = target based on equity incl. floating profit (**not recommended**, retracements can create a "false target") |
| `InpSafetyBufferPct` | 0.25 | Soft guard buffer, % of initial balance (default $125). Entries pause when equity enters the floor + buffer zone |

### 4.2 Risk Execution

| Input | Default | Description |
|---|---|---|
| `InpCloseOnBreach` | true | Auto-flatten on breach / target |
| `InpCloseOnlyMagic` | false | true = only this EA's positions; **false = flatten all account positions** (recommended, risk is account-wide) |
| `InpCloseOnSoftGuard` | true | Flatten first when entering the soft guard |
| `InpAllowDayFiller` | false | When target is hit but days are short, allow the EA to keep opening 1 tiny-risk trade per day |
| `InpDeviationPoints` | 20 | Allowed deviation (points) for close/order |
| `InpMagic` | 20261213 | Magic number; must be unique when multiple EAs share an account |
| `InpOrderComment` | `AF-CFD-1Stage` | Order comment for portal reconciliation |
| `InpResetStateOnStart` | false | **Dangerous**: true clears all persisted state (including floor state and trading-day count) |

### 4.3 Example Strategy (Replaceable)

| Input | Default | Description |
|---|---|---|
| `InpTF` | `PERIOD_H1` | Strategy timeframe |
| `InpFastEMA / InpSlowEMA` | 50 / 200 | Dual-EMA trend filter |
| `InpATRPeriod` | 14 | ATR period |
| `InpSL_ATR` | 1.5 | SL distance = ATR x 1.5 |
| `InpRR` | 2.0 | TP = SL distance x 2 |
| `InpRiskPctPerTrade` | 0.25 | Risk per trade, % of initial balance ($125 default) |
| `InpMaxTradesPerDay` | 3 | Max entries per day |
| `InpMaxPositions` | 1 | Max concurrent positions of this EA |
| `InpMaxSpreadPoints` | 20 | Max allowed spread (points) |
| `InpStartHour / InpEndHour` | 0 / 23 | Trading session (server hours; overnight ranges handled automatically) |
| `InpAllowBuy / InpAllowSell` | true / true | Direction switches |
| `InpBreakEvenAtR` | 1.0 | Move SL to break-even at 1R; 0 = off |
| `InpMaxLeverage` | 100.0 | Effective leverage cap |
| `InpEnableLeverageCap` | true | Enable leverage / notional checks |

### 4.4 Day Boundary and Notifications

| Input | Default | Description |
|---|---|---|
| `InpDayOffsetHours` | 0 | Day-boundary offset in hours; 0 = broker server day |
| `InpEnableAlert` | true | Popup alerts on key events |
| `InpEnablePush` | false | Mobile push (requires MetaQuotes ID in MT5) |
| `InpEnableSound` | true | Sound alerts (default `alert.wav`) |
| `InpSoundFile` | `alert.wav` | Sound file (relative to the `Sounds` folder) |
| `InpShowPanel` | true | Chart info panel |
| `InpVerboseLog` | true | Verbose logging |

---

## 5. Risk Engine Details

### 5.1 The Three Levels (Concrete Numbers for $50,000)

```
Initial balance B0       = 50,000
Profit target T          = B0 x (1 + 10%) = 55,000
Static total floor Ftot  = B0 x (1 -  6%) = 47,000   <- baseline is always B0, never trails up
Daily loss floor Fday    = day-start equity E0 - B0 x 4% = E0 - 2,000
Safety buffer buf        = B0 x 0.25% = 125
Soft guards Gtot / Gday  = 47,125 / (E0 - 2,000 + 125)
```

**What "static" means**: even if equity rises to $53,000, the total drawdown floor stays at $47,000 rather than becoming $53,000 - $3,000. `ComputeLevels()` derives `g_totalFloor` only from `g_initBalance` and never updates the baseline - the core difference from EOD trailing drawdown.

### 5.2 Decision Order (Every Tick + 1s Timer)

1. **Day rollover**: when `DayTag(TimeTradeServer() + offset)` changes -> reset `day-start equity = current equity` and zero the entries-today counter.
2. **Hard floors (equity)**:
   - `equity <= Ftot` -> `STATE_BREACH_TOTAL`, flatten + delete orders + halt + strong alert
   - `equity <= Fday` -> `STATE_BREACH_DAILY`, same as above
3. **Soft guard**: `equity <= Gtot` or `equity <= Gday` -> `g_softGuard=true`; by default flatten first and **block new entries**; automatically clears when equity moves back above the guard. Absorbs spread, slippage and overnight gaps to avoid "a $20 miss triggering the floor".
4. **Profit target**: `evaluation basis >= T` and state is RUNNING -> `STATE_TARGET_REACHED`, flatten + block entries + strong alert.
5. **Challenge complete**: `STATE_TARGET_REACHED` and `trading days >= 3` -> `STATE_PASSED`, halt and prompt to confirm in the portal.

> **Why a timer**: a growing floating loss may come with no new ticks, so `OnTick` alone can miss it. `OnTimer` recomputes equity and floors every second - essential for equity-based risk control.

### 5.3 Two Daily Loss Conventions

| Convention | Formula | Characteristic |
|---|---|---|
| `LOSS_BASE_INITIAL` (default) | `Fday = E0 - 0.04 x B0` | **Fixed $2,000/day**, literally matching the page's "$2,000 (4%)", most conservative |
| `LOSS_BASE_DAYSTART` | `Fday = E0 - 0.04 x E0 = 0.96 x E0` | Allowance floats with day-start equity; larger when equity is above the initial balance |

The page says "4% daily equity risk protection" and labels `$2,000 (4%)`, so the default is the fixed $2,000. **If the official calculation is a percentage of the day's equity, set `InpDailyLossBase=LOSS_BASE_DAYSTART`**.

### 5.4 Trading-Day Counting

- Trigger: `OnTradeTransaction` catches `TRADE_TRANSACTION_DEAL_ADD` with `DEAL_MAGIC == InpMagic`, `DEAL_SYMBOL == _Symbol`, `DEAL_ENTRY_IN/INOUT`.
- Keyed by `YYYYMMDD` into terminal global variables `Day_0..Day_N` and `DayCount`, **deduplicated** and **persisted across EA and terminal restarts**.
- The official "3 trading days" normally means 3 distinct days with at least one trade; the EA records days when **this EA opened a trade**. **Manual trades or other EAs' trades do not count here**; the portal display is authoritative.
- If target is reached but days are short: the EA enters equity-protection mode and blocks entries, so the count does not grow. Two options:
  - Recommended: **disable the EA's algo trading, then place 1 very small manual lot and close it immediately**, once per day, to reach the count (no consistency rule, so this does not affect the challenge);
  - Or set `InpAllowDayFiller=true` so the EA opens at most 1 tiny-risk trade per day (`InpMaxTradesPerDay`) using the example strategy - this still carries market risk.

### 5.5 State Machine

```
           [Start] --self-check failed--> STATE_CONFIG_ERROR (never opens positions)
              |
              v
        STATE_RUNNING <---- equity back above guard (clears softGuard only)
              |  |  |
   target(T)  |  |  +-- hard floor --> STATE_BREACH_DAILY / STATE_BREACH_TOTAL --> [permanent halt]
              |  +----- soft guard --> g_softGuard=true (entries blocked, recoverable)
              v
     STATE_TARGET_REACHED (equity protection, entries blocked)
              | trading days >= 3
              v
        STATE_PASSED --> [permanent halt, prompt to confirm in portal]
```

Terminal states (BREACH_*, PASSED, CONFIG_ERROR) are **written to terminal global variables**, so an EA restart keeps the halt and cannot be bypassed by "just refreshing". `STATE_TARGET_REACHED` is persisted too.

**The only way to reset state**: set `InpResetStateOnStart=true` and re-attach (deletes all global variables prefixed `AFCE_<account>_<symbol>_`). Use it only when changing accounts, starting a new challenge, or when the official side confirms a restart is allowed; resetting state on an account that already breached a floor **does not change the official challenge result** - it merely lets the EA open positions again, which is extremely risky.

### 5.6 Four Convention Assumptions to Verify

| # | Assumption | Default | If the official rule differs |
|---|---|---|---|
| 1 | "Single day" timezone / boundary | Broker server day (offset 0) | Adjust `InpDayOffsetHours`, or check the cutover time in the portal |
| 2 | Daily loss base | Fixed 4% x initial balance = $2,000 | Set `InpDailyLossBase=LOSS_BASE_DAYSTART` |
| 3 | Target evaluation | Based on **balance** | If based on equity, set `InpTargetBasis=TARGET_BASIS_EQUITY` (higher risk) |
| 4 | Floors based on **equity** (incl. floating loss) | Yes (conservative) | If based on balance, change `equity` to `balance` in `RiskEngine()` (**not recommended**; floating loss can pierce the floor instantly) |

Also: `InpCloseOnlyMagic=false` means a breach flattens **all** positions on the account (including manual trades / other EAs). This is intentional - floors are account-wide. If other strategies share the account, coordinate before attaching, or set it to `true` and accept the narrower protection.

---

## 6. Example Strategy

### 6.1 Logic (H1, Checked Once per New Bar)

**Trend filter**: `EMA(50) > EMA(200)` long only; `EMA(50) < EMA(200)` short only.
**Entry trigger** (uses the closed bar at shift 1 to avoid intrabar false signals):
- Long: `EMA50 > EMA200` and `Close[1] > EMA50[1]` and `Close[1] > High[2]`
- Short: `EMA50 < EMA200` and `Close[1] < EMA50[1]` and `Close[1] < Low[2]`

**SL / TP**: `SLdist = ATR(14) x 1.5` (never below the symbol's `SYMBOL_TRADE_STOPS_LEVEL`), `TP = SLdist x 2.0`, i.e. a fixed 1:2 reward-to-risk ratio.
**Lots**:
```
Loss per lot     = (SLdist / SYMBOL_TRADE_TICK_SIZE) x SYMBOL_TRADE_TICK_VALUE
Risk amount      = initial balance x InpRiskPctPerTrade / 100      // default $125
Lots             = floor(risk amount / loss per lot / step) x step
                   clamped between SYMBOL_VOLUME_MIN and SYMBOL_VOLUME_MAX
```
**Extra constraints**: spread <= 20 points, inside the session, <= 3 trades/day, <= 1 concurrent position, effective leverage <= 1:100, estimated margin < 80% of equity.
**Break-even stop**: at 1R floating profit, SL moves to the open price +/- minimum stop distance, reducing give-back (especially useful on static-drawdown accounts).

### 6.2 Why It Is Designed This Way

- 0.25% risk per trade, 1:2 R:R, max 3 trades/day: even 8 consecutive losses are only about -2%, leaving **headroom to both the 4% daily floor and the 6% total floor**; a single losing streak cannot knock you out by itself.
- All-hours trading, no news filter, no Friday flatten, no consistency constraints - fully aligned with the official "major news trading, EA strategies, weekend holding, no consistency rule".
- Risk per trade uses **initial balance** rather than current equity, so winning does not automatically increase position size (a static-drawdown account does not need "compounding sprints").

### 6.3 Using Your Own Strategy

**Change only `TryStrategy()`**, leave everything else alone:

1. Keep `if(!CanOpenNewTrade()) return;` at the top - the gate for the entire state machine and soft guard.
2. Replace the signal generation; still call `CalcLots(slDist)` and `LeverageOK(lots,price,ot)` at the end, then place `trade.Buy/Sell` with `sl`, `tp` and `InpOrderComment`.
3. If you use pending orders, note that `CloseAllAndClean()` already deletes pending orders with the same magic.
4. If you remove hard stops, add equity-level protection in `ManagePositions()` yourself - otherwise the static drawdown floor is only triggered passively, after being pierced.
5. For several EAs on one account, give each a different `InpMagic` and lower `InpMaxPositions` to account for combined exposure.

---

## 7. Panel Field Reference

| Field | Meaning |
|---|---|
| State | Current lifecycle state; `[Safety buffer - entries paused]` means the soft guard is active |
| Initial / Balance / Equity | Static drawdown baseline, closed balance, equity incl. floating PnL |
| Target / Current / Progress | $55,000 target, evaluation basis value, completion % |
| Daily floor / Headroom | Today's equity lower limit, how much floating loss remains available |
| Total floor / Headroom | $47,000, distance to the static floor |
| Soft guard | Daily/total guard prices and buffer percentage |
| Day start / Entries today | Equity snapshot at day rollover, `n/3` entries |
| Days | `recorded/need 3`, **counts this EA's trades only** |
| Positions / Leverage cap | Current magic positions, 1:100 |
| Day boundary | Offset hours and current reference day `YYYYMMDD` |

---

## 8. Notifications and Logs

| Event | Log | Popup / sound / push |
|---|---|---|
| Startup, new trading day, day recorded, break-even move, entry | yes | no |
| Entering soft guard | yes | no (avoids noise) |
| Target, challenge passed, floor breach, self-check failure | yes | yes (strong alert) |

All log lines use the `[AFCE]` prefix and can be filtered in MT5 "Toolbox -> Experts". Sample key lines:

```
[AFCE] Startup complete | Account=... Initial=50000.00 Target=55000.00 Daily floor=48000.00 Total floor=47000.00 State=Running RUNNING
[AFCE] New trading day 20261214, day-start equity=50000.00
[AFCE] Open BUY 0.62 lots @ 1.08523 SL=1.08380 TP=1.08809 risk=0.25 USD
[AFCE] Trading day recorded 20261214, total 1 days / need 3 days
[AFCE] Profit target 55000.00 reached (basis 55012.40); equity-protection mode...
[AFCE] All challenge conditions met: target 55000.00 reached + 3 trading days...
```

---

## 9. Backtesting and Forward Testing

### 9.1 Strategy Tester Settings

| Item | Recommendation |
|---|---|
| EA | `AcutixFundedChallengeEA` |
| Symbol | Same as live (spread, contract specs and tick value affect lot sizing) |
| Timeframe | Any (EA reads `InpTF` internally), H1 suggested |
| Model | **Every tick based on real ticks** (finest granularity) |
| Spread | Use real / variable spread, not a fixed 1 point |
| Initial deposit | 50000, currency matching the evaluation account |
| Leverage | 1:100 |
| Optimization | Optimize `InpFastEMA/InpSlowEMA/InpSL_ATR/InpRR` only, **never the risk percentages** |

### 9.2 Important Limitations

- The Strategy Tester account is an independent simulated account and **does not read the official challenge status**; floors and trading-day counting work on the local account during backtests too, which is useful for verifying logic but is not the official verdict.
- `TimeTradeServer()` in the Tester may differ from the real broker's day boundary; day-boundary conclusions must come from the live simulated account.
- The official disclosure cites CFTC Rule 4.41: simulated / hypothetical performance results have limitations and **do not guarantee future live results**.
- Suggested order: backtest for logic -> attach to the evaluation account **with algo trading off and watch the panel for 1 day** -> enable algo trading with `InpRiskPctPerTrade` lowered to 0.1% for 2 days -> restore 0.25% once panel, day boundary and notifications are confirmed.

---

## 10. Live Challenge Runbook

### 10.1 Day 0 Checklist

- [ ] Verify 10%/4%/6%/3 days/1:100 and the current account tier line by line in the portal
- [ ] Confirm it is a **CFD account** (Futures use EOD trailing drawdown; this EA does not apply)
- [ ] Confirm the "single day" boundary timezone and set `InpDayOffsetHours`
- [ ] Set `InpInitialBalance` explicitly to 50000 (do not leave 0)
- [ ] "Algo Trading" is enabled in MT5, and both terminal and account allow EA trading
- [ ] If other EAs share the account, confirm `InpMagic` is unique and `InpCloseOnlyMagic` is set as intended
- [ ] Test notifications: trigger one popup manually (or temporarily enable `InpEnableAlert` and check the log)
- [ ] The four panel numbers match Chapter 5.1: 55,000 / 48,000 / 47,000 / 47,125

### 10.2 Daily Routine

1. After the open, glance at the panel: **headroom** (daily/total), entries today, trading-day count.
2. If `[Safety buffer - entries paused]` appears, the EA has already flattened and halted; **do not add positions manually** - it recovers automatically when equity moves back above the guard.
3. On a strong alert popup (target / breach / challenge passed), log in to the portal immediately to verify; do not trust the EA panel alone.
4. For maintenance downtime, switch off MT5's global "Algo Trading" button; EA state stays in global variables.

### 10.3 After the Target

- The EA flattens automatically, enters `STATE_TARGET_REACHED` and **opens no more positions** (equity protection).
- If trading days < 3: complete them per Chapter 5.4; `InpAllowDayFiller=true` lets the EA do it.
- Target + 3 days -> `STATE_PASSED`, popup prompting you to confirm in the portal.
- **Official steps are still manual**: log in to the portal to confirm the result and wait for the funded account. The EA does not communicate with the portal.

### 10.4 After a Breach

- The EA flattens all account positions, deletes pending orders and halts permanently (terminal state persisted).
- **Do not** resurrect the EA with `InpResetStateOnStart`; first confirm the challenge status and whether a repurchase is allowed with official support.
- Save the Experts log (`[AFCE]` lines) for review.

### 10.5 Payouts, Profit Split and Evaluation Fee

| Item | Description |
|---|---|
| Profit split | Starts at 90%, can scale up to 100% |
| Evaluation fee | $140.00 (was $233.33, 40% off) |
| Refund | One-time refundable fee, **100% refunded with the first funded payout**, together with the first funded profit split |
| Payout methods | 24h global crypto and bank wire |

All of the above is official site information; **the EA performs no fund operations**; exact timing and conditions follow the portal.

---

## 11. FAQ

**Q: Can the EA guarantee a pass?**
A: No. It only translates the rules into programmatic hard constraints to avoid "rule-based mistakes" (over-loss, forgetting to flatten, forgetting the 3 days). Profitability still depends on the strategy and the market.

**Q: Why is the target based on balance instead of equity?**
A: Equity includes floating profit; spiking to $55,000 and falling back creates a "false target" and makes the EA lock in too early. Balance is the conservative default; if the official basis is equity, change `InpTargetBasis`.

**Q: Static drawdown vs EOD trailing drawdown?**
A: The static baseline is always the initial balance ($47,000 never moves); EOD trailing moves the baseline up with end-of-day equity. Only the former is implemented here, for CFD accounts; Futures accounts need separate EOD logic.

**Q: Can I trade NFP/FOMC and hold over the weekend?**
A: Officially allowed, and the EA adds no news/weekend filters. You can still narrow the session with `InpStartHour/InpEndHour` yourself.

**Q: The official rules say "no consistency rule" - will the EA restrict my style?**
A: No. There are no daily-profit-evenness, min/max lot ratio or consistency-score constraints; it only limits **loss ceilings** and **its own strategy inputs**.

**Q: Can several EAs run on one account?**
A: Yes (EA strategies are allowed). But with `InpCloseOnlyMagic=false`, a breach by this EA flattens all positions; also the **trading-day count** only includes this EA's trades. Use distinct `InpMagic`, different symbols and smaller `InpMaxPositions`.

**Q: Is state lost after restarting MT5?**
A: No. Initial balance, state, day-start equity, the trading-day set, today's count and last bar time are all in terminal global variables (`AFCE_` prefix). **Changing account / symbol** produces a new prefix, so they do not interfere.

**Q: Why did it halt at $47,050 equity when the floor is $47,000?**
A: The soft guard (default $47,125) halts before the hard floor to leave room for spread/slippage. If unwanted, set `InpSafetyBufferPct=0` and `InpCloseOnSoftGuard=false`.

**Q: Can it run $10,000 / $200,000 tiers?**
A: Changing `InpInitialBalance` works, but **percentages and minimum days must be re-verified with the official portal**; do not assume they match the $50k tier.

**Q: What about Futures / NinjaTrader 8 accounts?**
A: This EA is MQL5 for CFD accounts. Futures accounts use NinjaScript with EOD trailing drawdown risk logic; the official side also provides CME/COMEX/NYMEX real-time data and ES/NQ, MES/MNQ contract switching.

---

## 12. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| Compile error on `input group` | MT5 build too old | Upgrade to build 2260+, or turn `input group` lines into plain comments |
| Log shows `Config error` / `STATE_CONFIG_ERROR` | Self-check failed | Read the specific log line; common ones are `InpFastEMA>=InpSlowEMA`, `daily>=total drawdown`. After fixing, restarting the EA resets to RUNNING automatically; floors and day count are kept |
| Never opens positions | `CanOpenNewTrade()` gate blocks | Check in order: soft guard, state, algo trading switch, `ACCOUNT_TRADE_EXPERT`, spread, session, daily count, positions, indicator cache (`BarsCalculated`) |
| Panel numbers differ from expectations | Initial balance baseline contaminated | Set `InpInitialBalance` explicitly; for a full restart use `InpResetStateOnStart=true` (with care) |
| Lots = 0 / order fails | `SYMBOL_TRADE_TICK_VALUE` is 0 or unusual symbol specs | Use a mainstream symbol; check `retcode` and its description in the log |
| Trading-day count not growing | Deal lacks this EA's magic / symbol mismatch / `HistoryDealSelect` failed | Confirm `InpMagic` and the chart symbol; manual trades do not count |
| Still opens positions after a breach | Global algo trading switched on externally and EA removed | Keep the EA on the chart; terminal states are enforced by the EA together with the terminal switch |
| No push received | MetaQuotes ID not configured | Configure MT5 "Tools -> Options -> Notifications", then enable `InpEnablePush` |
| No sound | `alert.wav` missing | Use a filename that exists in the `Sounds` folder |

---

## 13. Risk Disclosure and Compliance

- **High-risk instruments**: CFDs, forex and exchange-traded Futures carry high risk and may not suit all investors; the entire capital may be lost (simulated funds in an evaluation environment).
- **Simulated environment**: the official disclosure states all evaluation and funded accounts operate in simulated trading environments backed by real institutional liquidity and CME Group market feeds; this is not live principal trading.
- **CFTC Rule 4.41**: hypothetical or simulated performance results have inherent limitations; simulated results do not represent future actual trading performance.
- **No consistency rule != no risk**: the official "zero hidden consistency traps, trading style / lot size / strategy unrestricted" still has the 4% daily loss and 6% static total drawdown as hard constraints, calculated on equity (incl. floating loss).
- **Rule changes**: percentages, account tiers, fees, day-boundary conventions and payout conditions follow the latest official announcements. This manual and the EA defaults are not a promise or interpretation of the rules.
- **Technical risk**: network outages, terminal crashes, VPS drops, broker server day-cutover differences, sudden spread widening and gaps can all prevent timely flattening. **Use a stable VPS with a 24/7 terminal**, and do not set the soft guard buffer to 0.
- **Disclaimer**: the EA and this manual are for technical reference only, not investment advice, solicitation or a promise of returns. Users bear full trading and compliance responsibility.

---

## 14. Version History

| Version | Date | Content |
|---|---|---|
| v1.00 | 2026-12-13 | First release: full MQL5 EA (example strategy + static drawdown / daily loss / target / trading-day risk control + persistence + panel + notifications) and companion manual |

---

## Appendix A - Rule Quick Card

```
Account   : AcutixFunded One-Step CFD Challenge - $50,000 - fixed static drawdown
Target    : +10%  = +$5,000  -> $55,000
Daily     :  4%  = -$2,000 / day  (equity basis, daily floor = E0 - 2,000)
Total DD  :  6%  = -$3,000      (static, baseline always $50,000 -> floor $47,000)
Min days  : 3 trading days (no max challenge duration)
Leverage  : up to 1:100
Consistency: none
Allowed   : news trading / EAs / weekend holding
Fee       : $140 (was $233.33, 40% off), fully refunded at first payout
Split     : 90% -> up to 100%
Payouts   : 24h crypto / bank wire
One-step  : no phase 2, funded account issued directly
```

## Appendix B - Formula Quick Card

```
T      = B0 x (1 + TargetPct/100)
Ftot   = B0 x (1 - MaxDDPct/100)                      // static, baseline always B0
Fday   = (Base==INITIAL)  ? E0 - B0 x DailyPct/100
                          : E0 x (1 - DailyPct/100)
buf    = B0 x BufferPct/100
Gtot   = Ftot + buf ;  Gday = Fday + buf
Loss/lot = (SLdist / TickSize) x TickValue
Lots   = clamp( floor( (B0 x RiskPct/100) / Loss/lot / Step ) x Step , VolMin, VolMax )
Effective leverage = Lots x ContractSize x Price / Equity  <= 100
```

## Appendix C - Global Variable Keys

Prefix: `AFCE_<ACCOUNT_LOGIN>_<SYMBOL>_`

| Key | Type / meaning |
|---|---|
| `InitBalance` | Initial balance baseline |
| `State` | Lifecycle state (terminal states persisted) |
| `DayTag` | Current reference day `YYYYMMDD` |
| `DayStartEquity` | Day-start equity |
| `DayCount` / `Day_0..Day_N` | Deduplicated trading-day set |
| `TradesToday` / `TradesDayTag` | Entries today |
| `LastBarTime` | Last processed bar time |

> To clear everything, re-attach with `InpResetStateOnStart=true`, or delete all variables with that prefix in MT5 "Tools -> Global Variables".

---

**Final reminder**: the EA handles "not making rule-based mistakes"; the portal decides "whether it counts as a pass". The portal is authoritative for both.
