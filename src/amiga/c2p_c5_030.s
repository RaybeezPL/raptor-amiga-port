; ============================================================================
; 68030 5-pass Chunky-to-Planar (320xH, 8 bitplanes, non-interleaved BitMap)
; Based on Mikael Kalms' 5-pass C2P algorithm (Public Domain)
; Adapted for raptor-amiga-port (m68k-amigaos-gcc stack ABI, bm->Planes[0..7])
;
; Assemble:
;   vasmm68k_mot -Faout -m68030 -o c2p_c5_030.o src/amiga/c2p_c5_030.s
;
; C signature:
;   extern "C" void Amiga_C2P_Kalms_c5_030(
;       const uint8_t *chunky,      /* 4(sp)  - 320 bytes/row */
;       void * const *planes,       /* 8(sp)  - bm->Planes[0..7] */
;       uint32_t bytes_per_row,     /* 12(sp) - bm->BytesPerRow (>= 40) */
;       uint32_t height             /* 16(sp) - rows (e.g. 200) */
;   );
; ============================================================================

        section .text,code
        xdef    _Amiga_C2P_Kalms_c5_030

_Amiga_C2P_Kalms_c5_030:
        movem.l d2-d7/a2-a6,-(sp)       ; 11 regs = 44 bytes

        ; Stack layout:
        ;   44(sp) = return address
        ;   48(sp) = chunky
        ;   52(sp) = planes (bm->Planes)
        ;   56(sp) = bytes_per_row
        ;   60(sp) = height

        move.l  60(sp),d0               ; height
        beq.w   .done                   ; guard height == 0

        move.l  48(sp),a0               ; a0 = chunky source (Fast RAM)
        move.l  52(sp),a1               ; a1 = bm->Planes
        move.l  56(sp),d1               ; d1 = bytes_per_row
        sub.l   #40,d1                  ; d1 = row_modulo (bytes_per_row - 40)

        ; Local 40-byte stack frame (hot in 68030 D-cache):
        ;   0(sp)..31(sp) = cur_planes[0..7] ordered [P7, P6, P3, P2, P5, P4, P1, P0]
        ;   32(sp)        = row_modulo (long)
        ;   36(sp)        = row_counter (word)
        ;   38(sp)        = blk_counter (word)
        sub.w   #40,sp

        move.l  28(a1),0(sp)            ; Plane 7 (MSB)
        move.l  24(a1),4(sp)            ; Plane 6
        move.l  12(a1),8(sp)            ; Plane 3
        move.l  8(a1),12(sp)            ; Plane 2
        move.l  20(a1),16(sp)           ; Plane 5
        move.l  16(a1),20(sp)           ; Plane 4
        move.l  4(a1),24(sp)            ; Plane 1
        move.l  0(a1),28(sp)            ; Plane 0 (LSB)

        move.l  d1,32(sp)               ; row_modulo
        subq.l  #1,d0
        move.w  d0,36(sp)               ; row_counter = height - 1

.row_loop:
        move.w  #9,38(sp)               ; blk_counter = 10 blocks/row - 1

.blk_loop:
        ; --- Passes 1, 2, 3 on Half 0 (pixels 0..7, 16..23) & Half 1 (8..15, 24..31) ---
        move.l  #$0F0F0F0F,d5
        move.l  #$33333333,d6
        moveq   #1,d4                   ; 1 = first half, 0 = second half

