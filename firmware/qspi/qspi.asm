; qspi.asm -- QSPI quad-output fast read proof firmware (Wave-2)
;
; Pin mapping: pin2=CLK, pin5=CS#, IO0=pin3, IO1=pin4, IO2=pin0,
; IO3=pin1. Command 0x6B (Quad Output Fast Read) + 24-bit address
; 0x001000 sent 1-bit on IO0 MSB first, 8 dummy clocks (IO lines
; released), then 4 data bytes read quad (nibble per clock, IO3..IO0
; = nibble bits 3..0, high nibble first) from the peer flash model.
; CLK period ~100 cycles = 500 kHz (mode 0: data sampled on rising
; edge, peer changes IO on falling edge).
; Contract: PUSH [data0..data3, 0x5152], poll HALT 0x00FF,
; PUSH 0x5154, HLT. r15=1 preserved. r8=pin shadow, r4=tx, r5=rx,
; r6=nibble, r9=counter, r12=2, r13=3, r14=4 (shift amounts).
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        pmask 0x3F               ; pins 0..5
        pset 0x20                ; CS# high, CLK low, IO0 low (pre-drive)
        pdir 0x2C                ; drive CLK(2), IO0(3), CS#(5)
        ldi r8, 0x20             ; shadow: CS#=1
        ldi r12, 0x0002
        ldi r13, 0x0002
        add r13, r13, r15        ; r13 = 3
        ldi r14, 0x0004
        sleep 50
        ldi r8, 0x00             ; CS# low, CLK low
        psetr r8
        sleep 50
        ldi r4, 0x006A
        add r4, r4, r15          ; 0x6B quad output fast read
        call send_byte
        ldi r4, 0x0000           ; addr[23:16]
        call send_byte
        ldi r4, 0x0010           ; addr[15:8] -> 0x001000
        call send_byte
        ldi r4, 0x0000           ; addr[7:0]
        call send_byte
; ---- 8 dummy clocks, IO lines released --------------------------------------
        pdir 0x24                ; drive only CLK(2), CS#(5)
        ldi r9, 0x0008
dummy:  call clock_pulse
        djnz r9, dummy
; ---- 4 quad data bytes -------------------------------------------------------
        call read_byte
        push r5
        call read_byte
        push r5
        call read_byte
        push r5
        call read_byte
        push r5
        ldi r8, 0x20             ; CS# high, CLK low
        psetr r8
        sleep 50
; ---- report + HALT handshake ----------------------------------------------
        ldi r2, 0x5152
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x5154
        push r2
        hlt
; ---- clock_pulse: one CLK period ~100 cycles, r8 shadow (CLK bit) ----------
clock_pulse:
        sleep 40
        or r8, r8, r14           ; CLK=1 (r14=4 = CLK mask)
        psetr r8                 ; rising edge
        sleep 40
        ldi r7, 0x00FA
        add r7, r7, r15          ; 0xFB clear-CLK mask
        and r8, r8, r7
        psetr r8                 ; falling edge
        ret
; ---- send_byte: r4 byte 1-bit on IO0 (pin3) MSB first, clobbers r4,r7,r9 ---
send_byte:
        ldi r13, 0x0008
        shl r4, r4, r13          ; left-align (r13 restored by caller paths)
        ldi r9, 0x0008
sb_lp:  shl r4, r4, r15          ; C = next bit
        jmp sb_one, c
        ldi r7, 0x00F6
        add r7, r7, r15          ; 0xF7 clear-IO0 mask
        and r8, r8, r7           ; IO0=0, CLK=0
        jmp sb_go
sb_one: ldi r7, 0x0008
        or r8, r8, r7            ; IO0=1, CLK=0
sb_go:  psetr r8
        sleep 40
        ldi r7, 0x0004
        or r8, r8, r7
        psetr r8                 ; CLK rising: flash samples IO0
        sleep 40
        ldi r7, 0x00FA
        add r7, r7, r15
        and r8, r8, r7
        psetr r8                 ; CLK falling
        djnz r9, sb_lp
        ldi r13, 0x0002
        add r13, r13, r15        ; restore shift amount 3
        ret
; ---- read_byte: 2 quad nibbles -> r5, clobbers r3,r6,r7 ---------------------
read_byte:
        call read_nibble
        shl r6, r6, r14          ; high nibble (r14=4)
        mov r5, r6
        call read_nibble
        or r5, r5, r6            ; low nibble
        ret
; ---- read_nibble: one quad clock, nibble -> r6 ------------------------------
; IO0=pin3, IO1=pin4, IO2=pin0, IO3=pin1.
read_nibble:
        sleep 30
        ldi r7, 0x0004
        or r8, r8, r7
        psetr r8                 ; CLK rising: sample IO3..IO0
        sleep 15                 ; settle past 2-cycle input sync
        pget r3
        mov r6, r3
        shr r6, r6, r13          ; pin3 -> bit0 (IO0), r13=3
        and r6, r6, r15
        mov r7, r3
        shr r7, r7, r14          ; pin4 -> bit0 (IO1), r14=4
        and r7, r7, r15
        shl r7, r7, r15
        or r6, r6, r7
        mov r7, r3
        and r7, r7, r15          ; pin0 (IO2)
        shl r7, r7, r12          ; -> bit2, r12=2
        or r6, r6, r7
        mov r7, r3
        shr r7, r7, r15          ; pin1 -> bit0 (IO3)
        and r7, r7, r15
        shl r7, r7, r13          ; -> bit3
        or r6, r6, r7
        ldi r7, 0x00FA
        add r7, r7, r15
        and r8, r8, r7
        psetr r8                 ; CLK falling: peer presents next nibble
        sleep 25
        ret
