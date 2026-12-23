; sdspi.asm -- SD card SPI-mode init proof firmware (Wave-2)
;
; Pins: pin2=SCLK, pin3=MOSI, pin4=MISO, pin5=CS#. Mode 0, MSB
; first, SCLK period 128 cycles = 391 kHz (<=400 kHz init limit).
; Sequence vs peer card model:
;   >=74 clocks with CS# high, MOSI high (80 sent)
;   CMD0  40 00 00 00 00 95 -> R1 0x01 (CRC7 0x95)
;   CMD8  48 00 00 01 AA 87 -> R1 0x01 + R7 00 00 01 AA (CRC 0x87)
;   loop: CMD55 77 00 00 00 00 65 -> R1 0x01
;         ACMD41 69 40 00 00 00 77 (HCS) -> R1 0x01, then 0x00
;   (CRC bytes 0x65/0x77 are the correct CRC7s for those frames;
;   only CMD0/CMD8 CRCs are checked by cards in SPI mode.)
; R1 poll: send 0xFF until MISO != 0xFF (peer inserts one 0xFF
; delay byte). CS# high + 8 clocks between commands.
; Contract: PUSH [cmd0_R1, cmd8_R1, R7x4, acmd_attempts, final_R1,
; 0x5344], poll HALT 0x00FF, PUSH 0x5346, HLT. r15=1 preserved.
; r4=tx, r5=rx, r7=attempts, r8=shadow, r9=bit counter,
; r10=saved R1, r11=0xFB, r12=0x04, r13=0x08, r14=0xF7.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        pmask 0x2C               ; pins 2,3,5
        pset 0x28                ; CS# high, MOSI high, SCLK low
        pdir 0x2C                ; drive SCLK(2), MOSI(3), CS#(5)
        ldi r8, 0x28
        ldi r11, 0x00FA
        add r11, r11, r15        ; 0xFB
        ldi r12, 0x0004
        ldi r13, 0x0008
        ldi r14, 0x00F6
        add r14, r14, r15        ; 0xF7
; ---- 80 dummy clocks, CS# high --------------------------------------------------
        ldi r7, 0x000A
init_lp:
        ldi r4, 0x00FE
        add r4, r4, r15          ; 0xFF
        call xfer_byte
        djnz r7, init_lp
; ---- CMD0 ------------------------------------------------------------------------
        ldi r8, 0x08             ; CS# low
        psetr r8
        ldi r4, 0x0040
        call xfer_byte
        ldi r4, 0x0000
        call xfer_byte
        ldi r4, 0x0000
        call xfer_byte
        ldi r4, 0x0000
        call xfer_byte
        ldi r4, 0x0000
        call xfer_byte
        ldi r4, 0x0094
        add r4, r4, r15          ; CRC 0x95
        call xfer_byte
        call poll_r1
        push r5                  ; CMD0 R1 = 0x01
        call cs_high_ff
; ---- CMD8 ------------------------------------------------------------------------
        ldi r8, 0x08
        psetr r8
        ldi r4, 0x0048
        call xfer_byte
        ldi r4, 0x0000
        call xfer_byte
        ldi r4, 0x0000
        call xfer_byte
        ldi r4, 0x0000
        add r4, r4, r15          ; 0x01
        call xfer_byte
        ldi r4, 0x00AA
        call xfer_byte
        ldi r4, 0x0086
        add r4, r4, r15          ; CRC 0x87
        call xfer_byte
        call poll_r1
        push r5                  ; CMD8 R1 = 0x01
        ldi r4, 0x00FE
        add r4, r4, r15
        call xfer_byte
        push r5                  ; R7[0] = 0x00
        ldi r4, 0x00FE
        add r4, r4, r15
        call xfer_byte
        push r5                  ; R7[1] = 0x00
        ldi r4, 0x00FE
        add r4, r4, r15
        call xfer_byte
        push r5                  ; R7[2] = 0x01
        ldi r4, 0x00FE
        add r4, r4, r15
        call xfer_byte
        push r5                  ; R7[3] = 0xAA
        call cs_high_ff
; ---- ACMD41 loop -------------------------------------------------------------------
        xor r7, r7, r7           ; attempts = 0
acmd_lp:
        add r7, r7, r15          ; attempts++
        ldi r8, 0x08             ; CS# low, CMD55
        psetr r8
        ldi r4, 0x0076
        add r4, r4, r15          ; 0x77 CMD55
        call xfer_byte
        ldi r4, 0x0000
        call xfer_byte
        ldi r4, 0x0000
        call xfer_byte
        ldi r4, 0x0000
        call xfer_byte
        ldi r4, 0x0000
        call xfer_byte
        ldi r4, 0x0064
        add r4, r4, r15          ; CRC 0x65
        call xfer_byte
        call poll_r1
        call cs_high_ff
        ldi r8, 0x08             ; CS# low, ACMD41
        psetr r8
        ldi r4, 0x0068
        add r4, r4, r15          ; 0x69 CMD41
        call xfer_byte
        ldi r4, 0x0040           ; HCS bit
        call xfer_byte
        ldi r4, 0x0000
        call xfer_byte
        ldi r4, 0x0000
        call xfer_byte
        ldi r4, 0x0000
        call xfer_byte
        ldi r4, 0x0076
        add r4, r4, r15          ; CRC 0x77
        call xfer_byte
        call poll_r1
        mov r10, r5              ; save ACMD41 R1
        call cs_high_ff
        cmp r10, r0
        jmp acmd_lp, nz          ; still idle (0x01): retry
        push r7                  ; attempts (2)
        push r10                 ; final R1 = 0x00
; ---- report + HALT handshake -------------------------------------------------------
        ldi r2, 0x5344
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x5346
        push r2
        hlt
; ---- cs_high_ff: CS# high + 8 clocks (MOSI high) -----------------------------------
cs_high_ff:
        ldi r8, 0x28
        psetr r8
        ldi r4, 0x00FE
        add r4, r4, r15
        call xfer_byte
        ret
; ---- poll_r1: send FF until rx != FF (max 8). R1 -> r5. Clobbers r2,r3,r4,r9. -----
poll_r1:
        ldi r2, 0x0008
poll_lp:
        ldi r4, 0x00FE
        add r4, r4, r15
        call xfer_byte
        ldi r3, 0x00FE
        add r3, r3, r15          ; 0xFF
        cmp r5, r3
        jmp poll_done, nz
        djnz r2, poll_lp
poll_done:
        ret
; ---- xfer_byte: r4=tx -> r5=rx, mode 0, period 128 cycles. Clobbers r3,r4,r9. ---
xfer_byte:
        ldi r9, 0x0008
        shl r4, r4, r9
        xor r5, r5, r5
        ldi r9, 0x0008
bitloop:
        shl r4, r4, r15
        jmp one, c
        and r8, r8, r14          ; MOSI=0
        jmp go
one:    or r8, r8, r13           ; MOSI=1
go:     psetr r8                 ; MOSI set, SCLK low
        sleep 56
        or r8, r8, r12
        psetr r8                 ; SCLK rising
        sleep 56
        pget r3
        shr r3, r3, r12          ; pin4 -> bit0
        and r3, r3, r15
        shl r5, r5, r15
        or r5, r5, r3
        and r8, r8, r11
        psetr r8                 ; SCLK falling
        djnz r9, bitloop
        ret
