; crsf.asm -- TBS Crossfire CRSF TX proof firmware (Wave-3 RC/radio)
;
; CRSF: 420 kbaud nominal; bit = 119 cycles @50MHz = 420168 baud
; (+0.04%). 8N1, idle high, LSB first, pin0.
; Frame: addr 0xC8 (flight controller), len 0x18, type 0x16
; (RC channels packed, 16 x 11 bit = 22 bytes: ch1=172,
; ch2=1811, ch3..16=992), CRC8 DVB-S2 poly 0xD5 over type+payload
; COMPUTED IN FIRMWARE incrementally as bytes are sent (r10).
; Channel packing precomputed into immediates; decoder unpacks
; and verifies channels + CRC from the waveform.
; Expected CRC = 0x20. Contract: PUSH [crc, 26, 0x4352],
; poll HALT 0x00FF, PUSH 0x4354, HLT. r15=1, r14=0xFF preserved.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1 (preserve forever)
        xor r0, r0, r0
        pset 0x01                ; idle level
        ldi r14, 0xFF00          ; CRC mask (CRC kept in high byte)
        ldi r8, 0x0008           ; shift-by-8 amount
        xor r10, r10, r10        ; CRC accumulator (crc<<8) = 0
        ldi r4, 0x00C8        ; byte 0: 0xC8 (not in CRC)
        call send_byte
        ldi r4, 0x0018        ; byte 1: 0x18 (not in CRC)
        call send_byte
        ldi r4, 0x0016        ; CRC byte 0: 0x16
        call crc_upd
        call send_byte
        ldi r4, 0x00AC        ; CRC byte 1: 0xAC
        call crc_upd
        call send_byte
        ldi r4, 0x0098        ; CRC byte 2: 0x98
        call crc_upd
        call send_byte
        ldi r4, 0x0038        ; CRC byte 3: 0x38
        call crc_upd
        call send_byte
        ldi r4, 0x00F8        ; CRC byte 4: 0xF8
        call crc_upd
        call send_byte
        ldi r4, 0x00C0        ; CRC byte 5: 0xC0
        call crc_upd
        call send_byte
        ldi r4, 0x0006        ; CRC byte 6: 0x07
        add r4, r4, r15          ; -> 0x07 (ldi even-only)
        call crc_upd
        call send_byte
        ldi r4, 0x003E        ; CRC byte 7: 0x3E
        call crc_upd
        call send_byte
        ldi r4, 0x00F0        ; CRC byte 8: 0xF0
        call crc_upd
        call send_byte
        ldi r4, 0x0080        ; CRC byte 9: 0x81
        add r4, r4, r15          ; -> 0x81 (ldi even-only)
        call crc_upd
        call send_byte
        ldi r4, 0x000E        ; CRC byte 10: 0x0F
        add r4, r4, r15          ; -> 0x0F (ldi even-only)
        call crc_upd
        call send_byte
        ldi r4, 0x007C        ; CRC byte 11: 0x7C
        call crc_upd
        call send_byte
        ldi r4, 0x00E0        ; CRC byte 12: 0xE0
        call crc_upd
        call send_byte
        ldi r4, 0x0002        ; CRC byte 13: 0x03
        add r4, r4, r15          ; -> 0x03 (ldi even-only)
        call crc_upd
        call send_byte
        ldi r4, 0x001E        ; CRC byte 14: 0x1F
        add r4, r4, r15          ; -> 0x1F (ldi even-only)
        call crc_upd
        call send_byte
        ldi r4, 0x00F8        ; CRC byte 15: 0xF8
        call crc_upd
        call send_byte
        ldi r4, 0x00C0        ; CRC byte 16: 0xC0
        call crc_upd
        call send_byte
        ldi r4, 0x0006        ; CRC byte 17: 0x07
        add r4, r4, r15          ; -> 0x07 (ldi even-only)
        call crc_upd
        call send_byte
        ldi r4, 0x003E        ; CRC byte 18: 0x3E
        call crc_upd
        call send_byte
        ldi r4, 0x00F0        ; CRC byte 19: 0xF0
        call crc_upd
        call send_byte
        ldi r4, 0x0080        ; CRC byte 20: 0x81
        add r4, r4, r15          ; -> 0x81 (ldi even-only)
        call crc_upd
        call send_byte
        ldi r4, 0x000E        ; CRC byte 21: 0x0F
        add r4, r4, r15          ; -> 0x0F (ldi even-only)
        call crc_upd
        call send_byte
        ldi r4, 0x007C        ; CRC byte 22: 0x7C
        call crc_upd
        call send_byte
        shr r4, r10, r8          ; computed CRC (high byte -> low)
        mov r12, r4              ; save for report
        call send_byte
        pset 0x01                ; idle high
        push r12                 ; firmware-computed CRC
        ldi r2, 0x001A
        push r2                  ; 26 bytes sent
        ldi r2, 0x4352
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15        ; 0x00FF
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x4354
        push r2                  ; magic2
        hlt
; ---- send_byte: r4=byte, bit=119 cycles, normal, 8N1; clobbers r4,r9 ----
send_byte:
        ldi r9, 0x0008
        pset 0x00                ; start bit
        sleep 115                ; start cell = 119 cycles
bitloop:
        shr r4, r4, r15          ; C = next bit, LSB first
        jmp one, c
        pset 0x00                ; data 0
        sleep 113
        jmp next
one:    pset 0x01                ; data 1
        sleep 113
        jmp next
next:   djnz r9, bitloop
        pset 0x01                ; stop bit
        sleep 117
        ret
; ---- crc_upd: r10 = CRC8/DVB-S2 step, CRC in high byte so SHL
; carry is CRC bit7; preserves r4; clobbers r7,r11 ----
crc_upd:
        shl r11, r4, r8          ; byte << 8
        xor r10, r10, r11        ; crc ^= byte
        ldi r7, 0x0008
crcloop:
        shl r10, r10, r15        ; C = old CRC bit7 (bit15)
        jmp crcpoly, c
        jmp crcmask
crcpoly:
        ldi r11, 0xD500          ; 0xD5 poly << 8
        xor r10, r10, r11
crcmask:
        and r10, r10, r14        ; crc &= 0xFF00
        djnz r7, crcloop
        ret
