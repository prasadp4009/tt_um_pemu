; smbus.asm -- SMBus write/read byte with PEC proof firmware (Wave-2)
;
; I2C pins 6=SCL, 7=SDA open-drain + pull-up, ~100 kHz
; (SCL period ~500 cycles). Peer slave at 0x48.
;   Write Byte: START 0x90(W) 0x01(cmd) 0xA5(data) PEC STOP
;   Read Byte:  START 0x90(W) 0x02(cmd) Sr 0x91(R) 0x3C(data) ACK
;               PEC NACK STOP
; PEC = CRC-8 (poly x^8+x^2+x+1, init 0x00) computed in firmware:
; write PEC over [90 01 A5]; read PEC over [90 02 91 3C], verified
; in firmware against the received PEC byte.
; Contract: PUSH [0x3C, pec_ok(1), pec_rx, 0x5342], poll HALT
; 0x00FF, PUSH 0x5344, HLT. r15=1 preserved.
; r8=pin shadow, r6=0x40 SCL, r7=0x80 SDA, r13=byte, r14=counter,
; r10=PEC, r9=saved byte/PEC, r3=7, r12=0xFF mask, r5=ACK flag.
        pdir 0xFF
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        ldi r0, 0xF000
        pmode r0                 ; pins 6,7 open-drain + pull-up
        xor r0, r0, r0
        pdir 0xC0
        pmask 0xC0
        pset 0xC0                ; release SCL+SDA, idle bus
        ldi r8, 0xC0
        ldi r6, 0x0040
        ldi r7, 0x0080
        ldi r3, 0x0006
        add r3, r3, r15          ; r3 = 7 (shift amount + CRC poly 0x07)
        ldi r12, 0x00FE
        add r12, r12, r15        ; 0xFF mask
        ldi r1, 0x0080           ; PEC bit7 test mask
; ---- write PEC over 90 01 A5 -------------------------------------------------
        xor r10, r10, r10        ; PEC init 0
        ldi r4, 0x0090
        call pec_upd
        ldi r4, 0x0000
        add r4, r4, r15          ; 0x01 cmd
        call pec_upd
        ldi r4, 0x00A4
        add r4, r4, r15          ; 0xA5 data
        call pec_upd
        mov r9, r10              ; save write PEC
; ---- Write Byte ---------------------------------------------------------------
        call i2c_start
        ldi r13, 0x0090          ; addr 0x48 + W
        call tx_byte
        ldi r13, 0x0000
        add r13, r13, r15        ; cmd 0x01
        call tx_byte
        ldi r13, 0x00A4
        add r13, r13, r15        ; data 0xA5
        call tx_byte
        mov r13, r9              ; PEC
        call tx_byte
        call i2c_stop
; ---- read PEC partial over 90 02 91 ------------------------------------------
        xor r10, r10, r10
        ldi r4, 0x0090
        call pec_upd
        ldi r4, 0x0002           ; cmd 0x02
        call pec_upd
        ldi r4, 0x0090
        add r4, r4, r15          ; 0x91 addr+R
        call pec_upd
; ---- Read Byte -----------------------------------------------------------------
        call i2c_start
        ldi r13, 0x0090
        call tx_byte
        ldi r13, 0x0002
        call tx_byte
        call i2c_rep_start
        ldi r13, 0x0090
        add r13, r13, r15        ; 0x91
        call tx_byte
        call rx_byte             ; r13 = data 0x3C
        mov r9, r13              ; save data
        mov r4, r13
        call pec_upd             ; r10 = expected read PEC
        mov r5, r15              ; master ACK
        call mack
        call rx_byte             ; r13 = received PEC
        mov r11, r13             ; save PEC rx (mack preserves r11)
        xor r5, r5, r5           ; master NACK (last byte)
        call mack
        call i2c_stop
        cmp r11, r10
        jmp pec_ok, z
        xor r5, r5, r5           ; pec_ok = 0
        jmp report
pec_ok: mov r5, r15              ; pec_ok = 1
report: push r9                  ; data byte 0x3C
        push r5                  ; PEC ok flag
        push r11                 ; received PEC
        ldi r2, 0x5342
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x5344
        push r2
        hlt
