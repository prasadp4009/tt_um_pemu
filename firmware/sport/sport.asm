; sport.asm -- FrSky S.Port TX proof firmware (Wave-3 RC/radio)
;
; S.Port: 57600 baud nominal; bit = 868 cycles @50MHz = 57604 baud
; (+0.01%). 8N1 INVERTED logic: idle low, start high, data
; inverted LSB-first, stop low. Pin0.
; Poll/response-style frame: 0x7E start, sensor id 0x1B, prim
; 0x10 (data), appId 0x0100 (altitude, LE 00 01), value int32 LE
; 0x00007D7E (bytes 7E 7D 00 00 -- deliberately contains both
; stuffing triggers), FrSky CRC over prim+appId+value COMPUTED
; IN FIRMWARE (r10: crc+=b; crc+=crc>>8; crc&=0xFF; final
; 0xFF-crc = 0xF2). Byte stuffing after the start byte:
; 0x7E -> 0x7D 0x5E, 0x7D -> 0x7D 0x5D (send_stuffed).
; Contract: PUSH [crc, 10, 0x5350], poll HALT 0x00FF,
; PUSH 0x5352, HLT. r15=1, r14=0xFF, r12=0x7E, r13=0x7D, r8=8.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1 (preserve forever)
        xor r0, r0, r0
        pset 0x00                ; idle level
        ldi r14, 0x0100
        sub r14, r14, r15        ; r14 = 0xFF
        ldi r12, 0x007E          ; stuff trigger 1
        ldi r13, 0x007C
        add r13, r13, r15        ; r13 = 0x7D stuff trigger 2
        ldi r8, 0x0008           ; shr amount for CRC
        xor r10, r10, r10        ; CRC accumulator = 0
        ldi r4, 0x007E        ; byte 0: 0x7E (start/id, not stuffed, not in CRC)
        call send_byte
        ldi r4, 0x001A        ; byte 1: 0x1B (start/id, not stuffed, not in CRC)
        add r4, r4, r15          ; -> 0x1B (ldi even-only)
        call send_byte
        ldi r4, 0x0010        ; CRC byte 0: 0x10
        call crc_upd
        call send_stuffed
        ldi r4, 0x0000        ; CRC byte 1: 0x00
        call crc_upd
        call send_stuffed
        ldi r4, 0x0000        ; CRC byte 2: 0x01
        add r4, r4, r15          ; -> 0x01 (ldi even-only)
        call crc_upd
        call send_stuffed
        ldi r4, 0x007E        ; CRC byte 3: 0x7E
        call crc_upd
        call send_stuffed
        ldi r4, 0x007C        ; CRC byte 4: 0x7D
        add r4, r4, r15          ; -> 0x7D (ldi even-only)
        call crc_upd
        call send_stuffed
        ldi r4, 0x0000        ; CRC byte 5: 0x00
        call crc_upd
        call send_stuffed
        ldi r4, 0x0000        ; CRC byte 6: 0x00
        call crc_upd
        call send_stuffed
        mov r4, r14              ; 0xFF
        sub r4, r4, r10          ; final CRC = 0xFF - crc
        mov r11, r4              ; save for report
        call send_stuffed
        pset 0x00                ; idle low
        push r11                 ; firmware-computed CRC
        ldi r2, 0x000A
        push r2                  ; 10 logical bytes
        ldi r2, 0x5350
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15        ; 0x00FF
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x5352
        push r2                  ; magic2
        hlt
; ---- send_byte: r4=byte, bit=868 cycles, inverted, 8N1; clobbers r4,r9 ----
send_byte:
        ldi r9, 0x0008
        pset 0x01                ; start bit
        sleep 864                ; start cell = 868 cycles
bitloop:
        shr r4, r4, r15          ; C = next bit, LSB first
        jmp one, c
        pset 0x01                ; data 0
        sleep 862
        jmp next
one:    pset 0x00                ; data 1
        sleep 862
        jmp next
next:   djnz r9, bitloop
        pset 0x00                ; stop bit
        sleep 866
        ret
; ---- send_stuffed: r4=byte; 0x7E/0x7D -> 0x7D, byte^0x20; clobbers r4,r6,r9 ----
send_stuffed:
        cmp r4, r12
        jmp stuff, z
        cmp r4, r13
        jmp stuff, z
        jmp send_byte            ; tail call, no stuffing
stuff:  mov r6, r4               ; save byte
        ldi r4, 0x007C
        add r4, r4, r15          ; 0x7D escape
        call send_byte
        mov r4, r6
        ldi r6, 0x0020
        xor r4, r4, r6           ; byte ^ 0x20 (0x5E / 0x5D)
        jmp send_byte
; ---- crc_upd: FrSky CRC step r10 += r4 (+carry fold); preserves r4; clobbers r11 ----
crc_upd:
        add r10, r10, r4         ; crc += byte
        shr r11, r10, r8         ; crc >> 8
        add r10, r10, r11        ; crc += crc >> 8
        and r10, r10, r14        ; crc &= 0xFF
        ret
