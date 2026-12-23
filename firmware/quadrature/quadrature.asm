; quadrature.asm -- rotary encoder quadrature decode proof (Wave-1)
;
; Peer drives A=pin1, B=pin2 (Gray code, A leads B = CW). Firmware
; polls PGET, converts state s=(B<<1)|A to phase p = s ^ (s>>1),
; delta = (p - prev) & 3: 1 = CW (+1), 3 = CCW (-1). Runs until
; 48 transitions seen (peer: 8 CW detents + 4 CCW detents, one
; transition per 200 cycles). Contract: PUSH [net, transitions,
; 0x5144], poll HALT 0x00FF, PUSH 0x5145, HLT. r15=1 preserved.
        pdir 0x01
        pmask 0x01
        pset 0x01, d=4
        pget r15                 ; r15 = 1 (A=B=0 initially)
        xor r0, r0, r0
        pset 0x00
        xor r8, r8, r8           ; prev phase = 0
        xor r9, r9, r9           ; net count
        xor r10, r10, r10        ; transitions
pollq:  pget r3
        ldi r4, 6
        and r3, r3, r4           ; A,B bits
        shr r3, r3, r15          ; s = (B<<1)|A
        mov r4, r3
        shr r4, r4, r15
        xor r3, r3, r4           ; phase p = s ^ (s>>1)
        cmp r3, r8
        jmp pollq, z             ; no change
        sub r5, r3, r8
        ldi r6, 2
        add r6, r6, r15          ; 3
        and r5, r5, r6           ; delta = (p-prev) & 3
        cmp r5, r15
        jmp cw, z
        cmp r5, r6
        jmp ccw, z
        jmp upd                  ; delta 2 = glitch, count transition only
cw:     add r9, r9, r15
        jmp upd
ccw:    sub r9, r9, r15
upd:    add r10, r10, r15
        mov r8, r3               ; prev = p
        ldi r6, 48
        cmp r10, r6
        jmp pollq, nz
        push r9                  ; net count (+16 expected)
        push r10                 ; transitions (48)
        ldi r2, 0x5144
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x5144
        add r2, r2, r15
        push r2                  ; 0x5145
        hlt
