; =============================================================================
; Tarang-32 USB 1.1 LOW-SPEED DEVICE STACK (enumeration + EP0 control).
; Firmware-only, no RTL change. Real enumerating device:
;   EP0 control transfers: SETUP decode, DATA stage (DATA0/DATA1 toggle,
;   8-byte packets, wLength truncation, short-packet termination),
;   STATUS stage, ACK/NAK/STALL.
;   Standard requests: GET_DESCRIPTOR (device/configuration/string),
;   SET_ADDRESS (applied after STATUS stage), SET_CONFIGURATION
;   (applied at decode), GET_CONFIGURATION, GET_STATUS (device/interface
;   status 0; endpoint halt not reported). All other requests STALL
;   (incl. CLEAR/SET_FEATURE, GET/SET_INTERFACE, SET_DESCRIPTOR, class
;   and vendor requests). No interrupt endpoint: the HID mouse variant
;   measured 682 words before density trims (~596 after), over the
;   512-word IMEM; this enumeration core is what fits. See coverage doc.
;   Bus reset (SE0 at 2 consecutive idle checks) resets address/config/
;   toggle/stall. Suspend idle-J tolerated; resume-K decodes as invalid
;   packet and is ignored (overlong garbage may clobber DRAM buffers --
;   host re-preloads after such abuse). Wrong-address, bad-CRC5 token,
;   bad-CRC16/PID-complement data ignored without handshake.
; Descriptors in DRAM, preloaded by host port as one fixed image right
; after firmware load (host-fed buffer model, as CAN payload):
;   0x000 device 18B, 0x010 config 18B, 0x020 lang string, 0x024 product
;   string, 0x030 descriptor directory, 0x03A request table
;   (halfword addrs; image 0x000..0x045 = 70 halfwords, then stack live).
; Host cmd in idle: 0x0000 halt. Pins D+=0 D-=1, J=02 K=01 SE0=00,
; D- pull-up on, bus released except TX. Cells 33/33/34 cycles.
; State r1 ep0 src|rem, r3 TX count/SE0 count, r12 addr|config<<7,
; r14 flags [0]ep0tog [2]ep0stall [5]pendaddr. Slots 0x50 TXBUF,
; 0x58 ctx (0 none,1 setup,2 out-status,3 stall), 0x59 pendaddr,
; RXBUF 0x100. EP0 rem=0xFF is the status-ZLP sentinel.
; =============================================================================
        pdir 0x01
        pmask 0xFF
        pset 0x01, d=4
        pget r15
        xor r0, r0, r0
        pmask 0x03
        ldi r4, 4
        pmode r4                 ; D- pull-up
        pdir 0x00
        msr r15, DRAM_CTL        ; AUTO_INC on
        xor r1, r1, r1
        xor r3, r3, r3
        xor r12, r12, r12
        xor r14, r14, r14
        ldi r7, 0xA000
        add r7, r7, r15          ; CRC poly A001
        call set_ctx0
        xor r13, r13, r13        ; preload descriptor image from host
        msr r13, DRAM_ADDR
        ldi r6, 0x46             ; 70 halfwords
preload_loop:
        jmp preload_have, rxne
        jmp preload_loop
preload_have:
        pull r4
        msr r4, DRAM_DATA
        djnz r6, preload_loop
idle_setup:
        ldi r13, 0x0100
        msr r13, DRAM_ADDR       ; RXBUF
        xor r5, r5, r5
        ldi r6, 8
        ldi r8, 6
        ldi r10, 2
        ldi r2, 2
        ldi r11, 0x80
        ldi r9, 0xFFFE           ; CRC rc init
        wait 0, 1, rising, 1, r13
        ldi r4, 0x1000
        cmp r13, r4
        jmp idle_timeout, z
        sleep 8
; RX loop: every path 33 cycles, 34 on dither wrap
rx_bit:
        sleep 4
        pget r4
        cmp r4, r0
        jmp rx_not_eop, nz
        jmp rx_eop
