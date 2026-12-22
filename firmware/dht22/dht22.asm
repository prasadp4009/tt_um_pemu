; dht22.asm -- DHT22 single-wire read proof firmware (Wave-1)
;
; Pin0 open-drain + pull-up (pmode bits[1:0] = {od,pu} = 11).
; Host start: drive low 1ms, release. Peer replies 80us low /
; 80us high, then 40 bits MSB first (50us low; 27us high = 0,
; 70us high = 1). Firmware measures each high width with a
; 6-cycle polling loop (threshold count 400 = 48us), assembles
; 5 bytes, PUSHes each byte, then checksum-ok flag.
; Contract: PUSH [b0..b4, cksum_ok, 0x4448], poll HALT, PUSH
; 0x4449, HLT. r15=1 preserved.
        pdir 0x01
        pmask 0x01
        pset 0x01, d=4           ; released (pull-up high)
        pget r15                 ; r15 = 1
        xor r0, r0, r0
        ldi r3, 2
        add r3, r3, r15          ; 3 = open-drain + pull-up for pin0
        pmode r3
        pset 0x01                ; idle high (released)
        sleep 98                 ; settle ~2us
        pset 0x00                ; start: drive low 1ms
        ldi r11, 10
        call chunk5000           ; 50000 cycles
        pset 0x01                ; release
        call wait_low            ; peer response low (80us)
        call wait_high           ; peer response high (80us)
        call wait_low            ; first bit low begins
        xor r12, r12, r12        ; checksum accumulator
        ldi r7, 400              ; high-width threshold count
        ldi r10, 10
        shr r10, r10, r15        ; byte count = 5
byteloop:
        xor r8, r8, r8           ; byte = 0
        ldi r9, 8
bitloop:
        call wait_high           ; bit high begins
        xor r6, r6, r6           ; width counter
measure:
        pget r3
        and r3, r3, r15
        cmp r3, r0
        jmp measured, z
        add r6, r6, r15
        jmp measure              ; 6 cycles per count
measured:
        shl r8, r8, r15
        cmp r6, r7
        jmp bitdone, nc          ; count < 400 -> bit 0 (C=0 if r6<r7)
        or r8, r8, r15           ; bit 1
bitdone:
        djnz r9, bitloop
        push r8                  ; byte received
        ldi r6, 2
        cmp r10, r6
        jmp sumskip, nc          ; r10=1 is checksum byte: do not sum
        add r12, r12, r8         ; sum data bytes (r10 = 5,4,3,2)
sumskip:
        djnz r10, byteloop
        ldi r6, 0xFE
        add r6, r6, r15          ; 0xFF mask... (0xFE+1)
        and r12, r12, r6         ; checksum & 0xFF
        cmp r12, r8              ; r8 = last byte (checksum)
        jmp ckbad, nz
        push r15                 ; checksum ok = 1
        jmp report
ckbad:  push r0                  ; checksum ok = 0
report:
        ldi r2, 0x4448
        push r2                  ; magic
poll:   jmp have, rxne
        jmp poll
have:   pull r4
        ldi r14, 0x0100
        sub r14, r14, r15
        cmp r4, r14
        jmp poll, nz
        ldi r2, 0x4448
        add r2, r2, r15
        push r2                  ; 0x4449
        hlt
; ---- wait_low / wait_high: poll pin0, clobber r3 ---------------------------
wait_low:
        pget r3
        and r3, r3, r15
        cmp r3, r0
        jmp wait_low, nz
        ret
wait_high:
        pget r3
        and r3, r3, r15
        cmp r3, r0
        jmp wait_high, z
        ret
; ---- chunk5000: r11 x 5000 cycles ------------------------------------------
chunk5000:
        sleep 4998
        djnz r11, chunk5000
        ret
