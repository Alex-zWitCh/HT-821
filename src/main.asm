; PIC12F508 - two LEDs with soft-PWM, click / double-click / hold control,
; and a GP1 status-LED mode.
;
; GP5 out : LED1 low-side N-MOSFET  (1 = LED1 on), PWM
; GP0 out : LED2 power              (1 = LED2 on), PWM
; GP1 out : status LED transistor   (1 = on)
; GP3 in  : button for LED1 (active low)
; GP2 in  : button for LED2 (active low)
;
; Duty is 0..128: 0 = off, 128 = constant on (true 100%), 64 = 50%.
; Hold steps: 3,28,53,78,103,128  (~2..100% in 6 steps).

        #include <p12f508.inc>
        __CONFIG _IntRC_OSC & _WDT_OFF & _MCLRE_OFF & _CP_OFF

; ---- GPR map --------------------------------------------------------------
DUTY1   equ 0x07
DUTY2   equ 0x08
C1      equ 0x09
C2      equ 0x0A
T       equ 0x0B
FRAME   equ 0x0C
MODE    equ 0x0D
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

; ---- flags ---------------------------------------------------------------
F_HOLD  equ 0
F_STEP  equ 1
F_PEND  equ 2
F_SEC   equ 3

; ---- constants -----------------------------------------------------------
FULL    equ 0x80
HALF    equ 0x40
STEP0   equ 0x03
STEPINC equ 0x19

TICKFR  equ 0x02
DEB_N   equ 0x04
HOLD_T  equ 0x80
STEP_T  equ 0xCD
DBL_T   equ 0x4D

        org 0x000
        movwf OSCCAL
        movlw 0x87              ; pull-ups on GP0/1/3, TMR0 prescaler 1:256
        option
        movlw 0x0C              ; GP2,GP3 input; GP0,GP1,GP4,GP5 output
        tris GPIO
        clrf GPIO

        clrf DUTY1
        clrf DUTY2
        clrf C1
        clrf C2
        clrf T
        clrf FRAME
        clrf MODE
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

; ==========================================================================
frame_start:
        movf DUTY1,w
        movwf C1
        movf DUTY2,w
        movwf C2
        movlw 0x80
        movwf T

pwm_loop:
        movf C1,f
        btfss STATUS,Z
        goto pwm1_hi
        bcf GPIO,5
        goto pwm1_done
pwm1_hi:
        decf C1,f
        bsf GPIO,5
pwm1_done:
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

        incf FRAME,f
        movf FRAME,w
        xorlw TICKFR
        btfss STATUS,Z
        goto frame_start
        clrf FRAME

; ==========================================================================
tick_entry:
; ---------------- button 1 (GP3, LED1) ------------------------------------
        clrw
        btfss GPIO,3
        movlw 1
        movwf RAW1

        movf RAW1,w
        subwf S1,w
        btfsc STATUS,Z
        goto b1_same
        incf DB1,f
        movlw DEB_N
        subwf DB1,w
        btfss STATUS,C
        goto b1_state
        movf RAW1,w
        movwf S1
        clrf DB1
        movf S1,w
        btfsc STATUS,Z
        goto b1_rel_edge

        clrf AGE1
        bcf FL1,F_HOLD
        btfss FL1,F_PEND
        goto b1_pe_nopend
        bcf FL1,F_PEND
        bsf FL1,F_SEC
        goto b1_state
b1_pe_nopend:
        bcf FL1,F_SEC
        goto b1_state

b1_rel_edge:
        btfss FL1,F_HOLD
        goto b1_re_short
        bcf FL1,F_STEP
        bcf FL1,F_HOLD
        bcf FL1,F_SEC
        clrf AGE1
        goto b1_state
b1_re_short:
        btfss FL1,F_SEC
        goto b1_re_first
        bcf FL1,F_SEC
        bcf FL1,F_STEP
        clrf AGE1
        movlw FULL
        movwf DUTY1
        goto b1_state
b1_re_first:
        btfss MODE,0
        goto b1_re_normal
        bcf MODE,0
        bcf GPIO,1
        bcf FL1,F_PEND
        bcf FL1,F_SEC
        bcf FL2,F_PEND
        bcf FL2,F_SEC
        clrf AGE1
        clrf AGE2
        goto b1_state
b1_re_normal:
        bsf FL1,F_PEND
        clrf AGE1
        goto b1_state

b1_same:
        clrf DB1

b1_state:
        movf S1,w
        btfsc STATUS,Z
        goto b1_pending

        btfsc FL1,F_HOLD
        goto b1_check_step
        incf AGE1,f
        btfsc STATUS,Z
        decf AGE1,f
        movlw HOLD_T
        subwf AGE1,w
        btfss STATUS,C
        goto b1_check_step
        bsf FL1,F_HOLD
        btfsc MODE,0
        goto b1_check_step
        movf DUTY1,f
        btfsc STATUS,Z
        goto b1_hold_off
        bsf FL1,F_STEP
        clrf ST1
        movlw STEP0
        movwf DUTY1
        goto b1_check_step
b1_hold_off:
        movf DUTY2,f
        btfss STATUS,Z
        goto b1_check_step
        bsf MODE,0
        bsf GPIO,1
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

b1_check_step:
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
        goto b1_done
        movlw STEPINC
        addwf DUTY1,f
        goto b1_done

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
        btfss MODE,0
        goto b1_single
        bcf MODE,0
        bcf GPIO,1
        goto b1_done
b1_single:
        movf DUTY1,f
        btfsc STATUS,Z
        goto b1_single_on
        clrf DUTY1
        bcf FL1,F_STEP
        goto b1_done
b1_single_on:
        movlw HALF
        movwf DUTY1
b1_done:

; ---------------- button 2 (GP2, LED2) ------------------------------------
        clrw
        btfss GPIO,2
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
        goto b2_state
b2_re_first:
        btfss MODE,0
        goto b2_re_normal
        bcf MODE,0
        bcf GPIO,1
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
        btfsc MODE,0
        goto b2_check_step
        movf DUTY2,f
        btfsc STATUS,Z
        goto b2_hold_off
        bsf FL2,F_STEP
        clrf ST2
        movlw STEP0
        movwf DUTY2
        goto b2_check_step
b2_hold_off:
        movf DUTY1,f
        btfss STATUS,Z
        goto b2_check_step
        bsf MODE,0
        bsf GPIO,1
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
        btfss MODE,0
        goto b2_single
        bcf MODE,0
        bcf GPIO,1
        goto b2_done
b2_single:
        movf DUTY2,f
        btfsc STATUS,Z
        goto b2_single_on
        clrf DUTY2
        bcf FL2,F_STEP
        goto b2_done
b2_single_on:
        movlw HALF
        movwf DUTY2
b2_done:

        goto frame_start
        end
