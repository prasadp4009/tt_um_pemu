; servo.asm -- RC servo PWM TX proof firmware (Wave-1)
;
; Pin0 = servo signal, 50Hz frame (20ms = 1000000 cycles), three
; successive frames with pulses 1.0ms / 1.5ms / 2.0ms
; (50000 / 75000 / 100000 cycles, +4 cycles call overhead).
; Contract: PUSH [3, 0x5356], poll HALT 0x00FF, PUSH 0x5357, HLT.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        pset 0x00                ; idle low
        ldi r10, 10              ; high chunks of 5000: 1.0ms
        ldi r12, 190             ; low chunks: frame = 200 chunks
        call frame
        ldi r10, 14              ; 1.5ms
        add r10, r10, r15
        ldi r12, 184
        add r12, r12, r15
        call frame
        ldi r10, 20              ; 2.0ms
        ldi r12, 180
        call frame
        ldi r2, 2
        add r2, r2, r15
        push r2                  ; 3 frames
        ldi r2, 0x5356
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x5356
        add r2, r2, r15
        push r2                  ; 0x5357
        hlt
; ---- frame: r10 = high chunks, r12 = low chunks (5000 cycles each) --------
frame:  pset 0x01
        mov r11, r10
        call chunk5000
        pset 0x00
        mov r11, r12
        call chunk5000
        ret
; ---- chunk5000: r11 x 5000 cycles -------------------------------------------
chunk5000:
        sleep 4998
        djnz r11, chunk5000
        ret
