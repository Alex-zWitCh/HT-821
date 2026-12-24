; ==========================================================================
; PIC12F508 - two LEDs, software PWM, click / double-click / long-press.
;
; One source builds four variants with gpasm -D options:
;
;   BASE  (no -D): GP1 = red LED, GP2 = button 2, no sleep, stepping on.
;   SLEEP (-DOPT_SWAP -DOPT_SLEEP -DOPT_NOSTEP -DOPT_HOLD800):
;         GP1/GP2 swapped (GP1 = button 2, GP2 = red LED) so both buttons
;         have internal pull-ups and wake-on-change (GP0/GP1/GP3). SLEEP in
;         the all-off state; a pin change is a wake-up RESET (GPWUF). Long
;         press on an ON channel sets a fixed ~2% level; the stepping code
;         is still assembled but unreachable.
;   AUTO  (SLEEP + -DOPT_TIMEOUT=1): automatic timeouts in 5-minute units:
;         100% -> 2% after 1 h, 50% -> 2% after 2 h, 2% and red-light ->
;         off/SLEEP after 20 h. A mode change restarts that channel's timer.
;   LOWBAT (AUTO + -DOPT_LOWBAT=1): samples the GP4 supply sense once per
;         second. Three equal seconds latch low battery; then every duty is
;         clamped to 2% and the red LED is turned off. The latch clears only
;         on reset (i.e. after off/SLEEP and a wake reset).
;
; Pin usage (BASE / SLEEP / AUTO / LOWBAT):
;   GP5 out : LED1 low-side N-MOSFET (1 = on), software PWM
;   GP0 out : LED2 power            (1 = on), software PWM
;   GP1 out : red LED             / button 2 (active low)
;   GP2 in  : button 2 (active low)  / red LED
;   GP3 in  : button 1 for LED1 (active low, input-only pin)
;   GP4 out : unused, driven low  /  LOWBAT: input from the passive supply
;             divider (TTL input; 1 = supply above ~3.2 V)
;
; Duty values are 0..128: 0 = off, 128 = constant on (true 100%), 64 = 50%.
; ==========================================================================

        #include <p12f508.inc>
        __CONFIG _IntRC_OSC & _WDT_OFF & _MCLRE_OFF & _CP_OFF

; ---- compile-time variant options ---------------------------------------
; These IFDEF blocks translate the presence of a -D macro into an internal
; numeric symbol. Using a *different* symbol name (not OPT_xxx) avoids the
; gpasm restriction on redefining a -D macro inside a conditional block.
        IFDEF OPT_SWAP
SWAP    equ 1
        ELSE
SWAP    equ 0
        ENDIF

        IFDEF OPT_SLEEP
SLEEPMODE equ 1
        ELSE
SLEEPMODE equ 0
        ENDIF

        IFDEF OPT_NOSTEP
NOSTEP  equ 1
        ELSE
NOSTEP  equ 0
        ENDIF

        IFDEF OPT_HOLD800
HOLD800 equ 1
        ELSE
HOLD800 equ 0
        ENDIF

        IFDEF OPT_TIMEOUT
TIMEOUTMODE equ 1
        ELSE
TIMEOUTMODE equ 0
        ENDIF

; OPT_TIMER_TEST is only for gpsim: it scales the timebase so hours of
; firmware time elapse in about a second (see the timer block).
        IFDEF OPT_TIMER_TEST
TIMERTEST equ 1
        ELSE
TIMERTEST equ 0
        ENDIF

; OPT_LOWBAT: sample GP4 (supply sense) and, once low battery is latched,
; force the LED channels to 2% and disable the red LED.
        IFDEF OPT_LOWBAT
LOWBAT_MODE equ 1
        ELSE
LOWBAT_MODE equ 0
        ENDIF

; ---- pin bit assignment (depends on the SWAP option) --------------------
RED_BIT equ 1 + SWAP          ; red LED: GP1 (BASE) or GP2 (SLEEP)
BTN1_BIT   equ 3                 ; LED1 button: GP3, always input-only
BTN2_BIT   equ 2 - SWAP          ; LED2 button: GP2 (BASE) or GP1 (SLEEP)

