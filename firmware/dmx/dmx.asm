; dmx.asm -- DMX512 TX proof firmware (dev/protocols)
;
; Universe in DRAM (one slot byte per halfword, AUTO_INC stream):
; start code 0x00 + 24 slots, slot[i] = (17*i) & 0xFF for i=1..24.
; (Firmware streams a counted universe; 512 slots fit the 2KiB DRAM,
; the proof frame uses 24 to keep co-sim traces bounded.)
; Timing @50MHz: bit 200 cycles (4us, 250kbit/s), break low 90us,
; mark-after-break 10us, 8N2 slots LSB first. Two frames sent
; (continuous refresh). Pin0 = DMX out (needs RS-485 transceiver for
; a real bus), idle high (mark). Contract: PUSH [25, 0x444E], poll
; HALT 0x00FF, PUSH 0x4450, HLT. r15=1 preserved.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15
        xor r0, r0, r0
        pset 0x01                ; idle mark
        ldi r6, 0x00FE
        add r6, r6, r15          ; 0xFF mask
; ---- fill DRAM universe ----------------------------------------------------
        msr r15, DRAM_CTL        ; AUTO_INC = 1
        msr r0, DRAM_ADDR
        xor r2, r2, r2           ; start code 0, then 17,34,...
        ldi r5, 0x0010
        add r5, r5, r15          ; step 17
        ldi r3, 0x0018
        add r3, r3, r15          ; 25 slots incl start code
fill:   msr r2, DRAM_DATA
        add r2, r2, r5
        and r2, r2, r6
        djnz r3, fill
; ---- send two frames -------------------------------------------------------
        ldi r13, 0x0002          ; frame count
frameloop:
        msr r0, DRAM_ADDR        ; rewind (turnaround bubble)
        pset 0x00                ; BREAK low
        sleep 4499               ; 90us break (>= 88us)
        pset 0x01                ; MARK after break
        sleep 499                ; 10us MAB (>= 8us)
        ldi r7, 0x0018
        add r7, r7, r15          ; slot count 25
slotloop:
        mrs r4, DRAM_DATA
        and r4, r4, r6
        ldi r9, 0x0008
        pset 0x00                ; start bit, 200 cycles incl loop entry
        sleep 196
bitloop:
        shr r4, r4, r15          ; C = next bit, LSB first
        jmp one, c
        pset 0x00
        sleep 194
        jmp next
one:    pset 0x01
        sleep 194
        jmp next
next:   djnz r9, bitloop
        pset 0x01                ; 2 stop bits (mark), 400 cycles
        sleep 394
        djnz r7, slotloop
        djnz r13, frameloop
        pset 0x01                ; idle mark
; ---- report + HALT handshake ----------------------------------------------
        ldi r2, 0x0018
        add r2, r2, r15
        push r2                  ; 25 slots/frame
        ldi r2, 0x444E
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x4450
        push r2
        hlt