rx_not_eop:
        xor r13, r4, r2
        mov r2, r4
        cmp r8, r0
        jmp rx_nostuff, nz
        ldi r8, 6, d=15          ; stuff bit dropped
        jmp rx_tail
rx_nostuff:
        shr r9, r9, r15
        jmp rx_c1, c
        cmp r13, r0
        jmp rx_d0, nz
        xor r9, r9, r7
        sub r8, r8, r15, d=1
        jmp rx_store1
rx_d0:
        ldi r8, 6, d=2
        jmp rx_store0
rx_c1:
        cmp r13, r0
        jmp rx_d1, z
        xor r9, r9, r7, d=1
        ldi r8, 6
        jmp rx_store0
rx_d1:
        sub r8, r8, r15, d=2
        jmp rx_store1
rx_store1:
        shr r5, r5, r15
        or r5, r5, r11
        jmp rx_byte, d=1
rx_store0:
        shr r5, r5, r15
        jmp rx_byte, d=2
rx_byte:
        djnz r6, rx_tailpad
        msr r5, DRAM_DATA
        xor r5, r5, r5
        ldi r6, 8
        jmp rx_tail
rx_tailpad:
        sleep 3
rx_tail:
        djnz r10, rx_nowrap
        ldi r10, 2
        add r10, r10, r15
        jmp rx_bit, d=1
rx_nowrap:
        sleep 1
        jmp rx_bit
idle_timeout:
        jmp cmd_have, rxne
        pget r4
        cmp r4, r0
        jmp idle_not_se0, nz
        add r3, r3, r15          ; SE0 count
        cmp r3, r2
        jmp bus_reset, z
        jmp idle_setup
idle_not_se0:
        xor r3, r3, r3
        jmp idle_setup
cmd_have:
        pull r4
        cmp r4, r0               ; 0 = halt, else ignore
        jmp idle_setup, nz
        hlt
        jmp idle_setup
bus_reset:
        xor r12, r12, r12
        xor r14, r14, r14
        xor r3, r3, r3
        call set_ctx0
        jmp idle_setup
; dispatch
rx_eop:
        xor r3, r3, r3           ; SE0 count reset on packet
        mrs r4, DRAM_ADDR
        ldi r13, 0x0100
        sub r4, r4, r13          ; len
        ldi r13, 2
        cmp r4, r13
        jmp pkt_ignore, nc       ; len<2 (overlong: ctx/len checks reject)
        ldi r13, 0x0100
        msr r13, DRAM_ADDR
        mrs r6, DRAM_DATA        ; SYNC
        mrs r5, DRAM_DATA        ; PID byte
        cmp r6, r11              ; r11=0x80 from idle setup
        jmp pkt_ignore, nz
        ldi r13, 4
        mov r6, r5
        shr r6, r6, r13
        xor r6, r6, r5           ; PID nibble XOR complement = 0xF
        ldi r13, 0x0E
        add r13, r13, r15
        and r6, r6, r13
        cmp r6, r13
        jmp pkt_ignore, nz
        and r6, r5, r13          ; PID nibble
        ldi r2, 2
        add r13, r2, r15
        and r13, r6, r13         ; PID type
        cmp r13, r15
        jmp tok_pkt, z
        cmp r13, r2
        jmp hs_pkt, z
        jmp data_pkt
pkt_ignore:
        jmp idle_setup
hs_pkt:
        cmp r6, r2               ; ACK?
        jmp pkt_ignore, nz
        call apply_addr
        jmp idle_setup
apply_addr:
        ldi r13, 0x20
        and r4, r14, r13
        cmp r4, r0
        jmp apply_done, z
        ldi r13, 0xFFDE
        add r13, r13, r15
        and r14, r14, r13
        ldi r13, 0x58
        add r13, r13, r15        ; pendaddr slot 0x59
        msr r13, DRAM_ADDR
        mrs r4, DRAM_DATA
        ldi r13, 0xFF80
        and r12, r12, r13
        or r12, r12, r4
apply_done:
        ret
