; wiegand.asm -- Wiegand 26-bit TX proof firmware (Wave-1)
;
; Pin0 = D0, pin1 = D1, both idle high. Bit 0 pulses D0 low, bit 1
; pulses D1 low; pulse low 50us = 2500 cycles, start-to-start
; interval 250us = 12500 cycles. Frame: even parity, facility 0x2A
; (8 bits), card 0x1234 (16 bits), odd parity -- parity computed in
; firmware (even over facility+card[15:12], odd over card[11:0]).
; Contract: PUSH [0x2A, 0x1234, 0x5747], poll HALT, PUSH 0x5748, HLT.
        pdir 0x03
        pmask 0x03
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        pset 0x03                ; both lines idle high
; ---- parity computation -----------------------------------------------------
        ldi r12, 0x2A            ; facility
        ldi r13, 0x1234          ; card
        mov r8, r12
        ldi r14, 4
        shl r8, r8, r14          ; facility << 4
        mov r9, r13
        ldi r14, 12
        shr r9, r9, r14          ; card[15:12]
        or r8, r8, r9            ; first 12 data bits
        call parity              ; r10 = parity of first 12 (even-parity bit)
        mov r11, r10             ; even parity bit
        mov r8, r13
        ldi r14, 4
        shl r8, r8, r14
        shr r8, r8, r14          ; card[11:0]
        call parity
        xor r10, r10, r15        ; odd parity bit = 1 ^ parity
        mov r9, r10              ; odd parity bit (saved in r9 for now)
; ---- assemble frame hi (10 bits) / lo (16 bits) ----------------------------
; lo = (card << 1) | odd ; hi = (even << 9) | (facility << 1) | card[15]
        mov r8, r13
        add r8, r8, r8
        or r8, r8, r9            ; lo in r8 -> save r10
        mov r10, r8
        mov r8, r12
        add r8, r8, r8           ; facility << 1
        mov r9, r13
        ldi r14, 14
        add r14, r14, r15        ; shift amount 15
        shr r9, r9, r14          ; card[15]
        or r8, r8, r9
        mov r9, r11
        ldi r14, 8
        add r14, r14, r15        ; shift amount 9
        shl r9, r9, r14          ; even << 9
        or r8, r8, r9            ; hi 10 bits in r8
; ---- transmit hi 10 bits then lo 16 bits, MSB first ------------------------
        ldi r14, 6
        shl r8, r8, r14          ; hi -> bits[15:6]
        ldi r9, 10
        call send_bits
        mov r8, r10
        ldi r9, 16
        call send_bits
        pset 0x03
        push r12                 ; facility
        push r13                 ; card
        ldi r2, 0x5746
        add r2, r2, r15
        push r2                  ; 0x5747 magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x5748
        push r2
        hlt
; ---- parity: r8 = value (up to 12 bits) -> r10 = xor of bits --------------
parity: xor r10, r10, r10
ploop:  shr r8, r8, r15
        jmp pset1, c
        jmp pnext
pset1:  xor r10, r10, r15
pnext:  cmp r8, r0
        jmp ploop, nz
        ret
; ---- send_bits: r8 = bits at MSB, r9 = count ------------------------------
; low 2500 exact, start-to-start 12500 exact within a call
send_bits:
bitloop:
        shl r8, r8, r15          ; C = next bit
        jmp one, c
        pset 0x02                ; D0 low (bit 0)
        jmp lowwait
one:    pset 0x01                ; D1 low (bit 1)
        mov r14, r14             ; equalize paths
lowwait:
        sleep 2497               ; low total 2500
        pset 0x03                ; idle high
        sleep 4997
        sleep 4997
        djnz r9, bitloop
        ret
