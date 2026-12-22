; sent.asm -- SENT (SAE J2716) TX proof firmware (Wave-1)
;
; Pin0 = SENT signal, idle high. Tick = 3us = 150 cycles. Frame:
; sync 56 ticks, status nibble 0x5, data nibbles A B C, CRC-4 nibble,
; pause 24 ticks. Nibble pulse = 12+n ticks falling-to-falling,
; low time ~5 ticks (744 cycles). CRC-4: poly x^4+x^3+x^2+1, seed 5,
; over data nibbles only, augmented with a zero nibble (J2716);
; computed in firmware via the table-step LFSR (table[x] = x advanced
; 4 zero-bit shifts, crc = table[crc] XOR nibble).
; Contract: PUSH [0x5ABC, crc, 0x5345], poll HALT, PUSH 0x5346, HLT.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        pset 0x01                ; idle high
; ---- CRC over data nibbles A,B,C + zero augmentation -----------------------
        ldi r8, 4
        add r8, r8, r15          ; crc seed = 5
        ldi r4, 10
        call crc_nibble          ; A
        ldi r4, 10
        add r4, r4, r15
        call crc_nibble          ; B
        ldi r4, 12
        call crc_nibble          ; C
        xor r4, r4, r4
        call crc_nibble          ; zero augmentation nibble
        mov r13, r8
        ldi r6, 12
        add r13, r13, r6         ; r13 = CRC pulse ticks (12+crc)
        ldi r12, 4
        add r12, r12, r15        ; r12 = 5 (low ticks)
; ---- transmit: each caller setup is exactly 2 insns + call -----------------
        ldi r10, 56
        add r10, r10, r0
        call send_pulse          ; sync 56 ticks
        ldi r10, 16
        add r10, r10, r15
        call send_pulse          ; status 0x5 -> 17 ticks
        ldi r10, 22
        add r10, r10, r0
        call send_pulse          ; data A -> 22 ticks
        ldi r10, 22
        add r10, r10, r15
        call send_pulse          ; data B -> 23 ticks
        ldi r10, 24
        add r10, r10, r0
        call send_pulse          ; data C -> 24 ticks
        mov r10, r13
        add r10, r10, r0
        call send_pulse          ; CRC nibble
        ldi r10, 24
        add r10, r10, r0
        call send_pulse          ; pause 24 ticks
        mov r10, r10             ; 3-cycle filler = caller setup + call
        mov r10, r10
        mov r10, r10
        pset 0x00                ; final falling edge ends pause pulse
        sleep 742
        pset 0x01                ; idle high
; ---- report + HALT handshake ----------------------------------------------
        ldi r2, 0x5ABC
        push r2
        push r8                  ; CRC nibble
        ldi r2, 0x5344
        add r2, r2, r15
        push r2                  ; 0x5345 magic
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
; ---- send_pulse: r10 = ticks, falling-to-falling = 150*r10 exact ---------
send_pulse:
        pset 0x00
        sleep 742                ; low = 744 cycles (~5 ticks)
        pset 0x01
        sub r11, r10, r12        ; high ticks = ticks - 5
ticklp: sleep 148                ; 149 + djnz = 150 cycles per tick
        djnz r11, ticklp
        ret
; ---- crc_nibble: r4 = nibble, r8 = crc in/out, clobbers r5,r6,r7 ----------
crc_nibble:
        ldi r7, 4
crclp:  mov r5, r8
        ldi r6, 8
        and r5, r5, r6           ; feedback = crc bit3
        add r8, r8, r8           ; crc <<= 1
        ldi r6, 14
        add r6, r6, r15
        and r8, r8, r6           ; crc &= 0xF
        cmp r5, r0
        jmp noxor, z
        ldi r6, 12
        add r6, r6, r15          ; poly low bits 0xD
        xor r8, r8, r6
noxor:  djnz r7, crclp
        xor r8, r8, r4           ; crc = table[crc] XOR nibble
        ret
