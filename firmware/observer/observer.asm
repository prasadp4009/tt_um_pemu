; =============================================================================
; Tarang-32 Observer capture demo firmware -- hardware trace proof image.
;
; Self-contained (no host command): on GO it runs three phases and halts.
;   Phase A: SPI transfer 0xA53C (mode 0, 1 MHz) with Observer OFF.
;            Cycle delta around the transfer subroutine is recorded.
;   Phase B: Observer configured EDGE both-edges on CS#(5)/SCLK(2)/MOSI(3),
;            OBS_CLR+OBS_EN, same SPI transfer 0xA53C. Cycle delta recorded
;            again -- deltaB must equal deltaA (non-intrusion proof: capture
;            costs the PE zero cycles). OBS_PTR after SPI recorded.
;   Phase C: EDGE mask switched to UART TX pin0 only (no OBS_CLR: entries
;            append), one UART byte 0x55 at 115200 baud (434 cycles/bit,
;            10 pin0 transitions). Observer disabled, final OBS_PTR read.
;   PUSH deltaA, deltaB, ptr_after_spi, ptr_final, 0x0B5E; evt 0; HLT.
;
; Host then reads the trace SRAM over RD_TRACE (cmd 0x07) and verifies:
; timestamps monotonic, CS# fall -> 16 SCLK rising edges with MOSI=0xA53C
; -> CS# rise at entry ptr_after_spi, then 10 UART pin0 edges.
; This is the "debugger's chip" flow: observe a live protocol without
; disturbing it, dump {timestamp,pins} entries afterwards.
;
; Pins: 0=UART TX (idle 1), 2=SCLK, 3=MOSI, 5=CS# (idle 1). PMASK=0x2D.
; SPI bit time 50 cycles (25/25), same loop shape as firmware/spi.
; =============================================================================

; ---- init: R_ONE idiom, pin config, constants -------------------------------
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1 (preserve forever)
        pmask 0x2D               ; pin ops touch pins 0,2,3,5
        pset 0x21                ; idle: UART=1, CS#=1, SCLK=0, MOSI=0
        pdir 0x2D                ; drive UART(0), SCLK(2), MOSI(3), CS#(5)
        xor r0, r0, r0           ; r0 = 0
        ldi r9, 4                ; SCLK bit mask

; ---- Phase A: SPI 0xA53C, Observer OFF --------------------------------------
        mrs r10, CYCLES_LO
        call spi_xfer
        mrs r11, CYCLES_LO
        sub r11, r11, r10        ; r11 = deltaA

; ---- Configure Observer: EDGE both edges on pins 2,3,5 ----------------------
        ldi r6, 0x2C
        msr r6, EDGE_MASK        ; pins 2,3,5
        ldi r6, 0xF0
        msr r6, EDGE_CFG0        ; pin2 both (0x30), pin3 both (0xC0)
        ldi r6, 0x0C
        msr r6, EDGE_CFG1        ; pin5 both (bits[3:2]=11)
        ldi r6, 0x00
        add r6, r6, r15          ; 1 = EDGE
        msr r6, TRIG_MODE        ; write disarms (configure-then-arm)
        ldi r6, 0x04
        add r6, r6, r15          ; 5 = OBS_CLR | OBS_EN
        msr r6, OBS_CTL          ; clear pointer, arm last

; ---- Phase B: same SPI transfer, Observer capturing -------------------------
        mrs r10, CYCLES_LO
        call spi_xfer
        mrs r12, CYCLES_LO
        sub r12, r12, r10        ; r12 = deltaB (must equal deltaA)
        sleep 20                 ; let final commits land (K=6)
        mrs r8, OBS_PTR          ; r8 = entries after SPI segment

; ---- Phase C: UART 0x55 on pin0, entries append -----------------------------
        ldi r6, 0x02
        sub r6, r6, r15          ; 1
        msr r6, EDGE_MASK        ; pin0 only
        ldi r6, 0x02
        add r6, r6, r15          ; 3 = pin0 both edges
        msr r6, EDGE_CFG0
        ; 115200 baud: 434 cycles/bit = pset(1) + sleep 432 (433)
        pset 0x20                ; start bit (UART=0, CS#=1)
        sleep 432
        pset 0x21                ; d0 = 1
        sleep 432
        pset 0x20                ; d1 = 0
        sleep 432
        pset 0x21                ; d2 = 1
        sleep 432
        pset 0x20                ; d3 = 0
        sleep 432
        pset 0x21                ; d4 = 1
        sleep 432
        pset 0x20                ; d5 = 0
        sleep 432
        pset 0x21                ; d6 = 1
        sleep 432
        pset 0x20                ; d7 = 0
        sleep 432
        pset 0x21                ; stop bit
        sleep 432
        sleep 20                 ; let final commit land
        ldi r6, 0x00
        msr r6, OBS_CTL          ; disable capture
        mrs r7, OBS_PTR          ; r7 = final entry count

; ---- report + halt -----------------------------------------------------------
        push r11                 ; deltaA (Observer off)
        push r12                 ; deltaB (Observer on)
        push r8                  ; ptr after SPI
        push r7                  ; ptr final
        ldi r6, 0x0B5E
        push r6                  ; magic
        evt 0
        hlt

; ---- SPI transfer subroutine: 16 bits 0xA53C, mode 0, 50 cycles/bit --------
; Clobbers r1,r2,r4,r7. Pins byte keeps UART=1; CS# low during transfer.
spi_xfer:
        ldi r4, 0xA53C
        ldi r7, 16
        pset 0x01                ; CS# low (UART=1, SCLK=0, MOSI=0)
bit_loop:
        shl r4, r4, r15          ; C = next MOSI bit (MSB first)
        jmp mbit1, c
        ldi r1, 0x00
        add r1, r1, r15          ; 0x01 = UART=1, MOSI=0
        jmp mbitx
mbit1:
        ldi r1, 0x0A
        sub r1, r1, r15          ; 0x09 = UART=1 | MOSI=1
        jmp mbitx
mbitx:
        psetr r1                 ; SCLK=0, MOSI=bit, CS#=0
        sleep 16
        or r2, r1, r9            ; set SCLK bit
        psetr r2                 ; SCLK rising edge
        sleep 20
        psetr r1                 ; SCLK falling edge
        djnz r7, bit_loop
        pset 0x21                ; CS# high, UART idle
        ret