.half_loop:
        move.l  (a0),d0                 ; L0 / L2
        move.l  4(a0),d1                ; L1 / L3
        move.l  16(a0),d2               ; L4 / L6
        move.l  20(a0),d3               ; L5 / L7

        ; Pass 1: 4-bit merge (d0<->d1, d2<->d3), mask = d5 ($0F0F0F0F)
        move.l  d1,d7
        lsr.l   #4,d7
        eor.l   d0,d7
        and.l   d5,d7
        eor.l   d7,d0
        lsl.l   #4,d7
        eor.l   d7,d1

        move.l  d3,d7
        lsr.l   #4,d7
        eor.l   d2,d7
        and.l   d5,d7
        eor.l   d7,d2
        lsl.l   #4,d7
        eor.l   d7,d3

        ; Pass 2: 16-bit merge (d0<->d2, d1<->d3) via swap + move.w
        swap    d2
        move.w  d0,d7
        move.w  d2,d0
        move.w  d7,d2
        swap    d2

        swap    d3
        move.w  d1,d7
        move.w  d3,d1
        move.w  d7,d3
        swap    d3

        ; Pass 3: 2-bit merge (d0<->d2, d1<->d3), mask = d6 ($33333333)
        move.l  d2,d7
        lsr.l   #2,d7
        eor.l   d0,d7
        and.l   d6,d7
        eor.l   d7,d0
        lsl.l   #2,d7
        eor.l   d7,d2

        move.l  d3,d7
        lsr.l   #2,d7
        eor.l   d1,d7
        and.l   d6,d7
        eor.l   d7,d1
        lsl.l   #2,d7
        eor.l   d7,d3

        tst.w   d4
        beq.s   .half_done
        move.l  d0,a2                   ; R0
        move.l  d1,a3                   ; R1
        move.l  d2,a4                   ; R4
        move.l  d3,a5                   ; R5
        addq.l  #8,a0                   ; advance to Half 1 (+8 bytes)
        moveq   #0,d4
        bra.s   .half_loop

.half_done:
        lea     24(a0),a0               ; advance to next 32px block (+8+24 = +32)

        ; --- Passes 4 & 5 on 4 pairs + direct longword Chip RAM writes ---
        move.l  #$00FF00FF,d5
        move.l  #$55555555,d6
        move.l  sp,a6                   ; a6 -> cur_planes[0..7]

        move.l  a2,d4                   ; (R0, R2) -> Plane 7, Plane 6
        bsr.s   .p45

        move.l  a3,d4                   ; (R1, R3) -> Plane 3, Plane 2
        move.l  d1,d0
        bsr.s   .p45

        move.l  a4,d4                   ; (R4, R6) -> Plane 5, Plane 4
        move.l  d2,d0
        bsr.s   .p45

        move.l  a5,d4                   ; (R5, R7) -> Plane 1, Plane 0
        move.l  d3,d0
        bsr.s   .p45

        subq.w  #1,38(sp)
        bpl.w   .blk_loop

        tst.l   32(sp)                  ; skip modulo work when BytesPerRow == 40
        bne.s   .do_modulo

.next_row:
        subq.w  #1,36(sp)
        bpl.w   .row_loop

        add.w   #40,sp
.done:
        movem.l (sp)+,d2-d7/a2-a6
        rts

; --- Helper: Pass 4 (8-bit) + Pass 5 (1-bit) + 2 Chip RAM writes ---
; Kept right next to .blk_loop so hot code stays < 256 bytes (68030 I-cache).
.p45:
        ; Pass 4: 8-bit merge (d4<->d0), mask = d5 ($00FF00FF)
        move.l  d0,d7
        lsr.l   #8,d7
        eor.l   d4,d7
        and.l   d5,d7
        eor.l   d7,d4
        lsl.l   #8,d7
        eor.l   d7,d0

        ; Pass 5: 1-bit merge (d4<->d0), mask = d6 ($55555555)
        move.l  d0,d7
        lsr.l   #1,d7
        eor.l   d4,d7
        and.l   d6,d7
        eor.l   d7,d4
        add.l   d7,d7                   ; 2 cycles vs 6 for lsl.l #1 on 030
        eor.l   d7,d0

        ; Direct longword writes to Chip RAM
        move.l  (a6),a1
        move.l  d4,(a1)+
        move.l  a1,(a6)+
        move.l  (a6),a1
        move.l  d0,(a1)+
        move.l  a1,(a6)+
        rts

; --- Cold path: non-40 BytesPerRow stride adjustment ---
.do_modulo:
        move.l  32(sp),d0
        move.l  sp,a6
        add.l   d0,(a6)+
        add.l   d0,(a6)+
        add.l   d0,(a6)+
        add.l   d0,(a6)+
        add.l   d0,(a6)+
        add.l   d0,(a6)+
        add.l   d0,(a6)+
        add.l   d0,(a6)+
        bra.s   .next_row
