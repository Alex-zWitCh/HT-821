# PIC12F508: two LEDs, software PWM, click / double-click / long press

One source file (`src/main.asm`) builds four firmware variants selected with
`gpasm -D` compile-time options:

| Variant | Options | Purpose |
|---------|---------|---------|
| BASE  | none | Original behaviour, no sleep, stepping enabled |
| SLEEP | `-DOPT_SWAP=1 -DOPT_SLEEP=1 -DOPT_NOSTEP=1 -DOPT_HOLD800=1` | GP1/GP2 swapped, SLEEP in the off state, fixed 2% on long press |
| AUTO  | SLEEP options + `-DOPT_TIMEOUT=1` | SLEEP plus automatic timeouts (1 h / 2 h / 20 h) |
| LOWBAT | AUTO options + `-DOPT_LOWBAT=1` | AUTO plus GP4 supply sense; low battery forces 2% and red off |

Toolchain: `gpasm` 1.5.2, `gpsim` 0.32.1. Firmware sizes: BASE 327, SLEEP 350,
AUTO 433, LOWBAT 483 words (of 512). GPR: 0x07..0x1A (BASE/SLEEP); AUTO/LOWBAT
also use 0x1B..0x1E for the timer; LOWBAT uses 0x1F for the low-battery latch.

## Pin maps

BASE:

| Pin | Dir | Function |
|-----|-----|----------|
| GP0 | out | LED2 power (1 = on), PWM |
| GP1 | out | red LED transistor |
| GP2 | in  | button 2 -> LED2 (active low) |
| GP3 | in  | button 1 -> LED1 (active low, input-only pin) |
| GP4 | out | unused, low |
| GP5 | out | LED1 low-side N-MOSFET, PWM |

SLEEP / AUTO / LOWBAT (GP1 and GP2 swapped):

| Pin | Dir | Function |
|-----|-----|----------|
| GP0 | out | LED2 power (1 = on), PWM |
| GP1 | in  | button 2 -> LED2 (active low, internal pull-up, wake) |
| GP2 | out | red LED transistor |
| GP3 | in  | button 1 -> LED1 (active low, internal pull-up, wake) |
| GP4 | out | unused, low; LOWBAT: input from the passive supply divider (1 = supply above ~3.2 V) |
| GP5 | out | LED1 low-side N-MOSFET, PWM |

The swap moves button 2 from GP2 (no internal pull-up, no wake) to GP1 and
moves the red LED to GP2. Both buttons then use the internal weak pull-ups
enabled by `OPTION` and both pins (GP1, GP3) support wake-up on pin change.

## Behaviour

Duty is 0..128: `0` = off, `128` = constant on (true 100%), `64` = 50%.

Per channel (button / LED pair), normal mode:

- Single click toggles: off -> 50%, on -> off (resolved after a ~300 ms
  double-click window).
- Double click -> 100%.
- Long press:
  - BASE (500 ms): if the channel is on -> start at ~2% and step through six
    levels 3, 28, 53, 78, 103, 128 (~2, 22, 41, 61, 80, 100 %) every ~800 ms.
  - SLEEP/AUTO/LOWBAT (800 ms): if the channel is on -> set a fixed
    `LEVEL_MIN = 3/128` (~2.3%) once. Stepping is disabled (`OPT_NOSTEP`).
    SLEEP keeps the stepping code assembled but unreachable; AUTO/LOWBAT
    omit it to save flash.
  - If both channels are off -> long press enters red-light mode (red LED on).
  - If the other channel is on but this one is off -> hold is ignored.

Red-light mode: any short press on either button turns the red LED off and
returns to the all-off state; holds are ignored.

### Click timing (current logic)

- A short click is not applied at release; it is committed after the
  double-click window (~300 ms).
- A second press accepted inside that window is a double click -> 100%.
- Therefore, from 100 %, two quick single presses look like "nothing
  happened" (the pair is a double click and stays at 100 %). The first click
  of a later single press resolves to off after the window, and the next
  click from all-off yields 50 %.
