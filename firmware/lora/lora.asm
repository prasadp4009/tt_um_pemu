; lora.asm -- Semtech SX127x (LoRa) register control proof (Wave-3)
;
; Drives the radio chip's SPI register interface (pins 2/3/4/5,
; mode 0, 11 cycles/bit = 4.55 MHz). Register transactions vs a
; peer register model -- NO RF claim.
; Sequence: read RegVersion 0x42 (expect 0x12), write RegOpMode
; 0x01=0x80 (LoRa sleep), write RegFrfMsb/Mid/Lsb 0x06/07/08 =
; 0xE4/0xC0/0x00 (Frf = 915 MHz / 61.035 Hz = 0xE4C000), write
; RegPaConfig 0x09=0x8F, read back RegOpMode (expect 0x80).
; SPI addr byte: write = addr|0x80, read = addr&0x7F.
; Contract: PUSH [version, opmode_readback, 0x4C52], poll HALT
; 0x00FF, PUSH 0x4C54, HLT. r15=1, r9/r12/r13 SPI constants.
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
        ldi r4, 0x4200        ; read RegVersion
        call spi_byte
        ldi r4, 0x0000        ; dummy
        call spi_byte
        pset 0x20                ; CS# high
        mov r8, r5           ; save rx byte
        pset 0x00                ; CS# low
        ldi r4, 0x8100        ; write RegOpMode
        call spi_byte
        ldi r4, 0x8000        ; LoRa + sleep
        call spi_byte
        pset 0x20                ; CS# high
        pset 0x00                ; CS# low
        ldi r4, 0x8600        ; write RegFrfMsb
        call spi_byte
        ldi r4, 0xE400        ; 915MHz Frf[23:16]
        call spi_byte
        pset 0x20                ; CS# high
        pset 0x00                ; CS# low
        ldi r4, 0x8700        ; write RegFrfMid
        call spi_byte
        ldi r4, 0xC000        ; Frf[15:8]
        call spi_byte
        pset 0x20                ; CS# high
        pset 0x00                ; CS# low
        ldi r4, 0x8800        ; write RegFrfLsb
        call spi_byte
        ldi r4, 0x0000        ; Frf[7:0]
        call spi_byte
        pset 0x20                ; CS# high
        pset 0x00                ; CS# low
        ldi r4, 0x8900        ; write RegPaConfig
        call spi_byte
        ldi r4, 0x8F00        ; PA_BOOST, max power
        call spi_byte
        pset 0x20                ; CS# high
        pset 0x00                ; CS# low
        ldi r4, 0x0100        ; read RegOpMode
        call spi_byte
        ldi r4, 0x0000        ; dummy
        call spi_byte
        pset 0x20                ; CS# high
        mov r10, r5           ; save rx byte
        push r8                  ; RegVersion
        push r10                 ; RegOpMode readback
        ldi r2, 0x4C52
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15        ; 0x00FF
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x4C54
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