; ---- pec_upd: r4=byte, r10=CRC-8 in/out. Clobbers r14. ------------------------
pec_upd:
        xor r10, r10, r4
        ldi r14, 0x0008
pec_lp: mov r11, r10
        shl r10, r10, r15
        and r11, r11, r1         ; Z=0 iff old bit7 was set
        jmp pec_no, z
        xor r10, r10, r3         ; poly 0x07
pec_no: and r10, r10, r12        ; keep 8 bits
        djnz r14, pec_lp
        ret
; ---- i2c_start / repeated start / stop ----------------------------------------
i2c_start:
        ldi r8, 0xC0
        psetr r8
        sleep 200
        ldi r8, 0x40             ; SDA fall while SCL high = START
        psetr r8
        sleep 200
        xor r8, r8, r8           ; SCL low
        psetr r8
        sleep 200
        ret
i2c_rep_start:
        ldi r8, 0x80             ; release SDA, SCL low
        psetr r8
        sleep 200
        ldi r8, 0xC0             ; release SCL
        psetr r8
        sleep 200
        ldi r8, 0x40             ; SDA fall while SCL high = repeated START
        psetr r8
        sleep 200
        xor r8, r8, r8
        psetr r8                 ; SCL low
        sleep 200
        ret
i2c_stop:
        xor r8, r8, r8           ; SDA low, SCL low
        psetr r8
        sleep 150
        ldi r8, 0x40             ; release SCL
        psetr r8
        sleep 200
        ldi r8, 0xC0             ; SDA rise while SCL high = STOP
        psetr r8
        sleep 300                 ; bus-free
        ret
; ---- tx_byte: r13 byte MSB first + ACK clock. Z=1 on ACK. --------------------
tx_byte:
        ldi r14, 0x0008
        shl r13, r13, r14        ; left-align
        ldi r14, 0x0008
tx_lp:  shl r13, r13, r15        ; C = next bit
        call txbit
        djnz r14, tx_lp
        or r8, r8, r7            ; release SDA for ACK
        psetr r8
        sleep 160
        or r8, r8, r6            ; SCL rise
        psetr r8
        sleep 120
        pget r11                 ; sample ACK (SDA low)
        sleep 110
        and r8, r8, r7           ; SCL low
        psetr r8
        sleep 145
        and r11, r11, r7         ; Z=1 iff ACK; last flag-setter before ret
        ret
; ---- txbit: C = data bit, SCL low on entry/exit. Period ~500 cycles. ---------
txbit:  and r8, r8, r6           ; SDA=0, SCL=0
        jmp txb1, c
        jmp txb0
txb1:   or r8, r8, r7            ; SDA=1 (release)
txb0:   psetr r8
        sleep 160
        or r8, r8, r6
        psetr r8                 ; SCL rise
        sleep 185
        and r8, r8, r7
        psetr r8                 ; SCL fall
        sleep 145
        ret
; ---- rx_byte: byte -> r13 -------------------------------------------------------
rx_byte:
        xor r13, r13, r13
        ldi r14, 0x0008
rx_lp:  call rxbit
        djnz r14, rx_lp
        ret
rxbit:  or r8, r8, r7            ; release SDA
        psetr r8
        sleep 160
        or r8, r8, r6
        psetr r8                 ; SCL rise
        sleep 120
        pget r11
        shr r11, r11, r3         ; pin7 -> bit0 (r3=7)
        and r11, r11, r15
        shl r13, r13, r15
        or r13, r13, r11
        sleep 100
        and r8, r8, r7
        psetr r8                 ; SCL fall
        sleep 145
        ret
; ---- mack: r5=1 ACK (SDA low), r5=0 NACK (release) ------------------------------
mack:   and r8, r8, r6           ; SDA low
        cmp r5, r0
        jmp mack_go, nz
        or r8, r8, r7            ; NACK: release SDA
mack_go:
        psetr r8
        sleep 160
        or r8, r8, r6
        psetr r8                 ; SCL rise
        sleep 185
        and r8, r8, r7
        psetr r8                 ; SCL fall
        sleep 145
        ret