; ---- init constants derived from the options ---------------------------
; TRIS inputs are the two buttons (and GP4 in LOWBAT); GP4 and all LED/red-LED
; pins are outputs otherwise.
TRIS_VAL   equ 0x0C - 0x02*SWAP + 0x10*LOWBAT_MODE ; 0x0C/0x0A/0x1A
; OPTION: bit7 GPWU (0 = wake on change enabled), bit6 GPPU (0 = pull-ups
; on GP0/GP1/GP3), T0CS=0, PSA=0, prescaler 1:256. TMR0 is unused.
OPTION_VAL equ 0x87 - 0x80*SLEEPMODE ; 0x87 (BASE) or 0x07 (SLEEP)

; ---- GPR map (0x07..0x1A, all inside the 0x07..0x1F GPR window) ---------
DUTY1   equ 0x07
DUTY2   equ 0x08
C1      equ 0x09
C2      equ 0x0A
T       equ 0x0B
FRAME   equ 0x0C
REDMODE equ 0x0D
TMP     equ 0x0E
RAW1    equ 0x0F
RAW2    equ 0x10
S1      equ 0x11
DB1     equ 0x12
AGE1    equ 0x13
FL1     equ 0x14
ST1     equ 0x15
S2      equ 0x16
DB2     equ 0x17
AGE2    equ 0x18
FL2     equ 0x19
ST2     equ 0x1A

; ---- AUTO/LOWBAT long-term timer storage (only when TIMEOUTMODE) -------
; TICKDIV reuses the otherwise unused TMP byte.  SEC counts 0..SEC_MAX,
; MIN5 counts 0..MIN_MAX minutes, UNIT1/UNIT2 count 5-minute units (0..240).
; UNIT1 doubles as the red-light 20 h timer: red-light only exists with both
; LED duties 0.  LOWBAT uses byte 0x1F for its latch/debounce counter.
        IF TIMEOUTMODE
TICKDIV equ TMP
SEC     equ 0x1B
MIN5    equ 0x1C
UNIT1   equ 0x1D
UNIT2   equ 0x1E
        ENDIF
        IF LOWBAT_MODE
LB      equ 0x1F      ; bit7 = low battery latched, bits0-2 = debounce count
        ENDIF

; ---- per-button flag bits ----------------------------------------------
F_HOLD  equ 0        ; long-press action already executed for this press
F_STEP  equ 1        ; stepping active (never set when NOSTEP=1)
F_PEND  equ 2        ; short click waiting for the double-click window
F_SEC   equ 3        ; current press is a candidate second click

; ---- levels ------------------------------------------------------------
FULL    equ 0x80     ; 128/128 = constant on (true 100%)
HALF    equ 0x40     ; 64/128 = 50%
LEVEL_MIN equ 0x03   ; 3/128 ~= 2.3% (~2% minimum: SLEEP/AUTO/LOWBAT)
STEP0   equ 0x03     ; 3/128 ~= 2.3% (BASE stepping start, ~2%)
STEPINC equ 0x19     ; +25 per step -> 3,28,53,78,103,128 in 6 levels

; ---- timing (one tick = TICKFR PWM frames; measured 1 tick ~3.9 ms) ----
TICKFR  equ 0x02
DEB_N   equ 0x04     ; 4 ticks ~15.6 ms debounce
HOLD_T  equ 0x80 + 0x4D*HOLD800 ; 500 ms (BASE) or ~800 ms (SLEEP)
STEP_T  equ 0xCD     ; ~800 ms per stepping level (used only when stepping on)
DBL_T   equ 0x4D     ; ~300 ms double-click window

; ---- AUTO/LOWBAT timeout constants (5-minute units) --------------------
; Normal: 256 ticks (~1 s) -> SEC_MAX=60 s -> MIN_MAX=5 min -> one unit.
; Test:   one tick == one "second", SEC_MAX=2, MIN_MAX=2 -> unit every
;         4 ticks; thresholds U_100/U_50/U_20H stay the same.
        IF TIMEOUTMODE
        IF TIMERTEST
