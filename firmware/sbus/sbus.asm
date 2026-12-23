; sbus.asm -- Futaba SBUS TX proof firmware (Wave-3 RC/radio)
;
; SBUS: 100 kbaud (500 cycles/bit @50MHz), 8E2, INVERTED logic:
; idle low, start high, data/parity inverted LSB-first, 2 stop low.
; Frame 25 bytes: 0x0F, 16 channels x 11 bit packed (ch1=172,
; ch2=1811, ch3..16=992 center), flags 0x00, end 0x00.
; Channel packing is precomputed into the byte immediates below;
; the wire decoder (decode_wave3.py) unpacks and verifies all 16
; channel values, framing and even parity from the waveform.
; Pin0 = SBUS TX (inverted output; a real receiver input expects
; this inverted level directly). Contract: PUSH [25, 0x5342],
; poll HALT 0x00FF, PUSH 0x5344, HLT. r15=1 preserved.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1 (preserve forever)
        xor r0, r0, r0
        pset 0x00                ; idle level
        ldi r4, 0x000E        ; byte 0: 0x0F
        add r4, r4, r15          ; -> 0x0F (ldi even-only)
        call send_byte
        ldi r4, 0x00AC        ; byte 1: 0xAC
        call send_byte
        ldi r4, 0x0098        ; byte 2: 0x98
        call send_byte
        ldi r4, 0x0038        ; byte 3: 0x38
        call send_byte
        ldi r4, 0x00F8        ; byte 4: 0xF8
        call send_byte
        ldi r4, 0x00C0        ; byte 5: 0xC0
        call send_byte
        ldi r4, 0x0006        ; byte 6: 0x07
        add r4, r4, r15          ; -> 0x07 (ldi even-only)
        call send_byte
        ldi r4, 0x003E        ; byte 7: 0x3E
        call send_byte
        ldi r4, 0x00F0        ; byte 8: 0xF0
        call send_byte
        ldi r4, 0x0080        ; byte 9: 0x81
        add r4, r4, r15          ; -> 0x81 (ldi even-only)
        call send_byte
        ldi r4, 0x000E        ; byte 10: 0x0F
        add r4, r4, r15          ; -> 0x0F (ldi even-only)
        call send_byte
        ldi r4, 0x007C        ; byte 11: 0x7C
        call send_byte
        ldi r4, 0x00E0        ; byte 12: 0xE0
        call send_byte
        ldi r4, 0x0002        ; byte 13: 0x03
        add r4, r4, r15          ; -> 0x03 (ldi even-only)
        call send_byte
        ldi r4, 0x001E        ; byte 14: 0x1F
        add r4, r4, r15          ; -> 0x1F (ldi even-only)
        call send_byte
        ldi r4, 0x00F8        ; byte 15: 0xF8
        call send_byte
        ldi r4, 0x00C0        ; byte 16: 0xC0
        call send_byte
        ldi r4, 0x0006        ; byte 17: 0x07
        add r4, r4, r15          ; -> 0x07 (ldi even-only)
        call send_byte
        ldi r4, 0x003E        ; byte 18: 0x3E
        call send_byte
        ldi r4, 0x00F0        ; byte 19: 0xF0
        call send_byte
        ldi r4, 0x0080        ; byte 20: 0x81
        add r4, r4, r15          ; -> 0x81 (ldi even-only)
        call send_byte
        ldi r4, 0x000E        ; byte 21: 0x0F
        add r4, r4, r15          ; -> 0x0F (ldi even-only)
        call send_byte
        ldi r4, 0x007C        ; byte 22: 0x7C
        call send_byte
        ldi r4, 0x0000        ; byte 23: 0x00
        call send_byte
        ldi r4, 0x0000        ; byte 24: 0x00
        call send_byte
        pset 0x00                ; idle low
        ldi r2, 0x0018
        add r2, r2, r15
        push r2                  ; 25 bytes sent
        ldi r2, 0x5342
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15        ; 0x00FF
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x5344
        push r2                  ; magic2
        hlt
; ---- send_byte: r4=byte, bit=500 cycles, inverted, even parity + 2 stop; clobbers r4,r9,r8 ----
send_byte:
        ldi r9, 0x0008
        xor r8, r8, r8           ; parity accumulator
        pset 0x01                ; start bit
        sleep 495                ; start cell = 500 cycles
bitloop:
        shr r4, r4, r15          ; C = next bit, LSB first
        jmp one, c
        mov r8, r8               ; timing pad (parity unchanged)
        pset 0x01                ; data 0
        sleep 493
        jmp next
one:    xor r8, r8, r15          ; parity ^= 1
        pset 0x00                ; data 1
        sleep 493
        jmp next
next:   djnz r9, bitloop
        cmp r8, r15              ; parity bit = XOR of data (even)
        jmp par1, z              ; z iff r8==1 -> parity bit 1
        pset 0x01                ; parity 0
        sleep 496
        jmp stops
par1:   pset 0x00                ; parity 1
        sleep 496
stops:  pset 0x00                ; 2 stop bits (idle level)
        sleep 996
        ret
