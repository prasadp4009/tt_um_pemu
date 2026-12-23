; rc5.asm -- RC-5 IR TX proof firmware (Wave-1)
;
; Pin0 = IR LED drive, 36kHz carrier (period 1389 cycles = 36.0kHz,
; high 347 / low 1042, 25% duty). Manchester: bit 1 = space then
; burst, bit 0 = burst then space; half-bit 889us (32 carrier
; cycles), bit 1.778ms = 88936 cycles. Frame 14 bits MSB first:
; S1=1 S2=1 toggle=1 addr=0x05 cmd=0x0C (0x394C).
; Contract: PUSH [0x394C, 0x5242], poll HALT, PUSH 0x5243, HLT.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        pset 0x00                ; idle low (no carrier)
        ldi r8, 0xE530           ; 0x394C << 2, bits at MSB
        ldi r9, 14
bitloop:
        shl r8, r8, r15          ; C = next bit
        jmp one, c
        call burst               ; bit 0: burst then space
        call space_half
        jmp next
one:    call space_half          ; bit 1: space then burst
        call burst
next:   djnz r9, bitloop
        pset 0x00
        ldi r2, 0x394C
        push r2
        ldi r2, 0x5242
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x5242
        add r2, r2, r15
        push r2                  ; 0x5243
        hlt
; ---- burst: 32 carrier cycles, period 1389, high 347 -----------------------
burst:  ldi r10, 32
bloop:  pset 0x01
        sleep 345
        pset 0x00
        sleep 1039
        djnz r10, bloop
        ret
; ---- space_half: ~44476 cycles idle -----------------------------------------
space_half:
        ldi r11, 8
        call chunk5000           ; 40000 cycles
        sleep 4470
        ret
; ---- chunk5000: r11 x 5000 cycles -------------------------------------------
chunk5000:
        sleep 4998
        djnz r11, chunk5000
        ret
