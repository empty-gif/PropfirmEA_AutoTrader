# AcutixFunded EA - Quick Guide

For `AcutixFundedEA.mq5` (MT5 / MQL5). **One file, 11 inputs, no external dependencies.**

In one sentence: the official rules are written as hard constraints, so a breach or a hit target flattens everything and halts; a very simple example strategy is included and runs as-is.

---

## 1. Rule Mapping ($50,000 One-Step CFD Tier)

| Official rule | Value | In the EA |
|---|---|---|
| Profit target | +10% = $5,000 | Balance >= **55,000** -> flatten and halt |
| Max daily loss | 4% = $2,000 | Equity <= **day-start equity - 2,000** -> flatten and halt |
| Max total drawdown | 6% = $3,000, static | Equity <= **47,000** -> flatten and halt; **this floor never trails up** |
| Min trading days | 3 trading days | Counts distinct days on which this EA opened a trade; checked on target |
| Up to 1:100 | - | 0.25% risk per trade, max 3 trades/day; exposure far below the cap |
| No consistency rule | - | No consistency or daily-profit-evenness limits |
| News / EAs / weekend holding | allowed | No news filter, no Friday flatten |

> The official disclosure states CFD accounts use **fixed static drawdown**, while Futures accounts use EOD trailing drawdown - this EA **applies to CFD accounts only**.
> Exact percentages and the day-boundary convention follow the portal; when changing account tiers, edit `InpInitial` and re-verify the percentages.

---

## 2. Three-Step Setup

1. Put the `.mq5` into `MQL5/Experts/` and press **F7** in MetaEditor to compile.
2. Attach it to a chart on the **evaluation account** and enable "Algo Trading". Only `InpInitial=50000` needs checking; all other inputs can stay at defaults.
3. The Experts log should show `[AF-Lite] Started | ... Target 55000.00 ... Total floor 47000.00`, and the chart panel should show the four numbers.

A Strategy Tester run (real tick model) followed by 1 live day watching the panel is recommended.

---

## 3. The 11 Inputs

| Input | Default | Description |
|---|---|---|
| `InpInitial` | 50000 | Initial account balance |
| `InpTargetPct` | 10 | Target % |
| `InpDailyPct` | 4 | Daily loss % |
| `InpDDPct` | 6 | Static total drawdown % |
| `InpMinDays` | 3 | Minimum trading days |
| `InpRiskPct` | 0.25 | Risk per trade, % of initial balance (about $125) |
| `InpBuffer` | 100 | Pause entries within $100 of a floor, to avoid slippage breaches |
| `InpMaxSpread` | 20 | Max spread (points) |
| `InpMaxTradesDay` | 3 | Max entries per day |
| `InpMagic` | 20261213 | Change when running several EAs on one account |
| `InpPanel` | true | Chart panel |

Strategy settings are fixed with `#define` in the source (EMA 50/200, ATR 14, SL 1.5 x ATR, RR 2.0, H1). **To change strategy, edit only `TryEntry()`**; the `Check()` risk section stays untouched.

---

## 4. How the Four Lines Are Computed

```
Target       = 50000 x 1.10      = 55000
Total floor  = 50000 x 0.94      = 47000   <- static, constant
Daily floor  = day-start equity - 2000
Entry guard  = each floor + 100
```

- All decisions use **equity** (including floating loss), the conservative choice.
- Day boundary follows the **broker server day**; day-start equity is resampled on rollover.
- Both `OnTick` and a 1-second timer recompute, so a growing floating loss without new ticks cannot slip through.
- Halt state is written to terminal global variables (prefix `AF<account>_`); **restarting the EA does not bypass it**.

---

## 5. Things to Know

**Target hit before 3 days**: the EA flattens, halts and prompts you. Place 1 tiny manual trade per day (no consistency rule, so this does not affect the challenge). **The portal's day count is authoritative** - the EA counts only its own trades.

**Changing strategy**: replace `TryEntry()`, keep the gate checks at its start, and keep using `Lots()` for sizing. Do not remove the hard stop.

**A breach flattens all account positions** (including manual trades / other EAs), because the floors are account-wide.

**Resetting state**: delete the `AF<account>_` variables in MT5 "Tools -> Global Variables", or change `InpMagic`. Only do this when changing accounts or starting a new challenge; resetting after a breach **does not change the official result**.

**The EA does not talk to the portal**: confirming the challenge, receiving the funded account, payouts and the fee refund are all manual steps.

---

## 6. Risk Notice

CFDs / forex / Futures are high-risk instruments; AcutixFunded discloses that evaluation and funded accounts run in **simulated trading environments**, and CFTC Rule 4.41 notes the inherent limitations of simulated performance. Network outages, terminal disconnects, spread widening and gaps can prevent timely flattening; **a VPS with an always-on terminal is recommended**. This EA only handles "not making rule-based mistakes", **does not guarantee a pass**, and is not investment advice.

---

## Appendix: Common Issues

- **No entries?** Check: algo trading switch, panel state, guard (within floor + $100), spread, 3-per-day cap, an existing position, indicator cache not ready.
- **Numbers wrong?** Confirm `InpInitial` is explicitly set, the EA is on the evaluation account, and the account currency matches the initial balance.
- **Compile error?** Upgrade MT5 (build 2260+ recommended); this version does not use newer syntax such as `input group`.
- **Futures / NinjaTrader?** No - the EOD trailing drawdown logic is completely different.

Rules and fees follow the latest official AcutixFunded announcements.
