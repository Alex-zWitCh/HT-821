# PIC12F508: two LEDs, software PWM, click / double-click / long press

One source file (`src/main.asm`) builds two firmware variants selected with
`gpasm -D` compile-time options:

| Variant | Options | Purpose |
|---------|---------|---------|
| BASE  | none | Original behaviour, no sleep, stepping enabled |
| SLEEP | `-DOPT_SWAP=1 -DOPT_SLEEP=1 -DOPT_NOSTEP=1 -DOPT_HOLD800=1` | GP1/GP2 swapped, SLEEP in the off state, fixed 3% on long press |

Toolchain: `gpasm` 1.5.2, `gpsim` 0.32.1. Firmware sizes: BASE 327 words,
SLEEP 350 words (of 512). GPR: 0x07..0x1A.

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

SLEEP (GP1 and GP2 swapped):

| Pin | Dir | Function |
|-----|-----|----------|
| GP0 | out | LED2 power (1 = on), PWM |
| GP1 | in  | button 2 -> LED2 (active low, internal pull-up, wake) |
| GP2 | out | red LED transistor |
| GP3 | in  | button 1 -> LED1 (active low, internal pull-up, wake) |
| GP4 | out | unused, low |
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
  - SLEEP (800 ms): if the channel is on -> set a fixed `LEVEL3 = 4/128`
    (~3.1%) once. Stepping is disabled (`OPT_NOSTEP`): F_STEP is never set, so
    the stepping code is still assembled but unreachable.
  - If both channels are off -> long press enters red-light mode (red LED on).
  - If the other channel is on but this one is off -> hold is ignored.

Red-light mode: any short press on either button turns the red LED off and
returns to the all-off state; holds are ignored.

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

## PWM

Frame = 128 software ticks, measured 1931 instruction cycles at 4 MHz
(~518 Hz). With the housekeeping gaps the measured period is ~1945 cycles
(~514 Hz). At the smallest level the pin is high for ~42 cycles per period
(~512 Hz), so no visible flicker. 100% is continuous high (no transitions).

## Build

```sh
make build          # build/base.hex and build/sleep.hex (+ .lst/.cod)
# or explicitly:
gpasm -p12f508 -o build/base.hex src/main.asm
gpasm -p12f508 -DOPT_SWAP=1 -DOPT_SLEEP=1 -DOPT_NOSTEP=1 -DOPT_HOLD800=1 \
      -o build/sleep.hex src/main.asm
```

Config word = 0x0FEA (`_IntRC_OSC & _WDT_OFF & _MCLRE_OFF & _CP_OFF`); factory
calibration word 0x1FF is never written.

## Tests

```sh
make test           # base + sleep regression in gpsim
```

- `tests/regression.py` (BASE): 27 checks, all pass.
- `tests/regression_sleep.py` (SLEEP): sleep entry, wake by GP3 and GP1,
  short click -> 50%, 800 ms hold -> fixed 3% with no stepping, red-light mode on
  GP2, red-light-mode exit, and 50% PWM after a wake reset. All pass.

## Commit-tagged release binaries

After committing, build artifacts whose names contain the commit hash:

```sh
make release
# -> build/firmware-base-<sha>.hex, build/firmware-sleep-<sha>.hex
```

`build/` is ignored by git; the binaries are kept on disk named by commit.

## Assumptions / notes

- Buttons are active-low to GND. In SLEEP both use internal pull-ups; in BASE
  GP2 needs an external pull-up because PIC12F508 has no internal pull-up on
  GP2.
- A single-click action is delayed by the ~300 ms double-click window.
- `OPTION=0x87` (BASE) / `0x07` (SLEEP): GPWU enables wake-on-change only in
  SLEEP; GPPU=0 enables the GP0/GP1/GP3 weak pull-ups in both.
- Simulation verifies logic and instruction-cycle timing, not electrical
  behaviour, oscillator accuracy, or real switch bounce.