tok_pkt:
        mov r11, r6
        mrs r8, DRAM_DATA
        mrs r10, DRAM_DATA
        call crc5_check
        jmp pkt_ignore, nz
        ldi r13, 0x7E
        add r13, r13, r15
        and r6, r8, r13          ; addr
        and r13, r12, r13
        cmp r6, r13
        jmp pkt_ignore, nz       ; wrong address
        mov r6, r8
        ldi r13, 6
        add r13, r13, r15
        and r8, r10, r13
        add r8, r8, r8
        shr r6, r6, r13
        or r6, r6, r8            ; endpoint
        cmp r11, r15             ; OUT
        jmp tok_out, z
        ldi r13, 8
        add r13, r13, r15
        cmp r11, r13             ; IN
        jmp tok_in, z
        ldi r13, 0x0C
        add r13, r13, r15
        cmp r11, r13             ; SETUP
        jmp pkt_ignore, nz
        cmp r6, r0
        jmp tok_stall_ctx, nz
        ldi r13, 0xFFFA
        add r13, r13, r15
        and r14, r14, r13        ; clear ep0 stall
        or r14, r14, r15         ; toggle DATA1
        mov r4, r15              ; ctx=1
        jmp set_ctx_idle
tok_out:
        cmp r6, r0
        jmp tok_stall_ctx, nz
        mov r4, r2               ; ctx=2
        jmp set_ctx_idle
tok_stall_ctx:
        ldi r4, 2
        add r4, r4, r15          ; ctx=3
set_ctx_idle:
        ldi r13, 0x58
        msr r13, DRAM_ADDR
        msr r4, DRAM_DATA
        jmp idle_setup
set_ctx0:
        xor r4, r4, r4
        ldi r13, 0x58
        msr r13, DRAM_ADDR
        msr r4, DRAM_DATA
        ret
tok_in:
        cmp r6, r0
        jmp send_stall, nz
        ldi r13, 4
        and r4, r14, r13
        cmp r4, r0
        jmp send_stall, nz
        ldi r13, 0xFE
        add r13, r13, r15
        and r4, r1, r13          ; rem
        cmp r4, r0
        jmp send_nak, z
        cmp r4, r13              ; rem==0xFF status ZLP sentinel
        jmp ep0_zlp, z
        ldi r13, 8
        mov r5, r1
        shr r5, r5, r13          ; src
        msr r5, DRAM_ADDR
        cmp r4, r13
        jmp ep0_chunk8, c
        mov r3, r4               ; count=rem
        ldi r13, 0xFF00
        and r1, r1, r13          ; rem=0
        jmp ep_tx
ep0_chunk8:
        ldi r3, 8
        ldi r13, 0x03F8
        add r1, r1, r13          ; src+=4 rem-=8
        jmp ep_tx
ep0_zlp:
        xor r3, r3, r3
        ldi r13, 0xFF00
        and r1, r1, r13          ; rem=0
ep_tx:
        and r4, r14, r15
        cmp r4, r0
        jmp ep_d0, z
        ldi r4, 0x4B80
        jmp ep_go
ep_d0:
        ldi r4, 0xC380
ep_go:
        xor r14, r14, r15
        call tx_data
        jmp idle_setup
send_ack:
        ldi r4, 0xD280
        jmp send_hs
send_nak:
        ldi r4, 0x5A80
        jmp send_hs
send_stall:
        ldi r4, 0x1E80
send_hs:
        jmp tx_hs
data_pkt:                        ; CRC residue depends on PID+length:
        mov r11, r4              ; len   checked per expected context
        ldi r13, 0x58
        msr r13, DRAM_ADDR
        mrs r4, DRAM_DATA        ; ctx
        sub r4, r4, r15
        jmp data_setup, z
        sub r4, r4, r15
        jmp data_status, z
        sub r4, r4, r15
        jmp data_stall, z
        jmp pkt_ignore
data_stall:
        call set_ctx0
        jmp send_stall
data_status:                     ; DATA1 ZLP, len4 residue
        ldi r13, 0x0E58
        cmp r9, r13
        jmp pkt_ignore, nz
        call set_ctx0
        call apply_addr
        jmp send_ack
