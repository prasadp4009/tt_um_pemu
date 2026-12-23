; hd44780.asm -- HD44780 4-bit LCD proof firmware (Wave-2)
;
; Pins: RS=pin0, E=pin1, D4=pin2, D5=pin3, D6=pin4, D7=pin5
; (R/W tied low externally, write-only). Init by instruction:
; wait >=15 ms, nibble 0x3, wait >=4.1 ms, 0x3, wait >=100 us,
; 0x3, 0x2 (enter 4-bit), then bytes 0x28 (4-bit,2-line,5x8),
; 0x0C (display on), 0x06 (entry increment), 0x01 (clear, then
; >=1.52 ms wait), then data RS=1: 'H' 0x48, 'i' 0x69.
; E pulse ~51 cycles = 1.02 us (>= 450 ns spec), RS/data setup
; 25 cycles before E rise, data held through E fall.
; Byte execution wait 1900+ cycles (~40 us) after each byte.
; Contract: PUSH [0x4869, 0x4844], poll HALT 0x00FF, PUSH 0x4846,
; HLT. r15=1 preserved. r4=nibble/byte, r5=RS, r8=shadow,
; r9=wait count, r10=saved byte, r13=shift amount.
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        pmask 0x3F               ; pins 0..5
        pset 0x00                ; RS=0, E=0, D=0
        pdir 0x3F                ; drive pins 0..5
        xor r5, r5, r5           ; RS=0 (command)
; ---- init by instruction -------------------------------------------------------
        ldi r9, 0x005C           ; 92*8192 = 753664 cycles = 15.07 ms
        call wait8192
        ldi r4, 0x0002
        add r4, r4, r15          ; nibble 0x3
        call nibble
        ldi r9, 0x001A           ; 26*8192 = 212992 = 4.26 ms >= 4.1 ms
        call wait8192
        ldi r4, 0x0002
        add r4, r4, r15
        call nibble
        sleep 5000               ; 100 us
        ldi r4, 0x0002
        add r4, r4, r15
        call nibble
        sleep 5000
        ldi r4, 0x0002           ; nibble 0x2: enter 4-bit mode
        call nibble
        sleep 5000
; ---- configuration bytes --------------------------------------------------------
        ldi r4, 0x0028           ; function set: 4-bit, 2 line, 5x8
        call send_byte
        ldi r4, 0x000C           ; display on, cursor off
        call send_byte
        ldi r4, 0x0006           ; entry mode: increment, no shift
        call send_byte
        ldi r4, 0x0000
        add r4, r4, r15          ; 0x01 clear display
        call send_byte
        ldi r9, 0x000A           ; 10*8192 = 81920 = 1.64 ms >= 1.52 ms
        call wait8192
; ---- write "Hi" ------------------------------------------------------------------
        mov r5, r15              ; RS=1 (data)
        ldi r4, 0x0048           ; 'H'
        call send_byte
        ldi r4, 0x0068
        add r4, r4, r15          ; 'i' 0x69
        call send_byte
        pset 0x00
; ---- report + HALT handshake ---------------------------------------------------
        ldi r2, 0x4868
        add r2, r2, r15          ; 0x4869 "Hi"
        push r2
        ldi r2, 0x4844
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x4846
        push r2
        hlt
; ---- wait8192: r9 * 8192 cycles --------------------------------------------------
wait8192:
        sleep 8190               ; 8191 cycles
        djnz r9, wait8192        ; +1 = 8192/iter
        ret
; ---- send_byte: r4=byte, r5=RS. High nibble first. Clobbers r4,r7,r8,r10,r13. --
send_byte:
        mov r10, r4
        ldi r13, 0x0004
        shr r4, r10, r13         ; high nibble
        call nibble
        ldi r7, 0x000E
        add r7, r7, r15          ; 0x0F mask
        and r4, r10, r7          ; low nibble
        call nibble
        sleep 1900               ; ~40 us execution time
        ret
; ---- nibble: r4=nibble, r5=RS. E pulse ~51 cycles. Clobbers r4,r7,r8,r13. -----
nibble: ldi r13, 0x0002
        shl r4, r4, r13          ; nibble -> pins 5..2 (D7..D4)
        or r8, r4, r5            ; + RS on pin0, E=0
        psetr r8                 ; RS/data setup
        sleep 25
        ldi r7, 0x0002
        or r8, r8, r7            ; E=1
        psetr r8
        sleep 48
        ldi r7, 0x00FC
        add r7, r7, r15          ; 0xFD clear-E mask
        and r8, r8, r7
        psetr r8                 ; E falling: LCD latches nibble
        sleep 25
        ret
