; dshot.asm -- DShot600 TX proof firmware (Wave-1)
;
; Pin0 = DShot signal, idle low, MSB first. Bit period 1.667us =
; 83.33 cycles @50MHz: phase accumulator emits 83/83/84-cycle bits
; (avg 83.33). T1H = 62 cycles (~75%), T0H = 31 cycles (~37.5%).
; Frame: throttle=1000, telemetry=0, CRC nibble = xor-fold of the
; 12-bit value, computed in firmware. 4 frames, ~10us idle gap.
; Contract: PUSH [frame, 4, 0x4453], poll HALT 0x00FF, PUSH 0x4454,
; HLT. r15=1 preserved.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0           ; r0 = 0
        pset 0x00                ; idle low
; ---- build frame: value = (1000 << 1) | telemetry(0) -----------------------
        ldi r8, 1000
        add r8, r8, r8           ; r8 = 2000 = value12
        mov r9, r8
        ldi r12, 4
        shr r9, r9, r12          ; value >> 4
        xor r9, r9, r8
        mov r10, r8
        ldi r12, 8
        shr r10, r10, r12        ; value >> 8
        xor r9, r9, r10
        ldi r12, 14
        add r12, r12, r15        ; 0xF mask
        and r9, r9, r12          ; CRC nibble
        ldi r12, 4
        shl r8, r8, r12          ; value << 4
        or r8, r8, r9            ; frame = 0x7D0A
        mov r14, r8              ; saved frame
        xor r11, r11, r11        ; phase = 0
        ldi r13, 2
        add r13, r13, r15        ; r13 = 3 (phase modulus)
        ldi r7, 4                ; frame count
floop:  mov r8, r14
        call send_frame
        djnz r7, gap
        jmp report
gap:    sleep 442                ; idle gap ~500 cycles = 10us
        jmp floop
report:
        push r14                 ; frame word
        ldi r2, 4
        push r2                  ; 4 frames sent
        ldi r2, 0x4452
        add r2, r2, r15
        push r2                  ; 0x4453 magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15        ; 0x00FF
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x4454
        push r2
        hlt
; ---- send_frame: r8 = 16-bit frame, clobbers r8,r9,r12 --------------------
; period = 83 cycles (+1 every 3rd bit via phase), high 62 (1) / 31 (0)
send_frame:
        ldi r9, 16
bitloop:
        shl r8, r8, r15          ; C = next bit, MSB first
        jmp one, c
        pset 0x01                ; zero: T0H = 31
        sleep 29
        pset 0x00
        sleep 40
        jmp common
one:    pset 0x01                ; one: T1H = 62
        sleep 60
        pset 0x00
        sleep 9
        jmp common
common: add r11, r11, r15        ; phase++
        cmp r11, r13
        jmp extra, z
        sleep 1                  ; 2 cycles filler (no-extra path = 6)
        jmp done
extra:  xor r11, r11, r11        ; phase = 0, +1 cycle (extra path = 7)
        sleep 1
        mov r12, r12
done:   djnz r9, bitloop
        ret
