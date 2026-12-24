; =============================================================================
; Tarang-32 CAN 2.0A (standard 11-bit ID) firmware -- logic level, 1 Mbit/s
; 50 MHz core -> 20 ns/cycle; 1 Mbit/s -> exactly 50 cycles/bit.
;
; PINS: pin0 = TXD out (1=recessive, 0=dominant, as a transceiver expects)
;       pin1 = RXD in  (bus level: 0=dominant, 1=recessive)
; The bus is wired-AND at the transceiver: bus is dominant iff ANY node
; drives dominant. The testbench bus model resolves TXD + peer drive onto
; pin1 every cycle; firmware only ever reads the bus via pin1 (PGET).
;
; HOST COMMAND WORDS (16-bit, via RX FIFO; responses via TX FIFO):
;   0x0001 TX FRAME : PULL ID word (11-bit, MSB-first on wire), PULL DLC
;                     word (0..8), PULL DLC byte-words (low 8 bits used).
;                     Sends one CAN data frame, samples the ACK slot,
;                     PUSHes status (0 = ACK dominant, 1 = no ACK),
;                     `evt 0`, loop.
;   0x0002 ARB TEST : PULL ID word. Sends a DLC=0 frame with that ID under
;                     arbitration monitoring. If arbitration is lost in the
;                     ID field: TXD stays recessive, frame aborts, PUSH
;                     0xFFA0, `evt 0`, loop. If not lost, completes the
;                     frame and PUSHes the ACK status like 0x0001.
;   0x0003 RX FRAME : blocking receive of one standard frame into the
;                     DRAM mailbox (halfwords 16=ID, 17=raw DLC,
;                     18+i=payload byte i); PUSH status (0=valid+ACK,
;                     1=CRC error no ACK, 2=stuff/form/extended no
;                     ACK), then for status 0/1 PUSH ID, raw DLC and
;                     payload byte-words read back from the mailbox;
;                     `evt 0`, loop. See do_rx header for full semantics.
;   0x00FF HALT     : HLT (host GO wakes).
;   other           : PUSH 0xFFFF (unknown), `evt 0`, loop.
;   DLC > 8         : arg words are consumed and discarded, PUSH 0xFFFF.
;
; DLC 0..8 (full CAN 2.0A range): the payload is buffered in the data RAM
;   (DRAM window, docs/isa_dram_addendum.md). Before SOF, firmware packs
;   the host byte-words pairwise into DRAM halfwords (halfword k =
;   byte[2k]<<8 | byte[2k+1], odd tail low half 0) at halfword addresses
;   0..3 via the AUTO_INC write stream. During the data field the stream
;   shifter r1 is refilled from DRAM at 16-bit boundaries: one
;   MRS DRAM_DATA inside the normal 10-cycle inter-bit gap (the gap's
;   pad cycles absorb it), so every bit cell stays exactly 50 cycles and
;   frame timing never waits on the host or the RAM. This lifts the
;   former DLC <= 2 cap, which was structural: with no data RAM the
;   <=16-bit data stream had to survive SOF..DLC in a register while all
;   16 GPRs were allocated mid-frame.
;
; RX (0x0003, added 2026-12-23): combined TX+RX image, 479/512 words.
;   The receiver de-stuffs SOF..CRC, checks CRC-15, ACKs valid frames,
;   and stores ID/DLC/payload in the DRAM mailbox. Sampling free-runs
;   from the SOF edge on a CYCLES_LO schedule (+50/raw bit, no drift);
;   there is no bit resynchronization, so the peer must hold the
;   nominal 50-cycle bit time. Standard frames only (IDE=1 rejected);
;   RTR remote frames and DLC 9..15 (8 data bytes) are handled.
;
; FRAME (on wire): SOF(0) | ID 11b MSB-first | RTR=0 | IDE=0 | r0=0 |
;   DLC 4b MSB-first | data 8*DLC MSB-first | CRC-15 | CRC-delim(1) |
;   ACK slot (TXD recessive; receiver drives dominant) | ACK-delim(1) |
;   EOF 7x recessive + IFS 3x recessive (one 10-cell recessive loop).
; CRC-15: poly 0x4599, init 0x0000, computed in firmware over the DESTUFFED
;   stream SOF..data. Firmware keeps it left-aligned (crc<<1) so the MSB
;   is bit15 and the poly constant is 0x4599<<1 = 0x8B32.
; BIT STUFFING across SOF..CRC (incl. CRC field): after 5 consecutive equal
;   transmitted bits, one complement bit is inserted (send_bit/cell track
;   run length r9 / last bit r10; stuff bits are not CRC'd).
;
; BIT CELL (exactly 50 cycles, psetr-to-psetr): period =
;   cell (30 cycles call->ret, psetr at its cycle 1) + send_bit ret (1)
;   + uniform inter-bit gap I=10 + send_bit call (1) + send_bit entry (8).
;   In-cell work order: run-length update (5c), CRC-15 update (12c,
;   branch-equalized), then SLEEP to the sample point: PGET executes at
;   cell cycle 20 (0-based from the psetr cycle), sampling the
;   synchronized bus (wire value from ~cycle 18, 2-FF synchronizer).
;   Sample placement is forced by the per-bit workload: run+CRC+arbitration
;   bookkeeping is 27 fixed cycles of the 30-cycle cell, so the sample
;   sits at cycle 20 -- still 30 cycles before the cell ends, and the
;   peer/monitor drives each cell for its full 50 cycles, so the sample
;   is unambiguous. Arbitration combine (sent & arb_en & ~sample) folds
;   into r11 bit0 in-cell. Every inter-bit path (loop iteration via a
;   loop-top pad that entries skip with a jump, loop exit, section entry,
;   stuff entry/exit, data-field halfword refill) is padded to exactly
;   I=10; cell-direct gaps (post-CRC) are padded to their own exact
;   values (19/20 cycles).
;
; DATA FIELD STREAMING: r1 holds the current DRAM halfword, MSB-first;
;   r7 counts bits left in it. The inter-bit pad maintains r11 = bits in
;   the NEXT halfword (16, or last_bits 8/16 when the next refill is the
;   final halfword). At a halfword boundary the gap does
;   cmp/jmp/MRS DRAM_DATA/sub/mov r7,r11 + extract = 10 cycles: the DRAM
;   read (AUTO_INC, address pre-presented) costs no extra cell time.
;   Entry fetches halfword 0 the same way; r11 is preset in setup to
;   first_bits = min(DLC,2)*8, which doubles as the arbitration-loss
;   base (bit0 = loss flag; first_bits is even, so bit0 starts clear).
;
; ARBITRATION: there is NO branch-on-pin instruction in Tarang. The sample
;   path is PGET -> normalize -> AND-combine in the cell (flag r11 bit0),
;   then the ID loop tests r11 bit0 after each bit: branch-on-sample
;   costs ~3-4 cycles of loop overhead and is absorbed in the gap padding.
;   On loss: the current bit was sent recessive, so TXD is ALREADY
;   recessive; firmware simply never drives the next bit. The abort
;   decision completes before the next bit cell begins (measured from
;   the PC trace in the golden test; see stretch_results/can.md).
;
; HOST STAGING NOTE: the full command (<= 11 words for DLC=8) fits the
;   16-deep RX FIFO, and every PULL is RXNE-guarded (wait_rx), so a host
;   that pre-stages the command gets exact 50-cycle cells throughout.
;   All arg pulls, the DRAM payload pack, and frame setup happen BEFORE
;   SOF, so frame timing itself never waits on the host.
;
; Register map: r0=0 (never written after init), r1=field/stream shifter,
;   r2=cell scratch / setup counter, r3=bus sample (0/1, from cell),
;   r4=bit into cell / setup temp, r5=crc_en | (DLC==0 ? 2 : 0) flag pack
;   (cell gate tests r5 != 0), r6=arb_en / raw DLC (setup only),
;   r7=bit counter, r8=CRC-15 (left-aligned) / CRC shifter (CRC loop),
;   r9=run length, r10=last bit sent,
;   r11=first_bits preset / arb-loss flag (bit0) / next-halfword bits,
;   r12=0x8B32 (aligned poly), r13=DLC work reg (revDLC) / DRAM refills
;   remaining (data field) / ACK status, r14=5 (stuff threshold),
;   r15=1 (R_ONE).
; Sreg use: EDGE_MASK=last_bits, EDGE_CFG0=revDLC, EDGE_CFG1=refills,
;   WMARK=CRC bit count (15); VALUE/MASK = send_bit stash;
;   DRAM_ADDR/DRAM_DATA/DRAM_CTL = payload buffer window.
; =============================================================================

; ---- init: R_ONE idiom (CAN variant), pin config, constants -----------------
        pmask 0xFF
        pset 0x01               ; preset TXD latch recessive BEFORE pdir
                                ; (else TXD glitches dominant at boot)
        pdir 0x01               ; drive pin0 only for R_ONE
        pset 0x01, d=4          ; TXD recessive, settle 2-FF sync
        pget r15                ; pins byte: bit0=1 (driven), bit1=bus idle
                                ; recessive=1, bits2-7=0 -> 0x03 (CAN bus
                                ; idles recessive, so the stock idiom's
                                ; "all other pins read 0" fails on RXD)
        ldi r14, 0x0002
        sub r15, r15, r14       ; 0x03-2=1 (C=1); if bus were dominant
                                ; 0x01-2=0xFFFF (C=0) -> fix path adds back
        jmp rone_ok, c
        add r15, r15, r14       ; 0xFFFF+2 = 1
rone_ok:
        pmask 0x01              ; pin ops touch pin0 (TXD) only
        pdir 0x01               ; TXD out, RXD (pin1) in
        xor r0, r0, r0          ; r0 = 0
        ldi r12, 0x8B32         ; CRC poly 0x4599, left-aligned
        ldi r14, 0x0004
        add r14, r14, r15       ; r14 = 5 (stuff threshold)

; ---- host command loop -------------------------------------------------------
cmd_loop:
        jmp cmd_have, rxne
        jmp cmd_loop
cmd_have:
        pull r6                 ; cmd word
        cmp r6, r15             ; 0x0001?
        jmp do_tx, z
        add r2, r15, r15        ; r2 = 2
        cmp r6, r2              ; 0x0002?
        jmp do_arb, z
        ldi r2, 0x0100
        sub r2, r2, r15         ; r2 = 0xFF
        cmp r6, r2              ; 0x00FF = halt?
        jmp do_hlt, z
        ldi r2, 0x0002
        add r2, r2, r15         ; r2 = 3
        cmp r6, r2              ; 0x0003 = receive?
        jmp do_rx, z
        jmp push_ffff           ; unknown cmd
do_hlt:
        hlt
push_ffff:
        ldi r4, 0xFFFE
        add r4, r4, r15         ; r4 = 0xFFFF
        push r4
        evt 0
        jmp cmd_loop

; ---- wait_rx: block until RX FIFO non-empty (RACE FIX pattern) ----------------
wait_rx:
        jmp wait_rx_done, rxne
        jmp wait_rx
wait_rx_done:
        ret

; ---- 0x0001: pull ID -> r11, DLC -> r13 --------------------------------------
do_tx:
        call wait_rx
        pull r11                ; ID word
        call wait_rx
        pull r13                ; DLC word (raw, 0..8)
        ldi r2, 0x0008
        add r2, r2, r15         ; r2 = 9
        sub r4, r13, r2         ; C=1 iff DLC >= 9 (i.e. DLC > cap)
        jmp dlc_big, c
        jmp pull_data
do_arb:
        call wait_rx
        pull r11                ; ID word
        xor r13, r13, r13       ; DLC = 0
        jmp pull_data

; DLC > 8: consume + discard DLC words, report 0xFFFF
dlc_big:
        mov r7, r13             ; words to discard
dlc_big_loop:
        call wait_rx
        pull r4                 ; discard
        djnz r7, dlc_big_loop
        jmp push_ffff

; ---- pull payload bytes, pack pairs into DRAM halfwords ----------------------
; halfword k = byte[2k]<<8 | byte[2k+1] (odd tail: low half 0), stored at
; DRAM halfword address k via the AUTO_INC write stream. Setup only.
pull_data:
        cmp r13, r0
        jmp frame, z            ; DLC == 0
        msr r15, DRAM_CTL       ; AUTO_INC = 1
        msr r0, DRAM_ADDR       ; addr = 0
        mov r7, r13             ; bytes remaining
pack_loop:
        call wait_rx
        pull r4                 ; even byte
        call align8             ; r4 = byte << 8 (clobbers r2)
        sub r7, r7, r15
        jmp pack_store, z       ; odd tail: low half stays 0
        call wait_rx
        pull r2                 ; odd byte
        ldi r6, 0x00FE
        add r6, r6, r15         ; 0x00FF mask (ldi is even-only)
        and r2, r2, r6          ; low 8 bits only
        or r4, r4, r2
        sub r7, r7, r15
pack_store:
        msr r4, DRAM_DATA       ; mem[addr++] = halfword
        cmp r7, r0
        jmp pack_loop, nz

; ---- frame setup (NOT timing-critical: all before SOF) ------------------------
frame:
        mov r6, r13             ; r6 = raw DLC (setup temp)
        ; refills = ceil(DLC/2)-1 (DLC=0 -> 0xFFFF, never read: data skipped)
        mov r2, r6
        add r2, r2, r15         ; DLC+1
        shr r2, r2, r15         ; nhw = (DLC+1)>>1
        sub r2, r2, r15         ; refills = nhw-1
        msr r2, EDGE_CFG1       ; refills
        ; last_bits = DLC odd ? 8 : 16
        ldi r2, 0x0010          ; 16
        mov r4, r6
        and r4, r4, r15         ; DLC & 1
        jmp last_done, z
        ldi r2, 0x0008          ; 8
last_done:
        msr r2, EDGE_MASK       ; last_bits
        msr r0, DRAM_ADDR       ; rewind window (also turnaround bubble)
        ; revDLC (bit-reversed DLC nibble, for the DLC loop's LSB extractor)
        mov r4, r6
        xor r2, r2, r2
        ldi r7, 0x0004
rev_loop:
        shr r4, r4, r15         ; C = next DLC bit, LSB first (test C
                                ; BEFORE any other shift clobbers it)
        jmp rev_set, c
        shl r2, r2, r15         ; rev <<= 1, bit = 0
        jmp rev_next
rev_set:
        shl r2, r2, r15         ; rev <<= 1
        or r2, r2, r15          ; bit = 1
rev_next:
        djnz r7, rev_loop
        msr r2, EDGE_CFG0       ; revDLC
        ldi r2, 0x000E
        add r2, r2, r15         ; 15
        msr r2, WMARK           ; CRC bit count for both CRC entries
        ; ID align: r1 = ID << 5
        mov r1, r11
        ldi r2, 0x0004
        add r2, r2, r15         ; 5
id_align:
        shl r1, r1, r15
        djnz r2, id_align
        xor r8, r8, r8          ; CRC = 0
        xor r9, r9, r9          ; run = 0
        ; r11 = first_bits = min(DLC,2)*8 (arb-loss base, bit0 = loss)
        xor r11, r11, r11       ; DLC = 0 -> 0
        cmp r6, r0
        jmp first_done, z
        ldi r11, 0x0008         ; DLC = 1 -> 8
        cmp r6, r15
        jmp first_done, z
        ldi r11, 0x0010         ; DLC >= 2 -> 16
first_done:
        ; r5 = crc_en(1) | skip-data flag (2) if DLC == 0
        mov r5, r15
        cmp r6, r0
        jmp sof, nz
        add r5, r5, r15
        add r5, r5, r15         ; r5 = 3 (crc on, skip data)

; ---- SOF (dominant, crc_en=1, arb_en=1) ---------------------------------------
sof:
        xor r4, r4, r4          ; bit = 0
        mov r6, r15             ; arb_en = 1
        call send_bit
        sleep 3                 ; SOF->ID entry: sleep3(4)+ldi+add+extract = 10
        ldi r7, 0x000A
        add r7, r7, r15         ; 11 ID bits

; ---- ID field loop (arb check after every bit) --------------------------------
; iteration inter = arbcheck(3)+bottom pad sleep1(2)+djnz(1)+extract(4) = 10
; (pad at bottom; ID exit pays it and RTR's setup is sized to compensate)
id_loop:
        shl r1, r1, r15         ; C = next ID bit
        jmp id_b1, c
        ldi r4, 0x0000
        jmp id_send
id_b1:
        mov r4, r15
        mov r0, r0
id_send:
        call send_bit
        mov r2, r11             ; arbitration lost? (bit0 of r11)
        and r2, r2, r15
        jmp abort, nz
        sleep 1
        djnz r7, id_loop

; ---- RTR / IDE / r0 (all dominant 0, crc_en via r5, arb_en=0) -----------------
; ID-exit -> RTR inter = arbcheck(3)+sleep1(2)+djnz(1)+setup(4) = 10;
; single->single inter = setup(10).
        xor r4, r4, r4          ; RTR = 0
        xor r6, r6, r6          ; arb_en = 0
        sleep 1                 ; RTR setup = xor+xor+sleep1(2) = 4
        call send_bit           ; RTR
        xor r4, r4, r4          ; IDE = 0
        sleep 8                 ; setup: xor(1)+sleep8(9) = 10
        call send_bit           ; IDE
        xor r4, r4, r4          ; r0 = 0
        sleep 8
        call send_bit           ; r0

; ---- DLC field (4 bits, LSB-extractor over revDLC in r13) --------------------
; entry inter = mrs(1)+ldi(1)+sleep2(3)+jmp(1)+extract(4) = 10;
; iteration inter = djnz(1)+top pad sleep4(5)+extract(4) = 10 (entries
; jump to dlc_loop, skipping the pad).
        mrs r13, EDGE_CFG0      ; r13 = revDLC (LSB = first DLC bit)
        ldi r7, 0x0004
        sleep 2
        jmp dlc_loop
dlc_loop_pad:
        sleep 4
dlc_loop:
        mov r2, r13
        and r2, r2, r15         ; bit = LSB
        mov r4, r2
        shr r13, r13, r15       ; advance
        call send_bit
        djnz r7, dlc_loop_pad
        ; DLC-loop exit: test r5 skip flag (r5-1 == 0 iff DLC>0)
        sub r2, r5, r15
        jmp data_entry, z
        ; skip data -> CRC entry: inter = djnz(1)+sub(1)+jmp(1)+xor(1)
        ; +mrs(1)+jmp(1)+extract(4) = 10
        xor r5, r5, r5          ; crc_en = 0
        mrs r7, WMARK           ; 15
        jmp crc_loop

; ---- data field entry ----------------------------------------------------------
; entry inter = djnz(1)+sub(1)+jmp(1)+mrs(1)+mrs(1)+mov(1)+extract(4) = 10
data_entry:
        mrs r1, DRAM_DATA       ; fetch halfword 0 (AUTO_INC -> addr 1)
        mrs r13, EDGE_CFG1      ; refills remaining
        mov r7, r11             ; bits in halfword 0 (preset in setup)
        shl r1, r1, r15         ; extract copy (falls into shared tail)
        jmp dat_b1, c
        ldi r4, 0x0000
        jmp dat_send

; ---- data field loop ------------------------------------------------------------
; interior inter = djnz(1)+pad(5)+extract(4) = 10; the pad maintains
; r11 = bits in NEXT halfword (last_bits if next refill is last, else 16).
; boundary inter = djnz(1)+cmp(1)+jmp(1)+mrs(1)+sub(1)+mov(1)+extract(4) = 10.
; exit inter = djnz(1)+cmp(1)+jmp(1)+xor(1)+mrs(1)+jmp(1)+extract(4) = 10.
data_loop_pad:
        cmp r13, r15            ; refills == 1 -> next fetch is last halfword
        jmp pad_norm, nz
        mrs r11, EDGE_MASK      ; r11 = last_bits
        sleep 1                 ; pad: cmp+jmp+mrs+sleep1(2) = 5
data_loop:
        shl r1, r1, r15
        jmp dat_b1, c
        ldi r4, 0x0000
        jmp dat_send
dat_b1:
        mov r4, r15
        mov r0, r0
dat_send:
        call send_bit
        djnz r7, data_loop_pad
        ; halfword exhausted
        cmp r13, r0             ; refills left?
        jmp data_done, z
        mrs r1, DRAM_DATA       ; fetch next halfword (AUTO_INC advances)
        sub r13, r13, r15       ; refills--
        mov r7, r11             ; bits in this halfword
        shl r1, r1, r15         ; extract copy
        jmp dat_b1, c
        ldi r4, 0x0000
        jmp dat_send
pad_norm:
        ldi r11, 0x0010         ; next halfword is a full 16 bits
        sleep 0                 ; pad: cmp+jmp+ldi+sleep0(1)+jmp = 5
        jmp data_loop
data_done:
        xor r5, r5, r5          ; crc_en = 0
        mrs r7, WMARK           ; 15
        jmp crc_loop

; ---- CRC field (15 bits MSB-first from aligned crc in r8, crc_en=0) -----------
; iteration inter = djnz(1)+top pad sleep4(5)+extract(4) = 10
crc_loop_pad:
        sleep 4
crc_loop:
        shl r8, r8, r15         ; C = next CRC bit (bit15 first)
        jmp crc_b1, c
        ldi r4, 0x0000
        jmp crc_send
crc_b1:
        mov r4, r15
        mov r0, r0
crc_send:
        call send_bit
        djnz r7, crc_loop_pad

; ---- CRC delimiter / ACK slot / ACK delimiter / EOF+IFS (direct cell calls) --
; cell-direct period: (R-1) + ret_sb(1) + gap + call(1) = 50 (first gap),
; then (R-1) + gap + call(1) = 50; R=30.
; TRAILING STUFF: if the CRC sequence ends in a run of 5, CAN stuffing
; still applies -- a complement stuff cell goes between CRC and the
; delimiter. (Latent bug in the DLC<=2 firmware: it never inserted it;
; only frames whose CRC ends in a 5-run expose it.)
        cmp r9, r14             ; run == 5 at end of CRC?
        jmp crc_delim, nz
        mov r4, r10
        xor r4, r4, r15         ; stuff bit = ~last
        sleep 13                ; CRC->stuff gap: djnz+cmp+jmp+mov+xor
                                ; +sleep13(14) = 19, +call = 20
        call cell               ; trailing stuff cell
        mov r4, r15             ; CRC delimiter = recessive
        sleep 18                ; stuff->delim gap: mov+sleep18(19) = 20
        call cell               ; CRC delim
        jmp ack_slot
crc_delim:
        mov r4, r15             ; CRC delimiter = recessive
        sleep 14                ; CRC->delim gap: djnz+cmp+jmp+mov
                                ; +sleep14(15) = 19, +call = 20
        call cell               ; CRC delim
ack_slot:
        mov r4, r15             ; ACK slot: drive recessive, sample bus
        sleep 18                ; delim->ACK gap: mov(1)+sleep18(19) = 20
        call cell               ; ACK slot -> r3 = bus sample
        mov r13, r3             ; status = sample (0=ACK dominant, 1=none)
        mov r4, r15             ; ACK delimiter = recessive
        sleep 17                ; ACK->delim gap: mov(1)+mov(1)+sleep17(18) = 20
        call cell               ; ACK delim
        mov r4, r15             ; EOF+IFS: 10 recessive cells
        sleep 18                ; delim->EOF gap: mov(1)+sleep18(19) = 20
        ldi r7, 0x000A          ; 10
eof_loop:
        call cell
        sleep 18                ; EOF cell gap: sleep18(19)+djnz(1) = 20
        djnz r7, eof_loop

; ---- report status --------------------------------------------------------------
        push r13                ; 0 = ACK, 1 = no ACK
        evt 0
        jmp cmd_loop

; ---- arbitration lost -----------------------------------------------------------
abort:
        pset 0x01               ; TXD recessive (already is; make it explicit)
        ldi r4, 0xFFA0
        push r4                 ; 0xFFA0
        evt 0
        jmp cmd_loop


; =============================================================================
; 0x0003: RECEIVE one standard frame into the DRAM mailbox.
;   Blocking: waits for bus idle, syncs on the SOF falling edge, samples
;   each raw bit near mid-cell on a CYCLES_LO-scheduled target (+50 cycles
;   per raw bit, so sampling cannot drift), de-stuffs SOF..CRC, checks
;   CRC-15, drives the ACK slot dominant iff the frame is valid, and
;   stores the frame in the DRAM mailbox (halfword addresses):
;     16 = ID (11-bit), 17 = raw DLC nibble, 18+i = payload byte i
;   (byte-per-halfword, low 8 bits; i < effective payload bytes).
;   Effective payload = min(DLC,8) per ISO 11898-1 (DLC 9..15 carry 8
;   bytes); a remote frame (RTR=1) has no data field. Extended frames
;   (IDE=1) are rejected as form errors. No bit resynchronization: the
;   sample schedule free-runs from SOF, so the peer must hold the
;   nominal 50-cycle bit time (same assumption as the TX peer model).
;   Responses via TX FIFO:
;     status 0 = valid frame, ACK driven; then ID, raw DLC, payload
;                byte-words read back from the mailbox.
;     status 1 = CRC error, ACK withheld; then ID, raw DLC, payload
;                readback (mailbox holds the received bytes).
;     status 2 = stuff/form error or extended frame, ACK withheld,
;                status word only (mailbox partial). Firmware waits for
;                sustained bus idle before reporting, so back-to-back
;                frames are received by queueing 0x0003 commands.
;   RX register use: r1=field/byte shifter, r2=scratch, r3=sampled bit,
;   r4=scratch, r5=crc_en, r6=sample target (CYCLES_LO), r7=counter,
;   r8=computed CRC (left-aligned), r9=raw run, r10=last raw bit,
;   r11=raw DLC, r13=status. Sregs: VALUE=RTR flag, EDGE_CFG1=payload
;   byte count, WMARK=bytes remaining, MASK=stuff-check stash.
; =============================================================================
do_rx:
        pset 0x01               ; TXD recessive
        xor r8, r8, r8          ; CRC = 0
        xor r9, r9, r9          ; run = 0
        mov r10, r15            ; last = recessive (bus idle)
        xor r13, r13, r13       ; status = 0
        mov r5, r15             ; crc_en = 1 (SOF..data)
        xor r1, r1, r1          ; ID accumulator
        xor r11, r11, r11       ; DLC accumulator
        msr r0, VALUE           ; RTR flag = 0
        msr r0, EDGE_CFG1       ; payload bytes = 0
        msr r15, DRAM_CTL       ; AUTO_INC = 1
        ldi r2, 0x0010
        msr r2, DRAM_ADDR       ; mailbox halfword 16
rx_idle:                        ; wait for bus idle (recessive)
        pget r3
        shr r3, r3, r15
        and r3, r3, r15
        jmp rx_sof_wait, nz
        jmp rx_idle
rx_sof_wait:                    ; wait for SOF falling edge
        pget r3
        shr r3, r3, r15
        and r3, r3, r15
        jmp rx_sof_wait, nz
        mrs r6, CYCLES_LO       ; edge seen (2-FF sync + poll latency)
        ldi r2, 0x0012          ; 18
        add r6, r6, r2          ; first sample ~mid-SOF cell
        call recv_bit           ; SOF (CRC includes it)
        cmp r3, r0
        jmp rx_form, nz         ; SOF must be dominant
        ldi r7, 0x000A
        add r7, r7, r15         ; 11 ID bits
rx_id_loop:
        call recv_bit
        shl r1, r1, r15
        or r1, r1, r3
        djnz r7, rx_id_loop
        cmp r13, r0
        jmp rx_abort, nz        ; stuff error in ID field
        msr r1, DRAM_DATA       ; mailbox[16] = ID (addr -> 17)
        call recv_bit           ; RTR
        msr r3, VALUE           ; save RTR flag
        call recv_bit           ; IDE
        cmp r3, r0
        jmp rx_form, nz         ; extended frame: unsupported
        call recv_bit           ; r0 (value ignored)
        cmp r13, r0
        jmp rx_abort, nz
        ldi r7, 0x0004
rx_dlc_loop:
        call recv_bit
        shl r11, r11, r15
        or r11, r11, r3
        djnz r7, rx_dlc_loop
        cmp r13, r0
        jmp rx_abort, nz
        msr r11, DRAM_DATA      ; mailbox[17] = raw DLC (addr -> 18)
        ldi r4, 0x0008          ; effective bytes = min(DLC,8)
        sub r2, r11, r4         ; C=1 iff DLC >= 8
        jmp rx_clamp, c
        mov r2, r11
        jmp rx_eff
rx_clamp:
        ldi r2, 0x0008
rx_eff:
        mrs r4, VALUE
        cmp r4, r0
        jmp rx_eff_done, z
        xor r2, r2, r2          ; remote frame: no data field
rx_eff_done:
        msr r2, EDGE_CFG1       ; payload byte count (for readback)
        msr r2, WMARK           ; bytes remaining
        cmp r2, r0
        jmp rx_crc_entry, z
rx_byte_loop:
        xor r1, r1, r1          ; byte shifter
        ldi r7, 0x0008
rx_bit_loop:
        call recv_bit
        shl r1, r1, r15
        or r1, r1, r3
        djnz r7, rx_bit_loop
        msr r1, DRAM_DATA       ; mailbox[18+i] = payload byte i
        mrs r2, WMARK
        sub r2, r2, r15
        msr r2, WMARK
        cmp r2, r0
        jmp rx_byte_loop, nz
        cmp r13, r0
        jmp rx_abort, nz        ; stuff error in data field
rx_crc_entry:
        xor r5, r5, r5          ; crc_en = 0 for CRC field
        xor r1, r1, r1          ; received CRC accumulator
        ldi r7, 0x000E
        add r7, r7, r15         ; 15 CRC bits
rx_crc_loop:
        call recv_bit
        shl r1, r1, r15
        or r1, r1, r3
        djnz r7, rx_crc_loop
        cmp r13, r0
        jmp rx_abort, nz        ; stuff error in CRC field
        shl r1, r1, r15         ; align received CRC like computed
        cmp r1, r8
        jmp rx_crc_ok, z
        mov r13, r15            ; status = 1 (CRC error, no ACK)
rx_crc_ok:
        cmp r9, r14             ; CRC ended in run of 5 -> trailing stuff
        jmp rx_delim, nz
        msr r10, MASK           ; stash last bit
        call recv_raw           ; trailing stuff bit
        mrs r4, MASK
        cmp r3, r4
        jmp rx_delim, nz        ; complement: good
        jmp rx_form             ; stuff error
rx_delim:
        call recv_raw           ; CRC delimiter
        cmp r3, r0
        jmp rx_ack_decide, nz   ; recessive: good
        jmp rx_form             ; dominant delimiter: form error
rx_ack_decide:
        cmp r13, r0
        jmp rx_finish, nz       ; CRC error: withhold ACK
        sleep 8
        pset 0x00               ; ACK slot: drive dominant
        sleep 50
        pset 0x01               ; release before ACK delimiter sample
rx_finish:
        call rx_wait_idle
        push r13                ; status
        ldi r2, 0x0010
        msr r2, DRAM_ADDR       ; rewind mailbox
        sleep 1                 ; turnaround bubble
        mrs r7, EDGE_CFG1       ; readback words = 2 + payload bytes
        add r7, r7, r15
        add r7, r7, r15
rx_readback:
        mrs r1, DRAM_DATA
        push r1                 ; ID, raw DLC, payload bytes
        djnz r7, rx_readback
        evt 0
        jmp cmd_loop
rx_form:
        add r13, r15, r15       ; status = 2 (stuff/form/extended)
rx_abort:
        pset 0x01               ; TXD recessive
        call rx_wait_idle
        push r13                ; status only (mailbox partial)
        evt 0
        jmp cmd_loop

; rx_wait_idle: bus recessive sustained ~360 cycles (EOF+IFS elapsed /
; frame over; mid-frame recessive runs are <= 6 cells = 300 cycles).
rx_wait_idle:
        ldi r7, 0x003C          ; 60 polls
rx_idle_loop:
        pget r3
        shr r3, r3, r15
        and r3, r3, r15
        jmp rx_idle_rec, nz
        ldi r7, 0x003C
        jmp rx_idle_loop
rx_idle_rec:
        djnz r7, rx_idle_loop
        ret

; recv_bit: next DESTUFFED bit -> r3; CRC update if r5 != 0. A stuff
; error sets r13 = 2; callers check at phase ends (sampling stays on
; schedule meanwhile, ACK is never reached on that path).
recv_bit:
        cmp r9, r14             ; run == 5 -> next raw bit is stuff
        jmp rb_main, nz
        msr r10, MASK           ; stash last bit
        call recv_raw           ; stuff bit
        mrs r4, MASK
        cmp r3, r4
        jmp rb_main, nz         ; complement: discard, get real bit
        add r13, r15, r15       ; stuff error
        ret
rb_main:
        call recv_raw           ; r3 = destuffed bit
        cmp r5, r0
        jmp rb_done, z
        mov r2, r8              ; CRC-15 update (as TX cell)
        shl r2, r2, r15         ; C = aligned CRC MSB
        jmp rb_fb1, c
        mov r2, r3              ; fb = bit
        jmp rb_fbd
rb_fb1:
        xor r2, r3, r15         ; fb = ~bit
rb_fbd:
        shl r8, r8, r15
        sub r2, r0, r2          ; fb ? 0xFFFF : 0
        and r2, r2, r12         ; & aligned poly 0x8B32
        xor r8, r8, r2
rb_done:
        ret

; recv_raw: sample next raw bit at scheduled target r6 -> r3, advance
; target by 50, update run r9 / last r10. Clobbers r2, r4.
recv_raw:
rr_wait:
        mrs r2, CYCLES_LO
        sub r2, r2, r6          ; signed diff (frame << 65536 cycles)
        ldi r4, 0x8000
        and r2, r2, r4
        jmp rr_wait, nz         ; target not reached yet
        pget r3
        shr r3, r3, r15
        and r3, r3, r15         ; r3 = bus bit (pin1)
        ldi r2, 0x0032          ; 50
        add r6, r6, r2          ; next sample target
        cmp r3, r10
        jmp rr_same, z
        mov r9, r15             ; run = 1
        mov r10, r3
        ret
rr_same:
        add r9, r9, r15         ; run++
        ret

; =============================================================================
; align8: r4 = (r4 & 0xFF) << 8, via 8 shl (high bits shift out). Clobbers r2.
; Called only in frame setup (not timing-critical). Returns via ret.
; =============================================================================
align8:
        ldi r2, 0x0008
al8_loop:
        shl r4, r4, r15
        djnz r2, al8_loop
        ret

; =============================================================================
; send_bit: send one DESTUFFED bit (r4), with stuff insertion.
;   in:  r4=bit, r5=crc flag pack (!=0 = on), r6=arb_en
;   Stuff rule: if run==5, first send a stuff cell (bit=~last, crc_en=0),
;   then the real bit. Entry paths cycle-equalized (8 cycles from
;   call send_bit to call cell either way); stuff->data gap padded to
;   the normal period. Period (psetr->psetr) = (R-1) + ret_sb(1) +
;   I(10) + call_sb(1) + entry(8) + call_cell(1) = R + 20 = 50, R=30.
; =============================================================================
send_bit:
        msr r4, VALUE           ; stash destuffed bit
        cmp r9, r14             ; run == 5?
        jmp sb_main, nz
        msr r5, MASK            ; stash crc flag pack
        mov r4, r10
        xor r4, r4, r15         ; stuff bit = ~last
        xor r5, r5, r5          ; stuff bits are not CRC'd
        mov r0, r0              ; entry pad (stuff entry = 8 cycles)
        call cell               ; send stuff bit (own 50-cycle cell)
        mrs r5, MASK            ; restore crc flag pack
        mrs r4, VALUE           ; restore destuffed bit
        sleep 16                ; stuff->data gap: mrs+mrs+sleep16(17)+jmp = 20
        jmp sb_cell
sb_main:
        sleep 4                 ; entry pad (5c): msr+cmp+jmp+sleep4 = 8
sb_cell:
        call cell
        ret

; =============================================================================
; cell: send one RAW bit for exactly 30 cycles (call->ret), psetr at cycle 1.
;   in:  r4=bit (0/1), r5=crc flag pack (!=0 = CRC on), r6=arb_en
;   out: r3 = sampled bus bit (RXD, 0/1); r11 bit0 |= arb_en & bit & ~sample
;   updates: r9/r10 (run/last), r8 (CRC if enabled)
;   clobbers r2, r3. Sample: PGET at cell cycle 20 (sync-effective ~18).
;   Cycle count (call->ret): call1 + psetr1 + run5 + gate12 +
;   sleep2(3) + pget1 + shr1 + and1 + arb4 + ret1 = 30.
; =============================================================================
cell:
        psetr r4                ; drive TXD = bit (commit end of this cycle)
        cmp r4, r10             ; run update: bit == last?
        jmp cell_same, z
        mov r9, r15             ; run = 1
        mov r10, r4             ; last = bit
        jmp cell_rd
cell_same:
        add r9, r9, r15         ; run++
        sleep 1                 ; pad 2c (path equalization)
cell_rd:
        cmp r5, r0              ; CRC gate (r5 != 0 = on)
        jmp cell_nc, z
        mov r2, r8              ; fb = top(crc) ^ bit
        shl r2, r2, r15         ; C = crc bit15 (aligned MSB)
        jmp cell_fb1, c
        mov r2, r4              ; top=0: fb = bit
        jmp cell_fbd
cell_fb1:
        xor r2, r4, r15         ; top=1: fb = ~bit
        mov r0, r0              ; pad
cell_fbd:
        shl r8, r8, r15         ; crc <<= 1
        sub r2, r0, r2          ; fb ? 0xFFFF : 0
        and r2, r2, r12         ; & poly (0x8B32)
        xor r8, r8, r2          ; crc ^= poly if fb
        jmp cell_cd
cell_nc:
        sleep 9                 ; 10c pad (gate path equalization: 2+10=12)
cell_cd:
        sleep 2                 ; to sample point (cycle 20)
        pget r3                 ; sample bus (2-FF sync)
        shr r3, r3, r15         ; RXD is pin1 -> bit0
        and r3, r3, r15         ; r3 = bus bit (0/1)
        xor r2, r3, r15         ; arb: lost |= arb_en & sent & ~sample
        and r2, r2, r4
        and r2, r2, r6
        or r11, r11, r2
        ret
