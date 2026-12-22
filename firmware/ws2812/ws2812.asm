; ws2812.asm -- WS2812/NeoPixel TX proof firmware (dev/protocols)
;
; 8 LEDs x GRB = 24 bytes, framebuffer in DRAM (one byte per halfword,
; AUTO_INC stream). Pattern byte[i] = (0x11 + 37*i) & 0xFF.
; Timing @50MHz: bit period 62 cycles (1.24us), T0H 20 (0.40us),
; T1H 40 (0.80us), T0L 42 (0.84us), T1L 22 (0.44us); reset low 60us.
; Byte-boundary period is longer by the DRAM refill overhead (measured
; by the wire decoder; WS2812B period tolerance is +-600ns).
; Pin0 = data out, idle low. Contract: PUSH [24, 0x5753], poll HALT
; 0x00FF, PUSH 0x5754, HLT. r15=1 preserved.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0           ; r0 = 0
        pset 0x00                ; idle low
        ldi r6, 0x00FE
        add r6, r6, r15          ; r6 = 0xFF mask
        ldi r8, 0x0008           ; shift amount 8
; ---- fill DRAM framebuffer -------------------------------------------------
        msr r15, DRAM_CTL        ; AUTO_INC = 1
        msr r0, DRAM_ADDR
        ldi r2, 0x0010
        add r2, r2, r15          ; r2 = 0x11 pattern start
        ldi r5, 0x0024
        add r5, r5, r15          ; r5 = 37 step
        ldi r3, 0x0018           ; 24 bytes
fill:   msr r2, DRAM_DATA
        add r2, r2, r5
        and r2, r2, r6
        djnz r3, fill
; ---- stream frame ----------------------------------------------------------
        msr r0, DRAM_ADDR        ; rewind (turnaround bubble)
        sleep 2999               ; reset/idle low > 50us before frame
        ldi r7, 0x0018           ; byte count
byteloop:
        mrs r4, DRAM_DATA
        and r4, r4, r6
        shl r4, r4, r8           ; byte -> bits[15:8], MSB first via C
        ldi r9, 0x0008           ; bit count
bitloop:
        shl r4, r4, r15          ; C = next bit
        jmp one, c
        pset 0x01                ; T0H = 20 cycles
        sleep 18
        pset 0x00
        sleep 36                 ; T0L completes 62-cycle period
        jmp next
one:    pset 0x01                ; T1H = 40 cycles
        sleep 38
        pset 0x00
        sleep 17                 ; T1L completes 62-cycle period
next:   djnz r9, bitloop
        djnz r7, byteloop
        pset 0x00
        sleep 2999               ; reset low 60us, latches frame
; ---- report + HALT handshake ----------------------------------------------
        ldi r2, 0x0018
        push r2                  ; 24 bytes sent
        ldi r2, 0x5752
        add r2, r2, r15
        push r2                  ; 0x5753 magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15        ; 0x00FF
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x5754
        push r2
        hlt