SEC_MAX equ 0x02
MIN_MAX equ 0x05
        ELSE
SEC_MAX equ 0x3C     ; 60 s per minute
MIN_MAX equ 0x05     ; 5 minutes per unit
        ENDIF
U_100   equ 0x0C     ; 12 units  x 5 min = 60 min  -> 100% drops to 2%
U_50    equ 0x18     ; 24 units  x 5 min = 120 min -> 50% drops to 2%
U_20H   equ 0xF0     ; 240 units x 5 min = 1200 min (20 h) -> off/sleep
        ENDIF

        org 0x000
; ------------------------------------------------------------------------
; Reset / wake-up vector. After a power-on or a pin-change wake reset, W
; holds the factory oscillator calibration, so save it first.
; ------------------------------------------------------------------------
        movwf OSCCAL
        movlw OPTION_VAL
        option
        movlw TRIS_VAL
        tris GPIO
        clrf GPIO

; All GPR contents are undefined after reset; initialise every variable.
        clrf DUTY1
        clrf DUTY2
        clrf C1
        clrf C2
        clrf T
        clrf FRAME
        clrf REDMODE
        clrf TMP
        clrf RAW1
        clrf RAW2
        clrf S1
        clrf DB1
        clrf AGE1
        clrf FL1
        clrf ST1
        clrf S2
        clrf DB2
        clrf AGE2
        clrf FL2
        clrf ST2
        IF TIMEOUTMODE
        clrf SEC
        clrf MIN5
        clrf UNIT1
        clrf UNIT2
        ENDIF
        IF LOWBAT_MODE
        clrf LB
        ENDIF

; ==========================================================================
; Software PWM frame.
;
; Each frame is 128 instruction-loop iterations (~1931 cycles -> ~518 Hz).
; For every channel a down-counter is loaded with the duty (0..128) and the
; output is held high while the counter is non-zero:
;   duty=0   -> output stays low the whole frame (off)
;   duty=64  -> high for 64 of 128 ticks (50%)
;   duty=128 -> counter never reaches 0, output stays high (true 100%)
; A small housekeeping gap runs every second frame (tick) and keeps the
; effective PWM period around 1945 cycles (~514 Hz); at the 3/128 level the
; pin is high ~42 cycles per period, still ~513 Hz, so no visible flicker.
; ==========================================================================
frame_start:
        movf DUTY1,w
        movwf C1
        movf DUTY2,w
        movwf C2
        movlw 0x80              ; 128 PWM ticks per frame
        movwf T

pwm_loop:
        ; ---- channel 1: GP5 (LED1 low-side) ----
        movf C1,f               ; sets Z if the counter reached 0
        btfss STATUS,Z
        goto pwm1_hi
        bcf GPIO,5              ; duty exhausted -> output low
        goto pwm1_done
pwm1_hi:
        decf C1,f
        bsf GPIO,5              ; still within duty -> output high
pwm1_done:
        ; ---- channel 2: GP0 (LED2 power) ----
        movf C2,f
        btfss STATUS,Z
        goto pwm2_hi
        bcf GPIO,0
        goto pwm2_done
pwm2_hi:
        decf C2,f
        bsf GPIO,0
pwm2_done:
        decfsz T,f
        goto pwm_loop

; ---- frame complete: divide frames down to the ~3.9 ms control tick ----
        incf FRAME,f
        movf FRAME,w
        xorlw TICKFR
        btfss STATUS,Z
        goto frame_start
        clrf FRAME

