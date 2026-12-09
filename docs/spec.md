# Handoff Spec — Anchored VWAP Indicator (MQL5)

Status: design complete for stage one. No implementation yet.
Target: MetaTrader 5 custom indicator, `#property indicator_chart_window`.
Audience: implementation agent.

---

## 1. Purpose

Plot a single **Volume Weighted Average Price (VWAP)** line on the price chart,
starting from a user-chosen **anchor time** and running to the newest bar. The
line updates live with the forming bar.

Stage one is deliberately narrow: one line, four inputs (anchor time + color,
style, width). No in-chart picking, no volume-type selection, no multi-timeframe
aggregation.

---

## 2. Terminology

- **Anchor time** — the timestamp from which accumulation begins. Server time.
- **Anchor bar** — the bar that contains the anchor time; the first bar that
  contributes volume. It is included in full (see §5).
- **Real volume** — exchange volume (`long volume[]` parameter of
  `OnCalculate`, equivalent to `MqlRates.real_volume`).
- **Typical price (TP)** — `(High + Low + Close) / 3` of a bar.
- **Latest bar** — index of the newest bar in the series, including the forming
  (unclosed) bar.

---

## 3. Scope

### In scope
- Single VWAP line from anchor time to the latest bar.
- Anchor chosen by a `datetime` input; sentinel `0` means "start of the latest
  bar's day".
- Live update on every tick, including the forming bar.
- Correct re-resolution of the anchor when the chart timeframe changes.
- Line color, style, width inputs.
- Real volume only (futures target).

### Explicitly out of scope (deferred)
- In-chart anchor picking (pick-mode button, draggable line, chart click).
- Volume-type input and tick-volume fallback.
- Computing from a fixed base timeframe and aggregating up.
- Session preset, rolling session anchor, Week/Month/Quarter/Year presets.
- Persisting the anchor across restarts / manual reset control.
- Value labels, alerts, tooltips, Data Window extras.

---

## 4. Inputs

| Name            | Type               | Default        | Notes |
|-----------------|--------------------|----------------|-------|
| `InpAnchorTime` | `datetime`         | `0`            | `0` = 00:00:00 server time of the day containing the latest bar. Any non-zero value is used literally as the anchor (server time). Label/comment must explain the `0` sentinel, e.g. `Anchor time (0 = start of latest day)`. |
| `InpColor`      | `color`            | `clrDodgerBlue`| Line color. |
| `InpStyle`      | `ENUM_LINE_STYLE`  | `STYLE_SOLID`  | Line style. |
| `InpWidth`      | `int`              | `1`            | Line width; clamp/limit to `1..5`. |

Inputs should be grouped (e.g. via `#property` or group comments):
`--- Anchor ---`, `--- Appearance ---`.

Notes:
- MT5 input defaults are compile-time constants, so the dialog will literally
  show `1970.01.01 00:00:00` when `InpAnchorTime` is `0`. This is expected and
  must be documented in the input comment/tooltip.
- Editing any input reinitialises the indicator (MT5 behaviour); a full
  recalculation is therefore expected.

---

## 5. Anchor resolution

Resolve in this order. All times are server time.

1. **Determine the reference "latest bar" time.** Use the newest bar's open
   time from the chart series (`time[latest]`), *not* `TimeCurrent()`. This
   keeps behaviour sane on weekends/holidays when the last bar is from a
   previous day.
2. **Compute `anchor_time`:**
   - If `InpAnchorTime == 0`: `anchor_time` = 00:00:00 of the server day
     containing `time[latest]`.
   - Else: `anchor_time = InpAnchorTime`.
3. **Clamp to available history:**
   - If `anchor_time < time[0]` (older than the oldest loaded bar): set
     `anchor_index = 0` and compute from the first available bar.
4. **Find the anchor bar:** `anchor_index` = the largest bar index whose open
   time is `<= anchor_time`. This is the bar **containing** the anchor, and it
   is included in full even when `anchor_time` falls mid-bar.
   - Example: 1h chart, anchor `09:35` → the `09:00` bar is the anchor bar.
5. **Future anchor:**
   - If `anchor_time >= time[latest] + PeriodSeconds(_Period)` (i.e. beyond the
     forming bar), the anchor is in the future: draw **nothing** (leave the
     whole buffer `EMPTY_VALUE`).
   - If `anchor_time` lies inside the forming bar (between `time[latest]` and
     its nominal end), the forming bar is the anchor bar: include it.
6. **Timeframe change:** the anchor *timestamp* is preserved. `anchor_index` is
   recomputed against the new series (the containing bar on the new timeframe)
   and all values are rebuilt. This is a hard requirement.

Implementation note: resolve `anchor_index` with a binary search over `time[]`
for efficiency; `time[]` is sorted ascending.

---

## 6. Calculation

For bars `i` from `anchor_index` to `latest`:

```
TP_i = (High_i + Low_i + Close_i) / 3
V_i  = RealVolume_i            // long, cast to double
sumPV += TP_i * V_i
sumV  += V_i
VWAP_i = (sumV > 0) ? sumPV / sumV : EMPTY_VALUE
```

Rules:
- Bars before `anchor_index` are `EMPTY_VALUE` (not drawn).
- **Zero-volume bars:** contribute `0` to both sums, so `VWAP` naturally
  repeats the prior value. Do not special-case them.
- **No volume yet:** if `sumV == 0` (e.g. the first bars after the anchor have
  no trades), emit `EMPTY_VALUE`. The line therefore begins at the first bar
  where cumulative volume becomes positive.
