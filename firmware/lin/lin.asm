; lin.asm -- LIN master TX proof firmware (dev/protocols)
;
; LIN 2.x master frame @20kbit/s, bit = 2500 cycles @50MHz exactly:
; break 13 bits low, break delimiter 1 bit high, sync 0x55,
; PID for ID 0x12 (parity computed per spec: PID = 0x92),
; data 12 34 56 78, enhanced checksum (PID+data, carry-folded,
; inverted) computed in firmware. Bytes 8N1 LSB first.
; Pin0 = LIN TX (LIN transceiver external for a real bus), idle high.
; Contract: PUSH [checksum, 0x4C49], poll HALT 0x00FF, PUSH 0x4C4A,
; HLT. r15=1 preserved. r10 = checksum accumulator, r11 = include flag.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15
        xor r0, r0, r0
        pset 0x01                ; idle high (recessive)
        ldi r6, 0x00FE
        add r6, r6, r15          ; 0xFF mask
        xor r10, r10, r10        ; checksum accumulator = 0
        xor r11, r11, r11        ; exclude sync from checksum
; ---- break + delimiter -----------------------------------------------------
        pset 0x00                ; BREAK low, 13 bits = 32500 cycles
        sleep 8124
        sleep 8124
        sleep 8124
        sleep 8123               ; total low = 1+8125*3+8124 = 32500
        pset 0x01                ; break delimiter, 1 bit high
        sleep 2498               ; high total 2500 cycles
; ---- sync, PID, data -------------------------------------------------------
        ldi r4, 0x0054
        add r4, r4, r15          ; 0x55 sync
        call send_byte
        mov r11, r15             ; include PID+data in checksum
        ldi r4, 0x0092           ; PID, ID 0x12
        call send_byte
        ldi r4, 0x0012
        call send_byte
        ldi r4, 0x0034
        call send_byte
        ldi r4, 0x0056
        call send_byte
        ldi r4, 0x0078
        call send_byte
; ---- checksum --------------------------------------------------------------
        xor r11, r11, r11        ; exclude checksum itself
        xor r4, r10, r6          ; checksum = ~accumulator
        mov r12, r4              ; save for report
        call send_byte
        pset 0x01                ; idle recessive
; ---- report + HALT handshake ----------------------------------------------
        push r12                 ; computed checksum
        ldi r2, 0x4C48
        add r2, r2, r15
        push r2                  ; 0x4C49 magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x4C4A
        push r2
        hlt
; ---- send_byte: r4 = byte; if r11!=0 accumulate into r10 -------------------
; clobbers r4,r5,r9. Bit cell exactly 2500 cycles.
send_byte:
        cmp r11, r0
        jmp noacc, z
        add r10, r10, r4
        ldi r3, 0x0100
        cmp r10, r3              ; 8-bit carry? (ADD C is 16-bit)
        jmp nocarry, nc
        add r10, r10, r15        ; carry fold
nocarry:
        and r10, r10, r6
noacc:  mov r5, r4
        ldi r9, 0x0008
        pset 0x00                ; start bit, 2500 cycles incl loop entry
        sleep 2496
bitloop:
        shr r5, r5, r15          ; C = next bit, LSB first
        jmp one, c
        pset 0x00
        sleep 2494
        jmp next
one:    pset 0x01
        sleep 2494
        jmp next
next:   djnz r9, bitloop
        pset 0x01                ; stop bit
        sleep 2498
        ret