; ==========================================================================
; One control tick: debounce and gesture processing for both buttons.
; The two blocks are structurally identical; only the registers, pin bits
; and the "other channel" differ.
; ==========================================================================
tick_entry:
; ---------------- button 1: GP3 -> LED1 ----------------------------------
        ; Raw sample, active low: RAW1 = 1 when the pin is low (pressed).
        clrw
        btfss GPIO,BTN1_BIT
        movlw 1
        movwf RAW1

        ; Debounce: accept a level only after DEB_N equal consecutive samples.
        movf RAW1,w
        subwf S1,w              ; W = S1 - RAW1, Z set when equal
        btfsc STATUS,Z
        goto b1_same
        incf DB1,f
        movlw DEB_N
        subwf DB1,w             ; C=1 when DB1 >= DEB_N
        btfss STATUS,C
        goto b1_state           ; not stable yet
        movf RAW1,w
        movwf S1                ; accept the new stable level
        clrf DB1
        movf S1,w
        btfsc STATUS,Z
        goto b1_rel_edge        ; stable level 0 -> release edge

        ; ---- press edge ----
        clrf AGE1
        bcf FL1,F_HOLD
        btfss FL1,F_PEND        ; was a click waiting for a second?
        goto b1_pe_nopend
        bcf FL1,F_PEND          ; yes: this press may complete a double click
        bsf FL1,F_SEC
        goto b1_state
b1_pe_nopend:
        bcf FL1,F_SEC
        goto b1_state

b1_rel_edge:
        btfss FL1,F_HOLD
        goto b1_re_short        ; short press
        ; Long press released: just clear per-press state (action was done).
        bcf FL1,F_STEP
        bcf FL1,F_HOLD
        bcf FL1,F_SEC
        clrf AGE1
        goto b1_state
b1_re_short:
        btfss FL1,F_SEC
        goto b1_re_first
        ; Second short click inside the window -> double click -> 100%.
        bcf FL1,F_SEC
        bcf FL1,F_STEP
        clrf AGE1
        movlw FULL
        movwf DUTY1
        IF TIMEOUTMODE
        clrf UNIT1
        ENDIF
        goto b1_state
b1_re_first:
        ; First short click. In red-light mode any short press leaves the
        ; red-light mode and returns to the all-off state.
        btfss REDMODE,0
        goto b1_re_normal
        bcf REDMODE,0
        bcf GPIO,RED_BIT
        IF TIMEOUTMODE
        clrf UNIT1
        ENDIF
        bcf FL1,F_PEND
        bcf FL1,F_SEC
        bcf FL2,F_PEND
        bcf FL2,F_SEC
        clrf AGE1
        clrf AGE2
        goto b1_state
b1_re_normal:
        bsf FL1,F_PEND          ; wait DBL_T ticks for a possible second click
        clrf AGE1
        goto b1_state

b1_same:
        clrf DB1

b1_state:
        movf S1,w
        btfsc STATUS,Z
        goto b1_pending         ; released: run pending-click timer

        ; ---- held: age counter and long-press detection ----
        btfsc FL1,F_HOLD
        goto b1_check_step
        incf AGE1,f
        btfsc STATUS,Z
        decf AGE1,f             ; saturate at 255
        movlw HOLD_T
        subwf AGE1,w            ; C=1 when AGE1 >= HOLD_T
        btfss STATUS,C
        goto b1_check_step
        bsf FL1,F_HOLD
        btfsc REDMODE,0            ; long presses ignored in red-light mode
        goto b1_check_step

        movf DUTY1,f
        btfsc STATUS,Z
        goto b1_hold_off        ; channel is OFF -> maybe enter red-light mode
        ; ---- channel is ON: long-press action ----
        IF NOSTEP
        ; SLEEP variant: set a fixed ~2% level once. F_STEP stays clear so
        ; the stepping code below remains assembled but unreachable.
        movlw LEVEL_MIN
        movwf DUTY1
        bcf FL1,F_STEP
        IF TIMEOUTMODE
        clrf UNIT1
        ENDIF
        ELSE
        ; BASE variant: start at ~2% and advance every STEP_T ticks.
        bsf FL1,F_STEP
        clrf ST1
        movlw STEP0
        movwf DUTY1
        ENDIF
        goto b1_check_step
b1_hold_off:
        ; Channel is off. Enter red-light mode only when the OTHER channel is
        ; also off (true all-off state); otherwise the hold is ignored.
        movf DUTY2,f
        btfss STATUS,Z
        goto b1_check_step
        IF LOWBAT_MODE
        btfsc LB,7              ; low battery: red-light disabled
        goto b1_check_step
        ENDIF
        bsf REDMODE,0
        bsf GPIO,RED_BIT
        IF TIMEOUTMODE
        clrf UNIT1
        ENDIF
        ; Entering red-light mode cancels pending clicks and stepping.
        bcf FL1,F_PEND
        bcf FL1,F_SEC
        bcf FL2,F_PEND
        bcf FL2,F_SEC
        bcf FL1,F_STEP
        bcf FL2,F_STEP
        clrf AGE1
        clrf AGE2
        clrf ST1
        clrf ST2
        goto b1_check_step