data_setup:                      ; DATA0 setup, len12 residue
        ldi r13, 0x0C
        cmp r11, r13
        jmp pkt_ignore, nz
        ldi r13, 0x4F18
        add r13, r13, r15
        cmp r9, r13
        jmp pkt_ignore, nz       ; CRC error: no handshake
        call set_ctx0
        call setup_decode
        jmp send_ack
setup_decode:
        ldi r13, 0x0102
        msr r13, DRAM_ADDR
        mrs r4, DRAM_DATA        ; bmRequestType
        mrs r5, DRAM_DATA        ; bRequest
        mrs r6, DRAM_DATA        ; wValueL
        mrs r7, DRAM_DATA        ; wValueH
        mrs r8, DRAM_DATA        ; wIndexL
        mrs r10, DRAM_DATA
        mrs r11, DRAM_DATA       ; wLengthL
        mrs r13, DRAM_DATA
        ldi r13, 0x60            ; key = (bmReqType&0x60)<<3 | bRequest
        and r10, r4, r13
        add r13, r2, r15
        shl r10, r10, r13
        or r4, r10, r5
        add r4, r4, r15          ; key+1 (0 is table terminator)
        ldi r5, 0x3A
        call lookup
        cmp r4, r0
        jmp req_stall, z
        sub r4, r4, r15
        jmp act_desc, z
        sub r4, r4, r15
        jmp act_set_addr, z
        sub r4, r4, r15
        jmp act_set_cfg, z
        sub r4, r4, r15
        jmp act_get_cfg, z
        sub r4, r4, r15
        jmp act_get_status, z
req_stall:
        ldi r13, 4
        or r14, r14, r13
        ret
act_desc:
        ldi r13, 8
        mov r4, r7
        shl r4, r4, r13
        or r4, r4, r6
        ldi r5, 0x30
        call lookup
        cmp r4, r0
        jmp req_stall, z
        jmp set_ep0_in
act_set_addr:
        ldi r13, 0x58
        add r13, r13, r15
        msr r13, DRAM_ADDR
        msr r6, DRAM_DATA        ; pendaddr
        ldi r13, 0x20
        or r14, r14, r13
        jmp status_zlp_ret
act_set_cfg:
        and r6, r6, r15
        ldi r13, 0xFF7E
        add r13, r13, r15
        and r12, r12, r13
        ldi r13, 6
        mov r4, r6
        shl r4, r4, r13
        shl r4, r4, r15
        or r12, r12, r4          ; applied at decode
        jmp status_zlp_ret
act_get_cfg:
        ldi r13, 0x80
        and r5, r12, r13
        ldi r13, 6
        shr r5, r5, r13
        shr r5, r5, r15
        ldi r13, 0x50
        msr r13, DRAM_ADDR
        msr r5, DRAM_DATA
        ldi r4, 0x0150
        jmp set_ep0_in
act_get_status:
        ldi r4, 0x0238           ; zeroed directory terminator, len2
        jmp set_ep0_in
status_zlp_ret:
        ldi r13, 0xFE
        add r13, r13, r15
        or r1, r1, r13           ; rem=0xFF sentinel
        or r14, r14, r15
        ret
set_ep0_in:                      ; r4=src|len<<8, r11=wLength
        ldi r13, 8
        mov r5, r4
        shr r5, r5, r13          ; len
        shl r4, r4, r13          ; src<<8
        cmp r11, r5
        jmp ep0in_trunc, nc
        mov r6, r5
        jmp ep0in_store
ep0in_trunc:
        mov r6, r11
ep0in_store:
        or r1, r4, r6
        or r14, r14, r15
        ret
lookup:                          ; r4=key r5=table -> r4=value/0
        msr r5, DRAM_ADDR
lookup_loop:
        mrs r13, DRAM_DATA
        cmp r13, r0
        jmp lookup_miss, z
        cmp r13, r4
        jmp lookup_hit, z
        mrs r13, DRAM_DATA
        jmp lookup_loop
lookup_hit:
        mrs r4, DRAM_DATA
        ret
lookup_miss:
        xor r4, r4, r4
        ret
