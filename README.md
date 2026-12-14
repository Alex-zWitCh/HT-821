# PIC12F508: two LEDs, soft PWM, click / double-click / hold

Firmware: `build/firmware.hex` (327 / 512 program words, 20 GPR).
Toolchain: `gpasm` 1.5.2, simulated with `gpsim` 0.32.1.

## Pin map

| Pin | Dir | Function |
|-----|-----|----------|
| GP0 | out | LED2 power (1 = on), software PWM |
| GP1 | out | status-LED transistor (1 = on) |
| GP2 | in  | button for LED2 (active low) |
| GP3 | in  | button for LED1 (active low, input-only pin) |
| GP4 | out | unused, driven low |
| GP5 | out | LED1 low-side N-MOSFET (1 = on), software PWM |

GPR map: DUTY1=0x07, DUTY2=0x08, C1=0x09, C2=0x0A, T=0x0B, FRAME=0x0C,
MODE=0x0D, TMP=0x0E, RAW1=0x0F, RAW2=0x10, S1=0x11, DB1=0x12, AGE1=0x13,
FL1=0x14, ST1=0x15, S2=0x16, DB2=0x17, AGE2=0x18, FL2=0x19, ST2=0x1A.

## Behaviour

Duty is stored as 0..128: `0` = off, `128` = constant on (true 100%),
`64` = 50%.

Per channel (button / LED pair), in normal mode:

- Single click toggles: off -> 50%, on -> off. A single click is resolved
  after a ~300 ms double-click window.
- Double click within the window -> 100% (constant high).
- Press and hold (>= ~500 ms):
  - if this channel is on -> set 2% and step every ~800 ms through six
    levels: 3, 28, 53, 78, 103, 128 of 128 (about 2.3, 21.9, 41.4, 60.9,
    80.5, 100 %);
  - if both channels are off -> enter GP1 status mode (GP1 high);
  - if the other channel is on and this one is off -> ignored.

GP1 status mode:

- Any short press on either button turns GP1 off and returns to all-off.
- Holds are ignored.
- Entering GP1 cancels pending clicks on both buttons.

Debounce requires 4 consecutive identical ticks (~15.6 ms). Timing is derived
from software PWM frames (tick = 2 frames), no interrupts and no TMR0 use.

## PWM frequency

Frame = 128 software ticks, measured 1931 instruction cycles at 4 MHz
(about 518 Hz). Including the housekeeping gaps, the measured GP5/GP0 period
is about 1945 cycles (about 514 Hz). At the minimum level (3/128) the pin is
high for 42 cycles per period at about 513 Hz, so flicker is not visible.
100% keeps the pin continuously high (no transitions).

## Build

```sh
make build
# or: gpasm -p12f508 -o build/firmware.hex src/main.asm
```

Produces `build/firmware.hex`, `firmware.lst`, `firmware.cod`.
Config word = 0x0FEA (`_IntRC_OSC & _WDT_OFF & _MCLRE_OFF & _CP_OFF`),
factory calibration word 0x1FF is not written.

## Simulation / regression

```sh
make test
```

`tests/regression.py` drives GP2/GP3 with gpsim stimuli and checks DUTY/MODE
registers and the GP1/GP5/GP0 pins. All 27 checks pass:

- single click -> 50%, repeat -> off;
- double click -> 100% (pin stays high);
- hold -> 2% then +25 every exactly 800 ms up to 100%;
- hold from all-off enters GP1; release of that hold ignored; hold in GP1
  ignored; short click exits GP1 (tested on both buttons);
- hold of the off-channel while the other is on is ignored;
- LED2 follows the same click/hold/step path;
- PWM: 50% high 957 cycles / period ~1945 cycles (~514 Hz),
  2% high 42 cycles (~512.7 Hz), off stays low.

## Assumptions / notes

- Buttons are wired active-low (to GND). GP3 uses the internal weak pull-up
  enabled by `OPTION=0x87`. GP2 has no internal pull-up on PIC12F508, so an
  external pull-up to VDD is required; without it the pin floats and the
  firmware may treat button 2 as held at power-up.
- A short press action is delayed by the ~300 ms double-click window.
- "Off mode" for GP1 entry is interpreted as both channels off.
- Simulation verifies logic and instruction-cycle timing only; it does not
  prove electrical properties, real oscillator accuracy, or debounce with a
  physical switch.