; --- stepping advance (BASE variant only; dropped in AUTO to save flash) --
b1_check_step:
        IF TIMEOUTMODE
        ; AUTO variant: stepping is disabled here, so do not assemble the
        ; advance code at all; the long press already set the fixed 2% level.
        goto b1_done
        ELSE
        btfss FL1,F_STEP
        goto b1_done
        incf ST1,f
        movlw STEP_T
        subwf ST1,w
        btfss STATUS,C
        goto b1_done
        clrf ST1
        movf DUTY1,w
        xorlw FULL
        btfsc STATUS,Z
        goto b1_done            ; already at 100%
        movlw STEPINC
        addwf DUTY1,f           ; 3,28,53,78,103,128
        goto b1_done
        ENDIF

; --- pending single click: resolve after the double-click window ---------
b1_pending:
        btfss FL1,F_PEND
        goto b1_done
        incf AGE1,f
        btfsc STATUS,Z
        decf AGE1,f
        movlw DBL_T
        subwf AGE1,w
        btfss STATUS,C
        goto b1_done
        bcf FL1,F_PEND
        clrf AGE1
        btfss REDMODE,0
        goto b1_single
        ; Safety: resolving a click while in red-light mode leaves red-light mode.
        bcf REDMODE,0
        bcf GPIO,RED_BIT
        IF TIMEOUTMODE
        clrf UNIT1
        ENDIF
        goto b1_done
b1_single:
        ; Single click toggles the channel: off -> 50%, on -> off.
        movf DUTY1,f
        btfsc STATUS,Z
        goto b1_single_on
        clrf DUTY1
        bcf GPIO,5              ; force LED1 off now (100% leaves pin high)
        bcf FL1,F_STEP
        IF TIMEOUTMODE
        clrf UNIT1
        ENDIF
        goto b1_done
b1_single_on:
        movlw HALF
        movwf DUTY1
        IF TIMEOUTMODE
        clrf UNIT1
        ENDIF
b1_done:

; ---------------- button 2: GP2 (BASE) or GP1 (SLEEP) -> LED2 -----------
        clrw
        btfss GPIO,BTN2_BIT
        movlw 1
        movwf RAW2

        movf RAW2,w
        subwf S2,w
        btfsc STATUS,Z
        goto b2_same
        incf DB2,f
        movlw DEB_N
        subwf DB2,w
        btfss STATUS,C
        goto b2_state
        movf RAW2,w
        movwf S2
        clrf DB2
        movf S2,w
        btfsc STATUS,Z
        goto b2_rel_edge

        clrf AGE2
        bcf FL2,F_HOLD
        btfss FL2,F_PEND
        goto b2_pe_nopend
        bcf FL2,F_PEND
        bsf FL2,F_SEC
        goto b2_state
b2_pe_nopend:
        bcf FL2,F_SEC
        goto b2_state

b2_rel_edge:
        btfss FL2,F_HOLD
        goto b2_re_short
        bcf FL2,F_STEP
        bcf FL2,F_HOLD
        bcf FL2,F_SEC
        clrf AGE2
        goto b2_state
b2_re_short:
        btfss FL2,F_SEC
        goto b2_re_first
        bcf FL2,F_SEC
        bcf FL2,F_STEP
        clrf AGE2
        movlw FULL
        movwf DUTY2
        IF TIMEOUTMODE
        clrf UNIT2
        ENDIF
        goto b2_state
b2_re_first:
        btfss REDMODE,0
        goto b2_re_normal
        bcf REDMODE,0
        bcf GPIO,RED_BIT
        IF TIMEOUTMODE
        clrf UNIT1
        ENDIF
        bcf FL1,F_PEND
        bcf FL1,F_SEC
        bcf FL2,F_PEND
        bcf FL2,F_SEC
        clrf AGE1
        clrf AGE2
        goto b2_state