crc5_check:                      ; reflected CRC5, residue 6
        mov r4, r8
        ldi r13, 8
        mov r6, r10
        shl r6, r6, r13
        or r4, r4, r6
        ldi r6, 0x1E
        add r6, r6, r15
        ldi r10, 16
crc5_loop:
        and r5, r4, r15          ; bit (r11 holds PID)
        shr r4, r4, r15
        and r13, r6, r15
        xor r13, r13, r5
        shr r6, r6, r15
        cmp r13, r0
        jmp crc5_next, z
        ldi r13, 0x14
        xor r6, r6, r13
crc5_next:
        djnz r10, crc5_loop
        ldi r13, 6
        cmp r6, r13
        ret
tx_hs:
        sleep 64
        call tx_pre
        call eop_from_lsb
        pdir 0x00
        jmp idle_setup
tx_pre:
        pset 0x02
        pdir 0x03
        ldi r9, 2
        ldi r8, 6
        xor r10, r10, r10
        ldi r7, 0xA000
        add r7, r7, r15
        xor r6, r6, r6
        ldi r2, 2
        add r2, r2, r15          ; r2=3 TX mask
        ldi r5, 16
        jmp lsb_loop
tx_data:
        sub r3, r3, r15
        jmp tx_zlp, nc
        call tx_pre
        ldi r6, 0xFFFE           ; ret+5+call = 7-cycle transition
        add r6, r6, r15
        mrs r11, DRAM_DATA
        mov r4, r11
        ldi r5, 8
        call lsb_loop
        jmp tx_high
tx_zlp:
        call tx_pre
        xor r4, r4, r4
        ldi r5, 16, d=3
        call lsb_loop
        jmp tx_finish
tx_high:
        sub r3, r3, r15
        jmp tx_crc, nc
        ldi r5, 8
        mov r4, r11
        shr r4, r4, r5
        call lsb_loop
        jmp tx_low
tx_low:
        sub r3, r3, r15
        jmp tx_crc, nc
        mrs r11, DRAM_DATA
        mov r4, r11
        ldi r5, 8
        call lsb_loop
        jmp tx_high
tx_crc:
        sub r4, r0, r15
        xor r4, r4, r6
        ldi r5, 16, d=2
        call lsb_loop
tx_finish:
        call eop_from_lsb
        pdir 0x00
        ret
lsb_loop:
lsb_head:
        cmp r8, r0
        jmp lsb_core, nz
        xor r9, r9, r2           ; stuff bit
        ldi r8, 6
        sleep 10
        psetr r9, d=4
        call lsb_dither
        sleep 6
        jmp lsb_head
lsb_core:
        and r13, r4, r15
        shr r4, r4, r15
        cmp r13, r15
        jmp lsb_bit0, nz
        sub r8, r8, r15, d=1
        jmp lsb_crc
lsb_bit0:
        ldi r8, 6, d=1
        xor r9, r9, r2
lsb_crc:
        shr r6, r6, r15
        jmp lsb_cset, c
        cmp r13, r15
        jmp lsb_cskip, nz
        xor r6, r6, r7
        jmp lsb_emit
lsb_cset:
        cmp r13, r15
        jmp lsb_cskip, z
        xor r6, r6, r7
        jmp lsb_emit
lsb_cskip:
        mov r0, r0, d=1
lsb_emit:
        psetr r9, d=4
        call lsb_dither
        djnz r5, lsb_pad
        ret
lsb_pad:
        jmp lsb_head, d=6
lsb_dither:
        add r10, r10, r15
        cmp r10, r2
        jmp lsb_dnod, nz
        xor r10, r10, r10
lsb_dnod:
        ret
eop_from_lsb:
        cmp r8, r0
        jmp eop_go, nz
        xor r4, r4, r4
        mov r5, r15
        sleep 4
        call lsb_core
        sleep 1
eop_go:
        sleep 15
        xor r9, r9, r9
        ldi r5, 2, d=2
        psetr r9, d=6            ; SE0
        sleep 58
        pset 0x02                ; J
        sleep 32
        ret