- **Forming bar:** included; use its running H/L/C and volume-so-far. It is
  recomputed on every tick.
- **Precision:** accumulate `sumPV` and `sumV` as `double`. Volumes fit exactly
  in `double` for normal futures ranges.

Data source: use the `long &volume[]` array supplied to `OnCalculate`
(real volume). Do **not** use `tick_volume[]`. For symbols without real
volume the series is zero → no line; this is accepted for stage one.

---

## 7. Rendering

- `#property indicator_chart_window`
- `#property indicator_buffers 1`
- `#property indicator_plots 1`
- Plot 1:
  - type `DRAW_LINE`
  - label `"VWAP"`
  - color `InpColor`, style `InpStyle`, width `InpWidth`
  - buffer: one `double`, `INDICATOR_DATA`
- Set the plot empty value to `EMPTY_VALUE` so pre-anchor and undefined points
  are not drawn.
- Plot colour/style/width from inputs via `PlotIndexSetInteger` /
  `PlotIndexSetDouble` (or the `#property` directives plus runtime setters).
- No separate indicator window; overlay only.

---

## 8. Update / recalculation contract

Non-repainting requirement: once a bar has closed, its plotted value must never
change. Only the forming bar may change between ticks.

- **Full rebuild** (clear buffer; accumulate from `anchor_index`) when any of:
  - first calculation (`prev_calculated == 0`),
  - resolved `anchor_index` differs from the previously stored one,
  - chart symbol or timeframe changed,
  - `rates_total < prev_calculated` (history truncated),
  - history backfill/older bars added such that bar indexing shifted.
- **Incremental** otherwise:
  - keep the already-computed values up to the last closed bar,
  - recompute the forming bar (and the bar that just closed) from maintained
    running sums,
  - add the just-closed bar's contribution to the running sums exactly once.

An acceptable v1 simplification is to recompute from `anchor_index` on every
`OnCalculate` call, provided the line remains non-repainting. Prefer the
incremental version if straightforward.

Defensive: store `_Symbol`, `_Period`, and the resolved `anchor_index` as
module-level state; compare on each call and force a full rebuild if they
changed.

---

## 9. Edge cases summary

| Case | Behaviour |
|------|-----------|
| `InpAnchorTime == 0` | Anchor at 00:00 of the latest bar's day. Rolls to the new day when a new day starts (documented). |
| Weekend / market closed | Latest bar is Friday's; anchor is Friday 00:00, not Saturday. |
| Anchor before loaded history | Clamp to first available bar. |
| Anchor in the future | No line (all `EMPTY_VALUE`). |
| Anchor mid-bar | Containing bar included in full. |
| Anchor exactly on a bar open | That bar is the anchor bar. |
| Zero-volume bar after accumulation started | VWAP unchanged (carry forward). |
| Zero cumulative volume | `EMPTY_VALUE` until the first positive cumulative volume. |
| All real volumes zero | No line. |
| Timeframe switch | Anchor timestamp preserved; anchor bar re-resolved; full rebuild. |
| Symbol switch on same chart | Full rebuild (indicator is reinitialised by MT5 anyway). |
| Terminal left open past midnight (default 0) | Anchor rolls to the new day; VWAP restarts. Expected. |
| Reattach / restart terminal (default 0) | Anchor resolves to the current day again. |
| Multiple indicator instances | Independent; each has its own inputs and buffer. |
| Zoom / scroll / history download | Values must stay stable; rebuild only when structure changes. |

---

## 10. Deliverables

Suggested layout (adjust to repo conventions):

```
MQL5/Indicators/AnchoredVWAP/AnchoredVWAP.mq5
docs/anchored-vwap.md        (optional user-facing notes)
```

The `.mq5` file must compile cleanly with MetaEditor (warnings acceptable but
prefer none) and run on a futures chart with real volume.

---

## 11. Acceptance tests (manual, in MT5)

1. Attach to a futures chart. Default anchor → line starts at the first bar of
   today's server day and ends at the live bar.
2. Set the anchor to a mid-session time → line starts at the containing bar.
3. Set the anchor exactly to a bar's open time → line starts exactly there.
4. Set the anchor before the oldest loaded bar → line starts at the first bar.
5. Set the anchor in the future → no line.
6. Switch timeframe up and down repeatedly → anchor timestamp stays the same;
   start bar moves to the containing bar on each timeframe; recomputed values
   are consistent; no stale/leftover segments.
7. Change color, style, width → applied immediately after OK.
8. Leave the chart past midnight with the default anchor → VWAP restarts at the
   new day (documented behaviour).
9. Weekend check → default anchor is Friday 00:00.
10. Instrument with zero-volume bars → line carries forward, no gaps, no
    division-by-zero artefacts.
11. Instrument/symbol with all-zero real volume → no line.
12. Let it run while new bars form → closed bars never change (non-repainting).
13. Add two instances with different anchors → independent lines.

---

## 12. Deferred features (future versions)

- Pick-mode button + chart click to set the anchor; draggable anchor marker.
- Persisting a manually chosen anchor (global variable / chart object).
- Volume-type input with tick-volume auto-fallback.
- Fixed base timeframe (e.g. M1) with aggregation to the chart timeframe, for
  identical values across timeframes.
- Additional presets: Session (true exchange session), Day, Week, Month,
  Quarter, Year.
- Optional value label and alerts.