b2_re_normal:
        bsf FL2,F_PEND
        clrf AGE2
        goto b2_state

b2_same:
        clrf DB2

b2_state:
        movf S2,w
        btfsc STATUS,Z
        goto b2_pending

        btfsc FL2,F_HOLD
        goto b2_check_step
        incf AGE2,f
        btfsc STATUS,Z
        decf AGE2,f
        movlw HOLD_T
        subwf AGE2,w
        btfss STATUS,C
        goto b2_check_step
        bsf FL2,F_HOLD
        btfsc REDMODE,0
        goto b2_check_step

        movf DUTY2,f
        btfsc STATUS,Z
        goto b2_hold_off
        IF NOSTEP
        movlw LEVEL_MIN
        movwf DUTY2
        bcf FL2,F_STEP
        IF TIMEOUTMODE
        clrf UNIT2
        ENDIF
        ELSE
        bsf FL2,F_STEP
        clrf ST2
        movlw STEP0
        movwf DUTY2
        ENDIF
        goto b2_check_step
b2_hold_off:
        movf DUTY1,f
        btfss STATUS,Z
        goto b2_check_step
        IF LOWBAT_MODE
        btfsc LB,7              ; low battery: red-light disabled
        goto b2_check_step
        ENDIF
        bsf REDMODE,0
        bsf GPIO,RED_BIT
        IF TIMEOUTMODE
        clrf UNIT1
        ENDIF
        bcf FL1,F_PEND
        bcf FL1,F_SEC
        bcf FL2,F_PEND
        bcf FL2,F_SEC
        bcf FL1,F_STEP
        bcf FL2,F_STEP
        clrf AGE1
        clrf AGE2
        clrf ST1
        clrf ST2
        goto b2_check_step

b2_check_step:
        IF TIMEOUTMODE
        goto b2_done
        ELSE
        btfss FL2,F_STEP
        goto b2_done
        incf ST2,f
        movlw STEP_T
        subwf ST2,w
        btfss STATUS,C
        goto b2_done
        clrf ST2
        movf DUTY2,w
        xorlw FULL
        btfsc STATUS,Z
        goto b2_done
        movlw STEPINC
        addwf DUTY2,f
        goto b2_done
        ENDIF

b2_pending:
        btfss FL2,F_PEND
        goto b2_done
        incf AGE2,f
        btfsc STATUS,Z
        decf AGE2,f
        movlw DBL_T
        subwf AGE2,w
        btfss STATUS,C
        goto b2_done
        bcf FL2,F_PEND
        clrf AGE2
        btfss REDMODE,0
        goto b2_single
        bcf REDMODE,0
        bcf GPIO,RED_BIT
        IF TIMEOUTMODE
        clrf UNIT1
        ENDIF
        goto b2_done
b2_single:
        movf DUTY2,f
        btfsc STATUS,Z
        goto b2_single_on
        clrf DUTY2
        bcf GPIO,0              ; force LED2 off now (100% leaves pin high)
        bcf FL2,F_STEP
        IF TIMEOUTMODE
        clrf UNIT2
        ENDIF
        goto b2_done
b2_single_on:
        movlw HALF
        movwf DUTY2
        IF TIMEOUTMODE
        clrf UNIT2
        ENDIF
b2_done:

