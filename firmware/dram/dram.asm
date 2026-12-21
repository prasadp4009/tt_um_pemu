; dram.asm -- data RAM window proof firmware (dev/data-ram, Stage 1)
;
; Exercises the DRAM sreg window the way the Stage-2 consumers will
; (CAN payload buffer / USB packet buffer): sequential auto-increment
; store stream, sequential load stream with checksum, verify stream,
; wrap-around stream, random access with AUTO_INC off. Respects the
; documented write->read turnaround bubble (MSR DRAM_ADDR rewind between
; streams). See docs/isa_dram_addendum.md.
;
; Contract (same shape as ubproof): runs the test, PUSHes result words
;   [mismatch_count, sum, xor_checksum, 0xD2A4]
; then polls RX for the 0x00FF HALT command, PUSHes 0xD2A6, HLTs.
; PASS on hardware = mismatch_count 0 and sum 0x7F80.
;
; Registers: r15=1 (R_ONE), r0=0, r1 scratch, r2 value/expected,
; r3 loop counter, r4 read data, r5 xor checksum, r6 sum,
; r7 mismatch count, r14 HALT constant.
;
; Pattern: mem[i] = 0x5A00 + i for i in 0..255 (halfword addresses).
; Expected sum = 256*0x5A00 + (0+...+255) = 0x7F80 (mod 2^16).

; ---- init: R_ONE idiom (same as ubproof) ----------------------------------
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1 (preserve forever)
        xor r0, r0, r0           ; r0 = 0
        xor r5, r5, r5           ; xor checksum = 0
        xor r6, r6, r6           ; sum = 0
        xor r7, r7, r7           ; mismatch count = 0

; ---- phase 1: sequential store stream, 256 halfwords at 0x000 -------------
        msr r15, DRAM_CTL        ; AUTO_INC = 1
        msr r0, DRAM_ADDR        ; addr = 0
        ldi r2, 0x5A00           ; value
        ldi r3, 0x0100           ; count = 256
fill:   msr r2, DRAM_DATA        ; mem[addr++] = value
        add r2, r2, r15
        djnz r3, fill
        pset 0x03, d=2           ; pin marker: fill done

; ---- phase 2: sequential load stream + checksum ----------------------------
        msr r0, DRAM_ADDR        ; rewind (also the turnaround bubble)
        ldi r3, 0x0100
sumlp:  mrs r4, DRAM_DATA        ; r4 = mem[addr++]
        xor r5, r5, r4
        add r6, r6, r4
        djnz r3, sumlp
        pset 0x05, d=2           ; pin marker: checksum done

; ---- phase 3: verify stream against regenerated pattern --------------------
        msr r0, DRAM_ADDR
        ldi r2, 0x5A00           ; expected
        ldi r3, 0x0100
verlp:  mrs r4, DRAM_DATA
        cmp r4, r2
        jmp verok, z
        add r7, r7, r15          ; mismatch++
verok:  add r2, r2, r15
        djnz r3, verlp
        pset 0x09, d=2           ; pin marker: verify done

; ---- phase 4: wrap-around stream at 0x3FE ----------------------------------
        ldi r1, 0x03FE
        msr r1, DRAM_ADDR
        ldi r2, 0xC100
        msr r2, DRAM_DATA        ; mem[0x3FE] = C100
        add r2, r2, r15
        msr r2, DRAM_DATA        ; mem[0x3FF] = C101
        add r2, r2, r15
        msr r2, DRAM_DATA        ; mem[0x000] = C102 (wrap; clobbers pattern[0])
        add r2, r2, r15
        msr r2, DRAM_DATA        ; mem[0x001] = C103
        ldi r1, 0x03FE
        msr r1, DRAM_ADDR        ; rewind (turnaround bubble)
        ldi r2, 0xC100
        ldi r3, 0x0004
wraplp: mrs r4, DRAM_DATA
        cmp r4, r2
        jmp wrapok, z
        add r7, r7, r15
wrapok: add r2, r2, r15
        djnz r3, wraplp

; ---- phase 5: random access, AUTO_INC off, read-after-write ----------------
        msr r0, DRAM_CTL         ; AUTO_INC = 0
        ldi r1, 0x0124
        msr r1, DRAM_ADDR        ; addr = 0x124 (even half)
        ldi r2, 0x9ABC
        msr r2, DRAM_DATA        ; mem[0x124] = 9ABC
        mrs r4, DRAM_DATA        ; read-after-write same addr (write-through)
        cmp r4, r2
        jmp raok, z
        add r7, r7, r15
raok:   ldi r1, 0x0026
        msr r1, DRAM_ADDR        ; addr = 0x026 (inside pattern range)
        mrs r4, DRAM_DATA        ; pattern value 0x5A00+0x26 = 0x5A26
        ldi r2, 0x5A26
        cmp r4, r2
        jmp raok2, z
        add r7, r7, r15
raok2:  pset 0x11, d=2           ; pin marker: all phases done

; ---- sum self-check ----------------------------------------------------------
        ldi r2, 0x7F80
        cmp r6, r2
        jmp sumok, z
        add r7, r7, r15
sumok:

; ---- report + HALT handshake -------------------------------------------------
        push r7                  ; mismatch count (expect 0)
        push r6                  ; sum (expect 0x7F80)
        push r5                  ; xor checksum
        ldi r2, 0xD2A4
        push r2                  ; magic: test complete
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15        ; r14 = 0x00FF
        cmp r4, r14
        jmp poll, nz             ; ignore non-HALT words
        ldi r2, 0xD2A6
        push r2                  ; magic: halt ack
        hlt
