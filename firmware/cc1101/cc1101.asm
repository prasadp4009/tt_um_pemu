; cc1101.asm -- TI CC1101 register control proof (Wave-3)
;
; Drives the radio chip's SPI register interface (pins 2/3/4/5,
; mode 0, 11 cycles/bit = 4.55 MHz) vs a peer register model --
; NO RF claim. MISO first byte of every transaction = status
; (CHIP_RDYn + state).
; Sequence: strobe SRES 0x30, write IOCFG2 0x00=0x29, write
; FREQ2/1/0 0x0D/0x0E/0x0F = 0x23/0x31/0x3B (FREQ = 915 MHz *
; 65536 / 26 MHz = 2306363 = 0x23313B), write MDMCFG4 0x10=0x8C,
; read status PARTNUM (0x30|0xC0=0xF0, expect 0x00), read status
; VERSION (0x31|0xC0=0xF1, expect 0x14), strobe SRX 0x34.
; Contract: PUSH [partnum, version, 0x4342], poll HALT 0x00FF,
; PUSH 0x4344, HLT. r15=1, r9/r12/r13 SPI constants.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1 (preserve forever)
        pmask 0x2C               ; pin ops touch SCLK(2), MOSI(3), CS#(5)
        pset 0x20                ; idle first: CS#=1, SCLK=0, MOSI=0
        pdir 0x2E                ; then drive SCLK, MOSI, CS# (MISO in)
        xor r0, r0, r0
        ldi r9, 0x0004           ; SCLK mask / shr-by-4
        ldi r12, 0x000C          ; shr-by-12 (MOSI extract)
        ldi r13, 0x0008          ; MOSI mask
        pset 0x00                ; CS# low
        ldi r4, 0x3000        ; SRES strobe
        call spi_byte
        pset 0x20                ; CS# high
        pset 0x00                ; CS# low
        ldi r4, 0x0000        ; write IOCFG2
        call spi_byte
        ldi r4, 0x2900        ; GDO2 config
        call spi_byte
        pset 0x20                ; CS# high
        pset 0x00                ; CS# low
        ldi r4, 0x0D00        ; write FREQ2
        call spi_byte
        ldi r4, 0x2300        ; 915MHz FREQ[23:16]
        call spi_byte
        pset 0x20                ; CS# high
        pset 0x00                ; CS# low
        ldi r4, 0x0E00        ; write FREQ1
        call spi_byte
        ldi r4, 0x3100        ; FREQ[15:8]
        call spi_byte
        pset 0x20                ; CS# high
        pset 0x00                ; CS# low
        ldi r4, 0x0F00        ; write FREQ0
        call spi_byte
        ldi r4, 0x3B00        ; FREQ[7:0]
        call spi_byte
        pset 0x20                ; CS# high
        pset 0x00                ; CS# low
        ldi r4, 0x1000        ; write MDMCFG4
        call spi_byte
        ldi r4, 0x8C00        ; channel BW / data rate
        call spi_byte
        pset 0x20                ; CS# high
        pset 0x00                ; CS# low
        ldi r4, 0xF000        ; read status PARTNUM
        call spi_byte
        ldi r4, 0x0000        ; dummy
        call spi_byte
        pset 0x20                ; CS# high
        mov r8, r5           ; save rx byte
        pset 0x00                ; CS# low
        ldi r4, 0xF100        ; read status VERSION
        call spi_byte
        ldi r4, 0x0000        ; dummy
        call spi_byte
        pset 0x20                ; CS# high
        mov r10, r5           ; save rx byte
        pset 0x00                ; CS# low
        ldi r4, 0x3400        ; SRX strobe
        call spi_byte
        pset 0x20                ; CS# high
        push r8                  ; PARTNUM
        push r10                 ; VERSION
        ldi r2, 0x4342
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15        ; 0x00FF
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x4344
        push r2                  ; magic2
        hlt
; ---- spi_byte: r4 = tx byte << 8; returns r5 = rx byte; CS# managed
; by caller. Mode 0, MSB first, 11 cycles/bit = 4.55 MHz SCLK
; (10 cycles/bit = 5 MHz is below the 11-instruction loop floor:
; extract MOSI 3 + edges/sample/shift 8). SCLK high 8, low 3
; cycles. MISO sampled by pget just after the rising edge; the
; 2-cycle input sync means it reads the bit the slave presented
; at the previous falling edge (mode-0 data is valid before the
; rising edge). Clobbers r1,r2,r3,r4,r7. ----
spi_byte:
        ldi r5, 0x0000           ; rx accumulator
        ldi r7, 0x0008           ; bit count
        shr r1, r4, r12          ; next MOSI bit -> bit3 position
        and r1, r1, r13          ; isolate MOSI (SCLK=0, CS#=0)
        shl r4, r4, r15          ; tx shifter
        psetr r1                 ; MOSI set, SCLK low
bitloop:
        or r2, r1, r9            ; + SCLK
        psetr r2                 ; SCLK rising (slave samples MOSI)
        pget r3                  ; sample MISO (sync-lagged, valid)
        shr r3, r3, r9           ; pin4 -> bit0 (CS#=0 above it)
        shl r5, r5, r15          ; rx <<= 1
        or r5, r5, r3            ; rx |= MISO
        shr r1, r4, r12          ; next MOSI bit
        and r1, r1, r13
        shl r4, r4, r15
        psetr r1                 ; SCLK falling + next MOSI
        djnz r7, bitloop
        ret
