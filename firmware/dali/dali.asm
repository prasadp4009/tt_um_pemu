; dali.asm -- DALI forward-frame TX proof firmware (Wave-2)
;
; DALI (IEC 62386) 1200 baud Manchester on pin0 (bus level, idle high).
; Bit time 833.33 us = 41667 cycles @50MHz; half-bit Te = 416.67 us
; = 20833 cycles. Physical-bus Manchester: logical 1 = low then high
; (rising mid-bit), logical 0 = high then low (falling mid-bit) --
; so the start bit (logical 1) begins with a falling edge from idle.
; Forward frame: start bit 1, address byte 0x0A (short address 5,
; selector S=0: 0 000101 0), data byte 0x64 (direct arc power level),
; MSB first, then 2 stop bits = idle high for 4*Te = 83332 cycles
; (firmware holds 11*8192 = 90112). Frame = 17 bits + stop.
; Contract: PUSH [0x0A64, 0xDA10], poll HALT 0x00FF, PUSH 0xDA12, HLT.
; r15=1 preserved. r4=byte, r5=bit, r9=counter.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        pset 0x01                ; bus idle high
        sleep 1000
        mov r5, r15              ; start bit = logical 1
        call send_bit
        ldi r4, 0x000A           ; address byte: short addr 5, S=0
        call send_byte
        ldi r4, 0x0064           ; data: direct arc power 0x64
        call send_byte
        pset 0x01                ; stop bits: idle high 4*Te
        ldi r9, 0x000A
        add r9, r9, r15          ; 11 (ldi even-only)
stop_lp:
        sleep 8190               ; 8191 cycles
        djnz r9, stop_lp         ; 11*8192 = 90112 >= 83332
; ---- report + HALT handshake ----------------------------------------------
        ldi r2, 0x0A64
        push r2                  ; address+data
        ldi r2, 0xDA10
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0xDA12
        push r2
        hlt
; ---- send_byte: r4=byte MSB first, clobbers r4,r5,r9,r13 -------------------
send_byte:
        ldi r13, 0x0008
        shl r4, r4, r13          ; left-align to bits[15:8]
        ldi r9, 0x0008
sb_lp:  shl r4, r4, r15          ; C = next bit, MSB first
        jmp sb_one, c
        xor r5, r5, r5           ; bit = 0
        jmp sb_go
sb_one: mov r5, r15              ; bit = 1
sb_go:  call send_bit
        djnz r9, sb_lp
        ret
; ---- send_bit: r5 = logical bit. 1 = low,high; 0 = high,low. --------------
send_bit:
        cmp r5, r0
        jmp bit_one, nz
        pset 0x01                ; 0: first half high
        call half_te
        pset 0x00                ;    second half low
        call half_te
        ret
bit_one:
        pset 0x00                ; 1: first half low
        call half_te
        pset 0x01                ;    second half high
        call half_te
        ret
; ---- half_te: delay so pset->pset = 20833 cycles (Te) ----------------------
; intervening: call(1)+sleep8190(8191)+sleep8190(8191)+sleep4447(4448)
; +ret(1) = 20832, +1 to next pset = 20833. Loop overhead between bits
; adds ~10 cycles/bit (0.05% of Te, inside DALI +-10% Te tolerance).
half_te:
        sleep 8190
        sleep 8190
        sleep 4447
        ret
