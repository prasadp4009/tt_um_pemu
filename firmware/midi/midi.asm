; midi.asm -- MIDI TX proof firmware (dev/protocols)
;
; 31250 baud 8N1, bit = 1600 cycles @50MHz exactly, LSB first,
; idle high. Sends Note On (90 3C 64) then Note Off (80 3C 40),
; channel 1, middle C. Pin0 = MIDI TX (current-loop opto driver
; external for a real port). Contract: PUSH [6, 0x4D49], poll HALT
; 0x00FF, PUSH 0x4D4A, HLT. r15=1 preserved.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15
        xor r0, r0, r0
        pset 0x01                ; idle high
        ldi r4, 0x0090
        call send_byte
        ldi r4, 0x003C
        call send_byte
        ldi r4, 0x0064
        call send_byte
        ldi r4, 0x0080
        call send_byte
        ldi r4, 0x003C
        call send_byte
        ldi r4, 0x0040
        call send_byte
        pset 0x01
; ---- report + HALT handshake ----------------------------------------------
        ldi r2, 0x0006
        push r2                  ; 6 bytes sent
        ldi r2, 0x4D48
        add r2, r2, r15
        push r2                  ; 0x4D49 magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x4D4A
        push r2
        hlt
; ---- send_byte: r4 = byte, clobbers r4,r9 ----------------------------------
send_byte:
        ldi r9, 0x0008
        pset 0x00                ; start bit, 1600 cycles incl loop entry
        sleep 1596
bitloop:
        shr r4, r4, r15          ; C = next bit, LSB first
        jmp one, c
        pset 0x00
        sleep 1594
        jmp next
one:    pset 0x01
        sleep 1594
        jmp next
next:   djnz r9, bitloop
        pset 0x01                ; stop bit
        sleep 1598
        ret