; ==========================================================================
; AUTO / LOWBAT variants: long-term automatic timeouts (5-minute units).
;
; Timebase: control tick ~3.91 ms; 256 ticks ~= 1 s; 60 s = 1 minute;
; 5 minutes = 1 unit.  UNIT1/UNIT2 count 0..240 (0..20 h); MIN5 counts the
; 5 minutes inside a unit.  UNIT1 is shared with the red-light 20 h timer
; because red-light only exists with both LED duties 0.
;
;   LED at 100%  -> 12 units (60 min)  -> 2%
;   LED at 50%   -> 24 units (120 min) -> 2%
;   LED at 2%    -> 240 units (20 h)   -> off/SLEEP
;   red-light    -> 240 units (20 h)   -> off/SLEEP
;
; The OPT_TIMER_TEST build treats one tick as one "second" with SEC_MAX=2
; and MIN_MAX=2, so 1 h = 48 ticks and 20 h = 960 ticks; thresholds are the
; same.  The timer only runs while the CPU is awake.
;
; LOWBAT samples GP4 once per second (1 = supply OK, 0 = low).  Three equal
; seconds latch the low-battery state.  The latch is cleared only by a reset
; (i.e. after the part has been off/SLEEP and is woken again).
; ==========================================================================
        IF TIMEOUTMODE
        IF TIMERTEST
        ; test build: one control tick == one "second"
        ELSE
        incf TICKDIV,f
        btfss STATUS,Z
        goto timer_done
        ENDIF

        IF LOWBAT_MODE
        ; ---- once per second: latch low battery after 3 equal samples ----
        btfsc LB,7
        goto gp4_done           ; already latched: stop sampling
        btfss GPIO,4            ; GP4 = 1 -> supply OK
        goto gp4_low
        movlw 0xF8              ; OK: clear the consecutive counter
        andwf LB,f
        goto gp4_done
gp4_low:
        incf LB,f
        movf LB,w
        andlw 0x07
        xorlw 0x03
        btfss STATUS,Z
        goto gp4_done
        bsf LB,7                ; confirmed low battery: latch it
        movlw 0xF8
        andwf LB,f
gp4_done:
        ENDIF

        incf SEC,f
        movf SEC,w
        xorlw SEC_MAX
        btfss STATUS,Z
        goto timer_done
        clrf SEC

        incf MIN5,f
        movf MIN5,w
        xorlw MIN_MAX
        btfss STATUS,Z
        goto timer_done
        clrf MIN5

        ; one 5-minute unit elapsed -> bump both unit counters
        incf UNIT1,f
        incf UNIT2,f

        ; ---- red-light 20 h timeout (UNIT1) ----
        btfss REDMODE,0
        goto ch1_tcheck
        movf UNIT1,w
        xorlw U_20H
        btfsc STATUS,Z
        goto red_timeout
        goto ch1_tcheck
red_timeout:
        bcf REDMODE,0
        bcf GPIO,RED_BIT
        clrf UNIT1
        goto ch1_tcheck

        ; ---- LED1: 100% 1 h / 50% 2 h -> 2%; 2% 20 h -> off ----
ch1_tcheck:
        movf DUTY1,f
        btfsc STATUS,Z
        goto ch2_tcheck
        movf DUTY1,w
        xorlw FULL
        btfsc STATUS,Z
        goto ch1_full
        movf DUTY1,w
        xorlw HALF
        btfsc STATUS,Z
        goto ch1_half
        ; else LEVEL_MIN
        movf UNIT1,w
        xorlw U_20H
        btfsc STATUS,Z
        goto ch1_l3_exp
        goto ch2_tcheck
ch1_l3_exp:
        clrf DUTY1
        bcf GPIO,5
        clrf UNIT1
        goto ch2_tcheck
ch1_full:
        movf UNIT1,w
        xorlw U_100
        btfsc STATUS,Z
        goto ch1_to_l3
        goto ch2_tcheck
ch1_half:
        movf UNIT1,w
        xorlw U_50
        btfsc STATUS,Z
        goto ch1_to_l3
        goto ch2_tcheck
ch1_to_l3:
        movlw LEVEL_MIN
        movwf DUTY1
        clrf UNIT1
        goto ch2_tcheck

        ; ---- LED2: same thresholds, UNIT2 ----
ch2_tcheck:
        movf DUTY2,f
        btfsc STATUS,Z
        goto timer_done
        movf DUTY2,w
        xorlw FULL
        btfsc STATUS,Z
        goto ch2_full
        movf DUTY2,w
        xorlw HALF
        btfsc STATUS,Z
        goto ch2_half
        movf UNIT2,w
        xorlw U_20H
        btfsc STATUS,Z
        goto ch2_l3_exp
        goto timer_done
