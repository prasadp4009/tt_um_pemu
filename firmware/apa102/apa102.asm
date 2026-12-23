; apa102.asm -- APA102 (DotStar) LED TX proof firmware (Wave-2)
;
; Pins: pin2=CLK, pin3=DATA. MSB first, DATA sampled on rising CLK.
; Start frame 32x0, 4 LED frames (111 + 5-bit brightness, then
; Blue, Green, Red bytes), end frame 32x1 (>= n/2 = 2 clocks needed
; for 4 LEDs; datasheet 32 ones sent).
;   LED1: bright 31, B=00 G=00 R=FF (red)
;   LED2: bright 16, B=FF G=00 R=00 (blue)
;   LED3: bright  8, B=00 G=FF R=00 (green)
;   LED4: bright 31, B=12 G=34 R=56
; CLK period exactly 10 cycles intra-byte = 5 MHz @50MHz
; (rise->rise: and+psetr+djnz+shl+jmp+and/or+jmp+psetr+or+psetr).
; Contract: PUSH [4, 0x4150], poll HALT 0x00FF, PUSH 0x4152, HLT.
; r15=1 preserved. r4=byte, r8=pin shadow, r9=counter,
; r11=0xFB clear-CLK, r12=0x04 CLK, r13=0x08 DATA, r14=0xF7 clear-DATA.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        pmask 0x0C               ; pins 2,3
        pset 0x00                ; CLK low, DATA low
        pdir 0x0C                ; drive CLK(2), DATA(3)
        xor r8, r8, r8           ; shadow = 0
        ldi r11, 0x00FA
        add r11, r11, r15        ; 0xFB
        ldi r12, 0x0004
        ldi r13, 0x0008
        ldi r14, 0x00F6
        add r14, r14, r15        ; 0xF7
; ---- start frame: 32 zeros ---------------------------------------------------
        ldi r4, 0x0000
        call send_byte
        ldi r4, 0x0000
        call send_byte
        ldi r4, 0x0000
        call send_byte
        ldi r4, 0x0000
        call send_byte
; ---- LED1: FF 00 00 FF --------------------------------------------------------
        ldi r4, 0x00FE
        add r4, r4, r15          ; 0xFF = 111+31
        call send_byte
        ldi r4, 0x0000
        call send_byte
        ldi r4, 0x0000
        call send_byte
        ldi r4, 0x00FE
        add r4, r4, r15
        call send_byte
; ---- LED2: F0 FF 00 00 --------------------------------------------------------
        ldi r4, 0x00F0           ; 111+16
        call send_byte
        ldi r4, 0x00FE
        add r4, r4, r15
        call send_byte
        ldi r4, 0x0000
        call send_byte
        ldi r4, 0x0000
        call send_byte
; ---- LED3: E8 00 FF 00 --------------------------------------------------------
        ldi r4, 0x00E8           ; 111+8
        call send_byte
        ldi r4, 0x0000
        call send_byte
        ldi r4, 0x00FE
        add r4, r4, r15
        call send_byte
        ldi r4, 0x0000
        call send_byte
; ---- LED4: FF 12 34 56 --------------------------------------------------------
        ldi r4, 0x00FE
        add r4, r4, r15
        call send_byte
        ldi r4, 0x0012
        call send_byte
        ldi r4, 0x0034
        call send_byte
        ldi r4, 0x0056
        call send_byte
; ---- end frame: 32 ones -------------------------------------------------------
        ldi r4, 0x00FE
        add r4, r4, r15
        call send_byte
        ldi r4, 0x00FE
        add r4, r4, r15
        call send_byte
        ldi r4, 0x00FE
        add r4, r4, r15
        call send_byte
        ldi r4, 0x00FE
        add r4, r4, r15
        call send_byte
        pset 0x00                ; CLK low, DATA low
; ---- report + HALT handshake ----------------------------------------------
        ldi r2, 0x0004
        push r2                  ; 4 LEDs
        ldi r2, 0x4150
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x4152
        push r2
        hlt
; ---- send_byte: r4 byte MSB first, CLK period 10 cycles. Clobbers r4,r9. ---
send_byte:
        ldi r9, 0x0008
        shl r4, r4, r9           ; left-align to bits[15:8]
        ldi r9, 0x0008
bitloop:
        shl r4, r4, r15          ; C = next bit, MSB first
        jmp one, c
        and r8, r8, r14          ; DATA=0, CLK=0
        jmp go
one:    or r8, r8, r13           ; DATA=1, CLK=0
        jmp go
go:     psetr r8                 ; DATA set while CLK low
        or r8, r8, r12
        psetr r8                 ; CLK rising: LED samples DATA
        and r8, r8, r11
        psetr r8                 ; CLK falling
        djnz r9, bitloop
        ret
