; stepper.asm -- stepper STEP/DIR TX proof firmware (Wave-1)
;
; Pin0 = STEP, pin1 = DIR. DIR high, 8 steps at 2kHz (period
; 500us = 25000 cycles, STEP high 100us = 5000 cycles), then DIR
; low, 4 more steps. DIR setup 50us before each burst.
; Contract: PUSH [12, 0x5354], poll HALT 0x00FF, PUSH 0x5355, HLT.
        pdir 0x03
        pmask 0x03
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        pset 0x02                ; DIR high, STEP low
        sleep 2499               ; 50us DIR setup
        ldi r9, 8
        ldi r10, 2               ; DIR bit
        ldi r11, 2
        add r11, r11, r15        ; DIR|STEP
        call steps
        pset 0x00                ; DIR low, STEP low
        sleep 2499               ; 50us DIR setup
        ldi r9, 4
        xor r10, r10, r10
        mov r11, r15             ; STEP only
        call steps
        ldi r2, 12
        push r2                  ; 12 steps total
        ldi r2, 0x5354
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x5354
        add r2, r2, r15
        push r2                  ; 0x5355
        hlt
; ---- steps: r9 = count, r10 = DIR, r11 = DIR|STEP -------------------------
; high 5000 exact, period 25000 exact
steps:  psetr r11
        sleep 4998
        psetr r10
        sleep 6665
        sleep 6665
        sleep 6665
        djnz r9, steps
        ret
