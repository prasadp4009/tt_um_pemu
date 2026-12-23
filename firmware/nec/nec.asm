; nec.asm -- NEC IR TX proof firmware (Wave-1)
;
; Pin0 = IR LED drive, 38kHz carrier (period 1316 cycles = 37.99kHz,
; high 439 / low 877, ~1/3 duty). Leader 9ms mark (342 carrier
; cycles) / 4.5ms space, then addr 0x20, ~addr, cmd 0x10, ~cmd,
; LSB first; bit mark 562.5us (21 carrier cycles), space 562.5us
; (0) / 1687.5us (1), final mark. Spaces exact to a few cycles;
; bit mark envelope 27636 cycles (552.7us, -1.7%, carrier-quantized).
; Contract: PUSH [0x20, 0x10, 0x4E44], poll HALT, PUSH 0x4E45, HLT.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        pset 0x00                ; idle low (no carrier)
        ldi r10, 342
        call mark                ; leader mark 9ms
        ldi r11, 224
        call chunks1000
        sleep 984                ; leader space 4.5ms = 225000 cycles
        ldi r8, 0x20
        call send_byte           ; addr
        ldi r8, 0xDE
        add r8, r8, r15
        call send_byte           ; ~addr = 0xDF
        ldi r8, 0x10
        call send_byte           ; cmd
        ldi r8, 0xEE
        add r8, r8, r15
        call send_byte           ; ~cmd = 0xEF
        ldi r10, 20
        add r10, r10, r15
        call mark                ; final mark
        pset 0x00
        ldi r2, 0x20
        push r2
        ldi r2, 0x10
        push r2
        ldi r2, 0x4E44
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x4E44
        add r2, r2, r15
        push r2                  ; 0x4E45
        hlt
; ---- send_byte: r8 = byte LSB first, clobbers r8,r9,r10,r11,r12 -----------
send_byte:
        ldi r9, 8
bitloop:
        shr r8, r8, r15          ; C = next bit
        jmp one, c
        xor r12, r12, r12        ; bit = 0, space 28125
        ldi r11, 28
        jmp domark
one:    mov r12, r15             ; bit = 1, space 84375
        ldi r11, 84
domark: ldi r10, 20
        add r10, r10, r15        ; 21 carrier cycles
        call mark
        call chunks1000          ; r11 x 1000 cycles of space
        cmp r12, r0
        jmp sp1, nz
        sleep 109                ; zero space remainder
        jmp spdone
sp1:    sleep 361                ; one space remainder
spdone: djnz r9, bitloop
        ret
; ---- mark: r10 carrier cycles, period 1316, high 439 -----------------------
mark:   pset 0x01
        sleep 437
        pset 0x00
        sleep 874
        djnz r10, mark
        ret
; ---- chunks1000: r11 x 1000 cycles ------------------------------------------
chunks1000:
        sleep 998
        djnz r11, chunks1000
        ret
