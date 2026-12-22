; hx711.asm -- HX711 ADC read proof firmware (Wave-1)
;
; Pin0 = SCK out (idle low), pin1 = DOUT in (peer). Waits for DOUT
; low (ready) with a bounded poll timeout, then clocks 24 bits MSB
; first (SCK 1us high / 1us low = 50/50 cycles) plus 1 extra
; gain-select pulse (25 total, gain 128 channel A). Value bytes
; PUSHed as three words. Contract: PUSH [b2,b1,b0, 0x4858], poll
; HALT 0x00FF, PUSH 0x4859, HLT. Timeout path PUSHes 0xFFFF first.
        pdir 0x05                ; SCK + pin2 (R_ONE must not pulse SCK)
        pmask 0x05
        pset 0x04, d=4           ; drive pin2 high, SCK stays low
        pget r15                 ; r15 = 4 (DOUT ready low)
        ldi r14, 2
        shr r15, r15, r14        ; r15 = 1
        xor r0, r0, r0
        pmask 0x01
        pset 0x00                ; SCK idle low
; ---- wait DOUT low with timeout ---------------------------------------------
        ldi r9, 10000            ; poll budget
waitlp: pget r3
        ldi r4, 2
        and r3, r3, r4           ; DOUT bit
        cmp r3, r0
        jmp ready, z
        djnz r9, waitlp
        ldi r2, 0xFFFE
        add r2, r2, r15
        push r2                  ; 0xFFFF timeout marker
        jmp report
ready:  call read_byte
        mov r11, r8              ; byte 2 (MSB)
        call read_byte
        mov r12, r8              ; byte 1
        call read_byte
        mov r13, r8              ; byte 0 (LSB)
; ---- 25th gain-select pulse --------------------------------------------------
        pset 0x01
        sleep 48                 ; high 50 cycles
        pset 0x00
        sleep 48
        push r11
        push r12
        push r13
report:
        ldi r2, 0x4858
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x4858
        add r2, r2, r15
        push r2                  ; 0x4859
        hlt
; ---- read_byte: 8 SCK pulses, r8 = byte, clobbers r3,r4,r7 -----------------
; SCK high 50 / low 50 exact within the byte; DOUT sampled late in high
read_byte:
        xor r8, r8, r8
        ldi r7, 8
bitloop:
        pset 0x01                ; SCK rise: peer presents next bit
        sleep 40
        pget r3
        ldi r4, 2
        and r3, r3, r4
        shl r8, r8, r15
        cmp r3, r0
        jmp zero, z
        or r8, r8, r15
        jmp done
zero:   mov r4, r4
        jmp done
done:   pset 0x00                ; SCK fall, high was 50 cycles
        sleep 47
        djnz r7, bitloop         ; low was 50 cycles
        ret
