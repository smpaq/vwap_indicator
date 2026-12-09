# Anchored VWAP (MetaTrader 5)

A single-line **Volume Weighted Average Price** indicator for MetaTrader 5. The
line starts at a user-chosen anchor time (server time) and runs to the newest
bar, updating live on the forming bar.

It uses **real exchange volume** (`volume[]` from `OnCalculate`, i.e.
`MqlRates.real_volume`), not tick volume. That means it is intended for
**futures / exchange-traded symbols** that report real volume. On symbols whose
real volume is always zero, no line is drawn.

Source: [`AnchoredVWAP.mq5`](AnchoredVWAP.mq5) — self-contained, no includes, no
DLLs, no data files.

---

## Installation

1. In MetaTrader 5: **File → Open Data Folder**. This opens the terminal data
   folder (the one that contains `MQL5/`).
2. Copy (or symlink) `AnchoredVWAP.mq5` into
   `<MT5 data folder>/MQL5/Indicators/`:

   ```sh
   # Linux/Wine example — adjust the data folder path to yours
   ln -s /path/to/vwap_indicator/AnchoredVWAP.mq5 \
     "$HOME/.wine/drive_c/Program Files/<Broker> MT5/MQL5/Indicators/AnchoredVWAP.mq5"
   ```

   (Symlinks are fine, but MetaEditor then recompiles from the linked location;
   a copy is the least surprising option.)
3. Open **MetaEditor** (F4 in MT5), open `Indicators/AnchoredVWAP.mq5` in the
   Navigator, and press **Compile** (F7). The `.ex5` is written next to the
   source, inside the data folder.
4. Back in MT5, the indicator appears in **Navigator → Indicators** (refresh
   with right-click → Refresh if needed). Drag it onto a futures chart, or
   double-click it.

Compiled `.ex5` and `.log` files are build artifacts and are deliberately not
kept in this repository; build them in your own MT5 data folder.

---

## Inputs

| Input | Type | Default | Meaning |
|---|---|---|---|
| `InpAnchorTime` | `datetime` | `0` | Anchor time in **server time**. `0` means "00:00:00 of the day containing the newest chart bar". Any non-zero value is used literally. |
| `InpColor` | `color` | `clrDodgerBlue` | Line color. |
| `InpStyle` | `ENUM_LINE_STYLE` | `STYLE_SOLID` | Line style. |
| `InpWidth` | `int` | `1` | Line width; clamped at runtime to `1..5`. |

> **Why does the dialog show `1970.01.01 00:00:00` for the anchor?**
> MT5 renders a `datetime` input of `0` as the Unix epoch. That value is the
> sentinel for "start of the latest bar's day"; the epoch date itself is never
> used as a real anchor. Pick any real date/time to anchor explicitly.

Editing any input re-initialises the indicator and triggers a full
recalculation — this is normal MT5 behaviour.

---

## Behaviour

Anchor resolution (all times are server time):

1. The reference bar is the **newest bar on the chart** (`time[rates_total-1]`),
   not the wall clock. On weekends/holidays the anchor therefore refers to the
   last trading day, not to "today" on the calendar.
2. `InpAnchorTime == 0` → the anchor is `00:00:00` of the server day that
   contains that newest bar.
3. Otherwise the given timestamp is used as-is.
4. The **anchor bar** is the bar that *contains* the anchor time — the last bar
   whose open time is `<=` the anchor. That bar is included **in full**, even
   when the anchor falls in the middle of it (e.g. anchor 09:35 on an H1 chart
   starts the line at the 09:00 bar).
5. If the anchor is older than the loaded history, the first available bar is
   used.
6. If the anchor is in the future (at or after the end of the forming bar),
   nothing is plotted.

Calculation, from the anchor bar to the newest bar:

```
TP   = (High + Low + Close) / 3
V    = real volume
sumPV += TP * V
sumV  += V
VWAP  = sumV > 0 ? sumPV / sumV : EMPTY_VALUE
```

- Bars before the anchor are not drawn.
- Zero-volume bars add `0` to both sums, so the line simply carries the
  previous value forward (no gaps, no division by zero).
- The line only appears once cumulative volume is positive.
- The forming bar is included and recomputed on every tick.

### Non-repainting

Closed bars never change: their values are accumulated exactly once and are
never recomputed. Only the forming bar moves between ticks, and the bar that
just closed is finalised once when the next bar appears.

### Caveats

- **The default anchor (`0`) rolls to the new day.** If the terminal is left
  open past midnight (server time), the anchor becomes the new day's 00:00 and
  the VWAP restarts from there. This is intended, documented behaviour. Use a
  fixed `InpAnchorTime` if you want a stable anchor across days.
- **Real volume is required.** On symbols/servers without real volume (many
  FX symbols, tick-only feeds) the line will be absent. This is by design for
  stage one; there is no tick-volume fallback.
- Changing the chart timeframe preserves the anchor *timestamp* and re-resolves
  the containing bar on the new timeframe; the line is rebuilt and will not
  show stale segments. Because the bar boundaries differ, values can differ
  slightly between timeframes — that is expected.
- The anchor time is not persisted across reattaches/restarts: with the default
  `0` it re-resolves to the current (latest-bar) day each time.
- Multiple instances on the same chart are independent; each keeps its own
  inputs and values.
- Despite its name, no in-chart anchor picking or draggable marker exists in
  this version.

---

## Building from source (headless, optional)

MetaEditor can compile without the GUI. The wine process may exit non-zero even
on success — judge by the generated log's final `Result:` line and the `.ex5`:

```sh
B="/path/to/MT5/data/folder"   # contains MQL5/
cp AnchoredVWAP.mq5 "$B/MQL5/Indicators/"
WINEDEBUG=-all wine "$B/MetaEditor64.exe" \
  /compile:AnchoredVWAP.mq5 /log:AnchoredVWAP.log
```

Run it with the working directory set to `$B/MQL5/Indicators/` (relative paths
are the most robust). Inspect the log with
`iconv -f UTF-16LE -t UTF-8 AnchoredVWAP.log`.

The indicator compiles with **0 errors, 0 warnings**.

---

## Notes on testing

The behavioural acceptance tests (anchor on/off bar open, future anchor,
timeframe switching, live non-repainting, midnight rollover, etc.) are manual
checks that require the MT5 GUI and a live futures chart with real volume; they
cannot be exercised headlessly. Compilation is verified headlessly.