- A prompt single-click response would require a logic change (e.g. apply
  the single action immediately, and let a second click within the window
  override it to 100 %); that is a behaviour change and is not done yet.

## SLEEP variant: sleep and wake

When the device is truly off (normal mode, both duties 0, no click waiting,
and both buttons released both at the raw pin and in the debounced state) the
firmware executes `SLEEP`.

On PIC12F508 a pin change on GP0/GP1/GP3 while sleeping produces a **wake-up
reset** (GPWUF=1, DS41236E sleep section), not a continuation. The firmware
therefore restarts from address 0, re-reads the still-held button and acts.
The sleep guard also checks the debounced button state so that the device does
not fall asleep in the short window between a physical release and the
debounced release edge (otherwise a short click could be lost).

Wake was verified in gpsim for both buttons: GP3 (button 1) and GP1 (button 2).

## AUTO variant: automatic timeouts

AUTO is SLEEP plus a long-term timer. Each channel has its own timer; a change
of that channel's mode restarts its timer.

| State | Timeout | Action |
|-------|---------|--------|
| LED at 100% | 60 min | drop to 2% (and start the 2% / 20 h timer) |
| LED at 50%  | 120 min | drop to 2% (and start the 2% / 20 h timer) |
| LED at 2%   | 1200 min (20 h) | turn off; SLEEP when all off |
| red-light   | 1200 min (20 h) | turn off; SLEEP when all off |

Implementation details:

- Timebase: one control tick is ~3.91 ms; 256 ticks are treated as 1 s
  (256 x 3.907 ms = 1.0002 s). Time is counted in 5-minute units:
  `MIN5` (0..4 minutes) and `UNIT1`/`UNIT2` (0..240 units = 0..20 h).
- Thresholds are 12 units (1 h), 24 units (2 h) and 240 units (20 h), so the
  checks are single-byte compares once per 5-minute unit.
- `UNIT1` is shared with the red-light timer because red-light mode only
  exists when both LED channels are off.
- Accuracy: the internal RC oscillator is factory-trimmed to about ±1%, and
  temperature/voltage add drift; hours are approximate. 5-minute granularity
  is sufficient for the 1 h / 2 h / 20 h thresholds.
- `-DOPT_TIMER_TEST=1` builds a gpsim-only fast timebase (one tick == one
  "second", `SEC_MAX=2`, `MIN_MAX=5`); thresholds are unchanged, so an hour
  runs in about 0.5 s and 20 h in about 9.4 s of simulated time. The shipped
  binary uses `SEC_MAX=60`, `MIN_MAX=5`.

## LOWBAT variant: supply sense on GP4

LOWBAT is AUTO plus a low-battery guard using the only free pin, GP4 (input).

- The external network must present a digital level: **GP4 = 1 means the
  supply is above the ~3.2 V threshold, GP4 = 0 means low battery** (see
  `docs/power_sense.md` for the passive Zener/diode divider and values).
- GP4 is sampled once per second. Three equal samples are required to latch
  low battery, so PWM edges and short glitches do not trip it.
- Once latched:
  - every LED duty is clamped to 2% (`LEVEL_MIN`) in the same tick, including
    channels already at 50% or 100%;
  - new single/double clicks therefore give 2% (the stored duty is clamped,
    so the state and the timers agree);
  - red-light mode is disabled and, if it was already on, the red LED is
    turned off (no red PWM is used);
  - the 20 h / 1 h / 2 h timers keep working on the clamped state.
- The latch clears only on reset, i.e. after the device has gone off/SLEEP
  and is woken again. This avoids oscillation when a lightly loaded Li cell
  rebounds above the threshold.
- `GP4` becomes an input in LOWBAT: `TRIS = 0x1A` (GP1, GP3, GP4 in).

## PWM

