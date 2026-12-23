; spiflash.asm -- SPI NOR flash proof firmware (Wave-2)
;
; Pins: pin2=SCLK, pin3=MOSI, pin4=MISO, pin5=CS#. Mode 0
; (CPOL=0, CPHA=0), MSB first, SCLK period ~14 cycles = 3.6 MHz
; (bit-bang loop bound; flash itself is rated far faster).
;   JEDEC ID: CS# low, cmd 0x9F, read 3 bytes (peer: EF 40 18
;             = Winbond W25Q128), CS# high.
;   Read:     CS# low, cmd 0x03, addr 0x001000, read 4 bytes
;             (peer: DE AD BE EF), CS# high.
; MISO is presented by the peer on SCLK falling edges / CS# fall,
; so it is stable well before the sampling point after SCLK rise
; (2-cycle input sync accounted).
; Contract: PUSH [EF,40,18, DE,AD,BE,EF, 0x5346], poll HALT
; 0x00FF, PUSH 0x5348, HLT. r15=1 preserved.
; r4=tx, r5=rx, r8=pin shadow, r9=counter, r11=0xFB, r12=0x04,
; r13=0x08, r14=0xF7.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        pmask 0x2C               ; pins 2,3,5
        pset 0x20                ; CS# high, SCLK low, MOSI low
        pdir 0x2C                ; drive SCLK(2), MOSI(3), CS#(5)
        ldi r8, 0x20             ; shadow: CS#=1
        ldi r11, 0x00FA
        add r11, r11, r15        ; 0xFB clear-SCLK
        ldi r12, 0x0004          ; SCLK mask
        ldi r13, 0x0008          ; MOSI mask
        ldi r14, 0x00F6
        add r14, r14, r15        ; 0xF7 clear-MOSI
        sleep 20
; ---- JEDEC ID 0x9F -------------------------------------------------------------
        ldi r8, 0x00             ; CS# low
        psetr r8
        sleep 10
        ldi r4, 0x009E
        add r4, r4, r15          ; 0x9F
        call xfer_byte
        ldi r4, 0x00FE
        add r4, r4, r15          ; 0xFF dummy
        call xfer_byte
        push r5                  ; manufacturer EF
        ldi r4, 0x00FE
        add r4, r4, r15
        call xfer_byte
        push r5                  ; type 40
        ldi r4, 0x00FE
        add r4, r4, r15
        call xfer_byte
        push r5                  ; capacity 18
        ldi r8, 0x20             ; CS# high
        psetr r8
        sleep 20
; ---- Read 0x03 addr 0x001000 ----------------------------------------------------
        ldi r8, 0x00
        psetr r8
        sleep 10
        ldi r4, 0x0002
        add r4, r4, r15          ; 0x03 read
        call xfer_byte
        ldi r4, 0x0000           ; addr[23:16]
        call xfer_byte
        ldi r4, 0x0010           ; addr[15:8]
        call xfer_byte
        ldi r4, 0x0000           ; addr[7:0]
        call xfer_byte
        ldi r4, 0x00FE
        add r4, r4, r15
        call xfer_byte
        push r5                  ; DE
        ldi r4, 0x00FE
        add r4, r4, r15
        call xfer_byte
        push r5                  ; AD
        ldi r4, 0x00FE
        add r4, r4, r15
        call xfer_byte
        push r5                  ; BE
        ldi r4, 0x00FE
        add r4, r4, r15
        call xfer_byte
        push r5                  ; EF
        ldi r8, 0x20
        psetr r8                 ; CS# high
        sleep 20
; ---- report + HALT handshake ---------------------------------------------------
        ldi r2, 0x5346
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x5348
        push r2
        hlt
; ---- xfer_byte: r4=tx -> r5=rx, mode 0, period ~14 cycles ----------------------
; Clobbers r3,r4,r9. MISO pin4.
xfer_byte:
        ldi r9, 0x0008
        shl r4, r4, r9           ; left-align tx
        xor r5, r5, r5           ; rx = 0
        ldi r9, 0x0008
bitloop:
        shl r4, r4, r15          ; C = MOSI bit, MSB first
        jmp one, c
        and r8, r8, r14          ; MOSI=0, SCLK=0
        jmp go
one:    or r8, r8, r13           ; MOSI=1, SCLK=0
go:     psetr r8
        or r8, r8, r12
        psetr r8                 ; SCLK rising: flash samples MOSI
        pget r3                  ; sample MISO (stable since falling edge)
        shr r3, r3, r12          ; pin4 -> bit0 (r12=4)
        and r3, r3, r15
        shl r5, r5, r15
        or r5, r5, r3
        and r8, r8, r11
        psetr r8                 ; SCLK falling: flash presents next MISO bit
        djnz r9, bitloop
        ret