ch2_l3_exp:
        clrf DUTY2
        bcf GPIO,0
        clrf UNIT2
        goto timer_done
ch2_full:
        movf UNIT2,w
        xorlw U_100
        btfsc STATUS,Z
        goto ch2_to_l3
        goto timer_done
ch2_half:
        movf UNIT2,w
        xorlw U_50
        btfsc STATUS,Z
        goto ch2_to_l3
        goto timer_done
ch2_to_l3:
        movlw LEVEL_MIN
        movwf DUTY2
        clrf UNIT2
timer_done:
        ENDIF

; ==========================================================================
; LOWBAT: keep the stored duty <= 2% while the low-battery latch is set.
; This runs every tick, after the button handlers, so a 50%/100% request is
; reduced in the same tick (no visible bright flash).  It is idempotent:
; when the duty is already 0 or exactly LEVEL_MIN nothing is reset, so the
; 20 h timer keeps running.  Red-light is turned off (no PWM on red).
; ==========================================================================
        IF LOWBAT_MODE
        btfss LB,7
        goto lb_clamp_done
        ; ---- channel 1 ----
        movlw LEVEL_MIN
        subwf DUTY1,w           ; C=1 if DUTY1 >= LEVEL_MIN
        btfss STATUS,C
        goto lb1_done           ; off
        movf DUTY1,w
        xorlw LEVEL_MIN
        btfsc STATUS,Z
        goto lb1_done           ; already 2%
        movlw LEVEL_MIN
        movwf DUTY1
        clrf UNIT1
lb1_done:
        ; ---- channel 2 ----
        movlw LEVEL_MIN
        subwf DUTY2,w
        btfss STATUS,C
        goto lb2_done
        movf DUTY2,w
        xorlw LEVEL_MIN
        btfsc STATUS,Z
        goto lb2_done
        movlw LEVEL_MIN
        movwf DUTY2
        clrf UNIT2
lb2_done:
        ; ---- red-light off ----
        btfss REDMODE,0
        goto lb_clamp_done
        bcf REDMODE,0
        bcf GPIO,RED_BIT
        clrf UNIT1
lb_clamp_done:
        ENDIF

; ==========================================================================
; SLEEP variant only: enter SLEEP in the true all-off state.
;
; Conditions: normal mode (no red LED), both PWM duties zero, no click
; waiting for its double-click window, and both buttons physically released
; (read straight from the pins, so the press that just woke us keeps the CPU
; awake until it has been processed). A pin change on GP1/GP3 then produces
; a wake-up reset (GPWUF), which restarts this program from address 0.
; ==========================================================================
        IF SLEEPMODE
        movf REDMODE,w
        btfss STATUS,Z
        goto frame_start        ; red LED on -> not off
        movf DUTY1,f
        btfss STATUS,Z
        goto frame_start        ; LED1 on
        movf DUTY2,f
        btfss STATUS,Z
        goto frame_start        ; LED2 on
        btfsc FL1,F_PEND
        goto frame_start        ; click still pending
        btfsc FL2,F_PEND
        goto frame_start
        movf S1,f
        btfss STATUS,Z
        goto frame_start        ; debounced button 1 still pressed / releasing
        movf S2,f
        btfss STATUS,Z
        goto frame_start        ; debounced button 2 still pressed / releasing
        btfss GPIO,BTN1_BIT
        goto frame_start        ; button 1 still pressed
        btfss GPIO,BTN2_BIT
        goto frame_start        ; button 2 still pressed
        ; At 100% the last PWM frame ends with the output pin still high.
        ; The off action only changes DUTY, so if SLEEP is entered before
        ; another PWM frame runs, the output latch would keep the LED lit.
        ; Sleep is only allowed with both duties 0 and red mode off, so
        ; force those output latches low before stopping the clock.
        bcf GPIO,5
        bcf GPIO,0
        bcf GPIO,RED_BIT
sleep_now:
        sleep
        ; Real hardware wakes by reset, so this instruction is normally not
        ; reached. It is only a safety net for a WDT-type continuation.
        goto frame_start
        ENDIF

        goto frame_start
        end
