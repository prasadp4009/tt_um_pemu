; modbus.asm -- Modbus RTU TX proof firmware (Wave-2)
;
; 19200 baud 8N1 on pin0, LSB first, idle high.
; Bit time theory: 50 MHz / 19200 = 2604.17 cycles; firmware uses
; exactly 2604 cycles/bit (error -0.006%, far inside RTU tolerance).
; Frame: addr 0x11, func 0x03 (Read Holding Registers),
; data 00 6B 00 03 (start 0x006B, qty 3), CRC16-Modbus
; (poly 0xA001 reflected, init 0xFFFF) computed in firmware over the
; 6 bytes, sent low byte first. >=3.5 character silent interval
; (3.5*10*2604 = 91140 cycles) of idle-high before and after frame;
; firmware holds 12*8192 = 98304 cycles each side.
; Contract: PUSH [crc16, 0x4D42], poll HALT 0x00FF, PUSH 0x4D44, HLT.
; r15=1 preserved. r10=CRC, r12=0xA001, r4=byte, r9/r13 counters.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        pset 0x01                ; idle high
; ---- CRC16-Modbus over 11 03 00 6B 00 03 ----------------------------------
        ldi r10, 0xFFFE
        add r10, r10, r15        ; crc = 0xFFFF (ldi even-only)
        ldi r12, 0xA000
        add r12, r12, r15        ; r12 = 0xA001 reflected poly
        ldi r4, 0x0010
        add r4, r4, r15          ; 0x11
        call crc_upd
        ldi r4, 0x0002
        add r4, r4, r15          ; 0x03
        call crc_upd
        ldi r4, 0x0000
        call crc_upd
        ldi r4, 0x006A
        add r4, r4, r15          ; 0x6B
        call crc_upd
        ldi r4, 0x0000
        call crc_upd
        ldi r4, 0x0002
        add r4, r4, r15          ; 0x03
        call crc_upd
        mov r11, r10             ; save CRC for report + TX bytes
; ---- silent gap >= 3.5 chars ----------------------------------------------
        call gap
; ---- frame -----------------------------------------------------------------
        ldi r4, 0x0010
        add r4, r4, r15
        call send_byte
        ldi r4, 0x0002
        add r4, r4, r15
        call send_byte
        ldi r4, 0x0000
        call send_byte
        ldi r4, 0x006A
        add r4, r4, r15
        call send_byte
        ldi r4, 0x0000
        call send_byte
        ldi r4, 0x0002
        add r4, r4, r15
        call send_byte
        ldi r6, 0x00FE
        add r6, r6, r15          ; 0xFF mask
        and r4, r11, r6          ; CRC low byte first
        call send_byte
        ldi r13, 0x0008
        shr r4, r11, r13         ; CRC high byte
        call send_byte
        pset 0x01                ; idle high
        call gap                 ; trailing silent gap >= 3.5 chars
; ---- report + HALT handshake ----------------------------------------------
        push r11                 ; computed CRC16
        ldi r2, 0x4D42
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x4D44
        push r2
        hlt
; ---- gap: 12 * 8192 = 98304 cycles idle ------------------------------------
gap:    ldi r9, 0x000C
gap_lp: sleep 8190               ; 8191 cycles
        djnz r9, gap_lp          ; +1 = 8192/iter
        ret
; ---- crc_upd: r4=byte, r10=crc in/out, clobbers r9 -------------------------
crc_upd:
        xor r10, r10, r4         ; crc ^= byte
        ldi r9, 0x0008
crc_lp: shr r10, r10, r15        ; C = bit shifted out
        jmp crc_no, nc
        xor r10, r10, r12        ; crc ^= 0xA001
crc_no: djnz r9, crc_lp
        ret
; ---- send_byte: r4=byte, clobbers r5,r9. Bit cell exactly 2604 cycles. -----
send_byte:
        mov r5, r4
        ldi r9, 0x0008
        pset 0x00                ; start bit
        sleep 2600               ; start: 2601+shr+jmp+pset = 2604
bitloop:
        shr r5, r5, r15          ; C = next bit, LSB first
        jmp one, c
        pset 0x00
        sleep 2598
        jmp next
one:    pset 0x01
        sleep 2598
        jmp next
next:   djnz r9, bitloop         ; bit: 2599+jmp+djnz+shr+jmp+pset = 2604
        pset 0x01                ; stop bit
        sleep 2600               ; stop >= 2604 incl caller/call overhead
        ret