Frame = 128 software ticks, measured 1931 instruction cycles at 4 MHz
(~518 Hz). With the housekeeping gaps the measured period is ~1945 cycles
(~514 Hz). At the smallest level the pin is high for ~42 cycles per period
(~512 Hz), so no visible flicker. 100% is continuous high (no transitions).

## Build

```sh
make build          # base, sleep, auto, lowbat (+ .lst/.cod)
# or explicitly:
gpasm -p12f508 -o build/base.hex src/main.asm
gpasm -p12f508 -DOPT_SWAP=1 -DOPT_SLEEP=1 -DOPT_NOSTEP=1 -DOPT_HOLD800=1 \
      -o build/sleep.hex src/main.asm
gpasm -p12f508 -DOPT_SWAP=1 -DOPT_SLEEP=1 -DOPT_NOSTEP=1 -DOPT_HOLD800=1 \
      -DOPT_TIMEOUT=1 -o build/auto.hex src/main.asm
gpasm -p12f508 -DOPT_SWAP=1 -DOPT_SLEEP=1 -DOPT_NOSTEP=1 -DOPT_HOLD800=1 \
      -DOPT_TIMEOUT=1 -DOPT_LOWBAT=1 -o build/lowbat.hex src/main.asm
```

Config word = 0x0FEA (`_IntRC_OSC & _WDT_OFF & _MCLRE_OFF & _CP_OFF`); factory
calibration word 0x1FF is never written.

## Tests

```sh
make test           # base + sleep + auto + lowbat regression in gpsim
```

- `tests/regression.py` (BASE): 27 checks, all pass.
- `tests/regression_sleep.py` (SLEEP): sleep entry, wake by GP3 and GP1,
  short click -> 50%, 800 ms hold -> fixed 2% with no stepping, red-light mode on
  GP2, red-light-mode exit, and 50% PWM after a wake reset. All pass.
- `tests/regression_auto.py` (AUTO, fast timebase build): sleep entry,
  100% -> 2% after 1 h, 50% -> 2% after 2 h, 2% -> off after 20 h,
  red-light -> off after 20 h, and timer re-arm when the mode changes.
  All pass.
- `tests/regression_lowbat.py` (LOWBAT, fast timebase + GP4 stimulus):
  high GP4 keeps normal 100%; low GP4 makes single/double clicks give 2%;
  an active 100% is clamped when GP4 goes low; red-light is disabled at low
  battery and turned off if already on; clamped 2% still sleeps after 20 h.
  All pass.

## Commit-tagged release binaries

After committing, build artifacts whose names contain the commit hash:

```sh
make release
# -> build/firmware-base-<sha>.hex
#    build/firmware-sleep-<sha>.hex
#    build/firmware-auto-<sha>.hex
#    build/firmware-lowbat-<sha>.hex
```

`build/` is ignored by git; the binaries are kept on disk named by commit.

## Assumptions / notes

- Buttons are active-low to GND. In SLEEP/AUTO/LOWBAT both use internal
  pull-ups; in BASE GP2 needs an external pull-up because PIC12F508 has no
  internal pull-up on GP2.
- A single-click action is delayed by the ~300 ms double-click window.
- `OPTION=0x87` (BASE) / `0x07` (SLEEP/AUTO/LOWBAT): GPWU enables
  wake-on-change only in SLEEP/AUTO/LOWBAT; GPPU=0 enables the GP0/GP1/GP3
  weak pull-ups in all variants.
- AUTO/LOWBAT use all 25 GPR bytes (timer 0x1B..0x1E; LOWBAT latch 0x1F).
- LOWBAT expects a digital level on GP4: 1 = supply above ~3.2 V, 0 = low.
  The passive divider design and values are in `docs/power_sense.md`. The
  sensing network draws current continuously, including in SLEEP.
- The AUTO hour counters are only as accurate as the internal RC oscillator;
  gpsim verifies the timeout logic with a compressed timebase, not the real
  long-term clock accuracy.
- Simulation verifies logic and instruction-cycle timing, not electrical
  behaviour, oscillator accuracy, or real switch bounce.
