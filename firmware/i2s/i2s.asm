; i2s.asm -- I2S TX proof firmware (Wave-2)
;
; Philips I2S, 16-bit stereo. Pins: pin2=BCLK, pin0=WS (LRCLK,
; low=left, high=right), pin3=SD. BCLK period ~35 cycles
; (50MHz/35 = 1.43 MHz), 16 BCLK per channel, WS period 32 BCLK
; (44.6 kHz frame rate vs 44.1 kHz nominal). Data MSB first; SD and
; WS change while BCLK is low (on the falling-edge side), receiver
; samples SD on rising BCLK. 1-BCLK delay after WS edge: the first
; BCLK cell after a WS transition carries the previous channel's
; LSB, then MSB..bit1 follow under the new WS level (standard I2S
; offset) -- so each channel call sends bits[15:1] under its WS
; level, toggles WS, and sends bit0 as the next channel's delay cell.
; Frames: L=0x1234 R=0x5678, L=0x9ABC R=0xDEF0, preceded by one
; dummy delay cell (WS low, SD=0).
; Contract: PUSH [0x1234, 0x5678, 0x9ABC, 0xDEF0, 0x4932],
; poll HALT 0x00FF, PUSH 0x4934, HLT. r15=1 preserved.
; r4=sample, r5=WS level, r6=SD bit, r8=pin shadow, r9=counter.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        pmask 0x0D               ; pins 0,2,3
        pset 0x00                ; WS=0 (left), BCLK=0, SD=0
        pdir 0x0D                ; drive WS(0), BCLK(2), SD(3)
        xor r5, r5, r5           ; WS = 0 (left)
        xor r6, r6, r6           ; dummy delay cell SD=0
        call cell
        ldi r4, 0x1234
        call channel             ; L1, ends WS=1 with L1 LSB cell
        ldi r4, 0x5678
        call channel             ; R1, ends WS=0
        ldi r4, 0x9ABC
        call channel             ; L2, ends WS=1
        ldi r4, 0xDEF0
        call channel             ; R2, ends WS=0 with R2 LSB cell
        pset 0x00                ; BCLK low, WS low, SD low
; ---- report + HALT handshake ----------------------------------------------
        ldi r2, 0x1234
        push r2
        ldi r2, 0x5678
        push r2
        ldi r2, 0x9ABC
        push r2
        ldi r2, 0xDEF0
        push r2
        ldi r2, 0x4932
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x4934
        push r2
        hlt
; ---- channel: r4=sample, r5=WS level in/out (toggles at LSB cell) ----------
; Sends bits[15:1] under r5, then toggles WS and sends bit0.
; Clobbers r4,r6,r8,r9. Delay cell for this channel was already sent.
channel:
        ldi r9, 0x000E
        add r9, r9, r15          ; 15 bits (ldi even-only)
ch_lp:  shl r4, r4, r15          ; C = next bit, MSB first
        jmp ch_one, c
        xor r6, r6, r6
        jmp ch_go
ch_one: mov r6, r15
ch_go:  call cell
        djnz r9, ch_lp
        xor r5, r5, r15          ; WS toggles for LSB / next delay cell
        shl r4, r4, r15          ; C = bit0
        jmp ch_l1, c
        xor r6, r6, r6
        jmp ch_lgo
ch_l1:  mov r6, r15
ch_lgo: call cell
        ret
; ---- cell: one BCLK period ~35 cycles. r5=WS, r6=SD. Clobbers r7,r8. -------
cell:   mov r8, r5               ; WS -> pin0
        cmp r6, r0
        jmp cell_sd0, z
        ldi r7, 0x0008
        or r8, r8, r7            ; SD -> pin3
cell_sd0:
        psetr r8                 ; WS/SD set while BCLK low
        sleep 7
        ldi r7, 0x0004
        or r8, r8, r7
        psetr r8                 ; BCLK rising: receiver samples SD/WS
        sleep 7
        ldi r7, 0x00FA
        add r7, r7, r15          ; 0xFB clear-BCLK mask
        and r8, r8, r7
        psetr r8                 ; BCLK falling: WS/SD may change after this
        ret
