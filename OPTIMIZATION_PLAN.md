# Phasenplan: DVD-Video (.VOB) auf Apollo A6000

## Phase 1: C-Baseline & Profiling
- [x] `libmpeg2` v0.5.1 nach `third_party/libmpeg2/` holen (ohne X11/SDL-Altlasten).
- [x] Testclip (`tests/test_pal_250.m2v`, 720×576 PAL, 250 Frames + `tests/ref_10.yuv` + `tests/dvd_dump_small.vob`) erzeugen.
- [x] `vob_bench` bauen und auf A6000 (192.168.178.51:7846) mit CCC-Stage-Profiling messen:
  - **C-Baseline (250f, `--no-crc`):** `11,53 fps` (`0,46×` PAL 25fps, `21.676,69 ms`), `FNV1a=0xE2EE6D69`, `memcmp==0 PASS`.
  - **68080 CCC-Profile (8.861.643 CCC/Frame):** `IDCT` **45,6 %** (`4.038.137`), `Motion Comp` **28,6 %** (`2.530.476`), `VLC + Dequant` **23,9 %** (`2.115.329`), `Header/Other` **2,0 %** (`177.699`).

## Phase 2: AMMX-Kernels (jeweils PMU-Harness + Referenz-Check)
- [x] `asm/idct_ammx.s`: 4-wide AMMX 8×8 IDCT (`pmulh`/`paddw`/`psubw` + `transhi`/`translo` + `bflyw`) + `idct_dc` Fastpath (überlauffreie Skalierung ohne `pmull #8`, v2).
  - Harness: `copy` `369 CCC/blk` (`5,50×`, `max_err=1`, `MSE=0,00830`), `add` `412 CCC/blk` (`6,09×`, `max_err=1`, `MSE=0,01830`), `add_dc` `memcmp==0`.
  - A6000 250f PAL (`--no-crc`): `18,71 fps` (v1) → **`30,37 fps`** mit allen Phase-2/3-Kernels (v2), IDCT `4.038.137` → **`671.106 CCC/Frame`** (**6,02× schneller**, `19,1 %`).
- [x] `asm/mc_ammx.s`: AMMX `16×16` / `8×8` / `16×8` Half-Pel `put`/`avg` (16/16 `memcmp==0` im Harness, bis zu `21,46×` schneller).
  - A6000 250f PAL (`--no-crc`): **`20,68 fps`** (`0,83×` PAL), Motion Comp `2.541.337` → **`731.185 CCC/Frame`** (`20,8 %`).
- [x] `asm/yuv2saga_ammx.s`: YUV420→SAGA PiP1 YUV422 (`0x0006`, `Y0 U0 Y1 V0` – sequenzielles 1-Zeilen-DDR3-Burst-Streaming mit `AMMX vperm`, `memcmp==0` gegen C verifiziert).
  - A6000 Live-Display (`dvd_dump_small.vob`, `720×480`, `--display`): **`11,72 fps`** mit v2-IDCT / `15,78 fps` vor Fix (C-YUV422 war `5,28 fps`, RGB24 `3,53 fps`).

## Phase 3: Bitstream & Speicher
- [x] `vlc.h`: `GETWORD` & `bitstream_init` auf 68k Big-Endian 16/32-Bit-Loads + 4-Byte-`DCTtab` umgestellt (`21,92 fps`, `0,88×` PAL).
- [x] `asm/vlc_68080.s`: Register-Bitreader (`d0/d1/a0`) für `get_non_intra_block_68080`, `get_intra_block_B15_68080` und `get_intra_block_B14_68080` + `FAST_TAB` (Tabellenbasis in `a6` gecached, `>>25` + `andi.w`).
  - **A6000 `test_pal_250.m2v` (720×576 PAL, `--no-crc`):** **`31,23 fps` (`1,25×` PAL 25 fps, `8.004,38 ms`)**.
  - **A6000 `dvd_dump_small.vob` (echte DVD, ~6,6 Mbps, 4.284 Blöcke/Frame):**
    - `vob_bench_prof`: `16,76 fps` (`5.924.303 CCC/f`) → **`19,49 fps` (`5.095.347 CCC/f`)** (`VLC+DQ`: `2.587.879` / 50,8 %, `IDCT`: `1.396.396` / 27,4 %, `MC`: `896.102` / 17,6 %, `Header`: `214.970` / 4,2 %).
    - `vob_bench` (ohne Profiler): **`20,58 fps` (`0,82×` PAL, `8.793,05 ms`)**.
- [x] AMMX `packuswb` (ersetzt 9 Instruktionen `CLAMP_U8_4` + `vperm` durch 1 Instruktion!), Zero-Copy `IDCT_1D_COL` (ohne `paddw.w #0` Register-Kopien) + Single-Scan Rows 4..7 in [idct_ammx.s](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/idct_ammx.s) (`copy_ammx`: `369` → **`239 CCC/blk`, 9,67×**, `add_ammx`: `412` → **`281 CCC/blk`, 8,11×**).

## Phase 5: Verbleibender C-Hotspot (`slice.c`) → 68080 ASM
- [x] `asm/slice_68080.s` (2.564 B statt ~18 KB C-Code in `slice.amiga.o`): kompletter 4:2:0 `FRAME_PICTURE`-Pfad (`fpfd=1`, `cmv=0`, `I/P/B`) inkl. `get_macroblock_modes`, `get_quantizer_scale`, `get_motion_delta`, `get_coded_block_pattern`, `get_luma/chroma_dc_dct_diff`, `motion_fr_frame_420`, `motion_zero_420`, `motion_reuse_420` und `mba`-Loop mit `bit_buf/bits/bit_ptr` dauerhaft in `d0/d1/a0`.
  - Exakte IDCT-Call-Übereinstimmung (`775.365` == Referenz) und bit-exakte CRC (`FNV1a=0xFAF7A23F` auf `test_pal_250.m2v`).
- [x] Zero-Stack Register-Calling (`DIRECT_REG=1`) zwischen `slice_68080.s`, `vlc_68080.s` (`_vlc_*_reg`), `idct_ammx.s` (`_idct_copy_reg`/`_idct_add_reg`) und `mc_ammx.s` (`_mc_reg_table`, `_mc_put_o_16/8_reg`).
  - **A6000 `dvd_dump_small.vob` (`vob_bench`, ohne Profiler):** `20,34` → `20,58` → `21,16` → **`21,63 fps` (`8.369,19 ms`, `0,87×` PAL)**!
  - **A6000 `test_pal_250.m2v` (`vob_bench`, `--no-crc`):** `30,37` → `31,23` → `32,02` → **`32,79 fps` (`7.624,22 ms`, `1,31×` PAL, `2,84×` vs. C-Baseline)**!
- [x] **Live-Playback (`vob_play`) auf A6000:**
  - `asm/yuv2saga_ammx.s` auf **64-Byte-DDR3-Burst** (`32 px/iter` + `16 px` Tail) umgestellt (`YUV BRANCHES CLEAN`).
  - 10-Frame-Pre-Decode-Ringpuffer in FastRAM (`--predecode N`, Standard `10`) + **Fix für doppeltes B-Frame-Skipping** (`got_frame` pro `STATE_PICTURE` statt `last_shown`-Pointer-Vergleich, der jedes zweite B-Frame verwarf!).
  - **`tests/test_pal_av.vob` (720×576 PAL 25 fps + MP2 48 kHz):** **`199 Frames (+0 B-skipped)`** in `7.920,28 ms` → **`25,13 fps shown`**, Audio `384.768 Samples` (`A/V offset=-10 ms`).
  - **`tests/dvd_dump_small.vob` (720×480 NTSC 29,97 fps + AC-3 48 kHz):** `121` → **`180 Frames`** in `6.035,45 ms` → **`29,82 fps shown`**, Audio `297.984 Samples` (`+79 B-skipped`).
- [x] **Hurrican-VBL & MP3-Arne-Interrupt (`src/saga_display.c`, `src/audio_arne.c`):**
  - `INTB_VERTB`-VBL-Server (`SAGA_PIP1_POINTER` atomar im Vertical Blank, `vbls=410` auf 8 s PAL), `CacheClearE(..., CACRF_ClearD)` vor jedem Flip, 64-Byte-Alignment.
  - Hardware-korrektes Arne-Double-Buffering (`18.432` Samples/Chunk = ~384 ms × 2, nicht-blockierendes `arne_can_write()`).
- [x] **Row-Reuse + Ping-Pong-Unrolling (0 `paddw.w #0`) in [mc_ammx.s](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/mc_ammx.s):**
  - `mc_harness`: **16/16 `PASS memcmp==0`** (`put_y_16`: **144 CCC / 18,81×**, `avg_y_16`: **208 CCC / 24,63×**, `avg_y_8`: **76 CCC / 17,38×**, `put_xy_16`: **581 CCC / 5,55×**, `avg_xy_16`: **665 CCC / 8,38×**).
- [x] **`MOVE16 (a0)+,(a1)+` (`dc.w $0ed8,$5419`, aus `mp3_decoder`) in `_MC_put_o_16_ammx` ([mc_ammx.s](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/mc_ammx.s)):**
  - `mc_harness`: **16/16 `PASS memcmp==0`**, `put_o_16`: `104` → **`91 CCC` (6,42×)**.
- [x] **Inlined `idct_2d_core_d1_known` in `_idct_add_reg` ([idct_ammx.s](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/idct_ammx.s)) + gehoistete `qmat` (Intra + Non-Intra) & `do_motion_zero` in [slice_68080.s](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/slice_68080.s):**
  - `IDCT BRANCHES CLEAN`, `SLICE BRANCHES CLEAN`, `FNV1a=0xFAF7A23F` verifiziert.
  - **A6000 `dvd_dump_small.vob` (`vob_bench`):** `22,41` → `22,44` → **`22,56 fps` (`8.024,52 ms`, `0,90×` PAL)**!
  - **A6000 `test_pal_250.m2v` (`vob_bench`, `--no-crc`):** `34,28` → `34,67` → `34,70` → **`35,55 fps` (`7.032,25 ms`, `1,42×` PAL, `3,08×` vs. C-Baseline!)** (`FNV1a=0xFAF7A23F`).
  - **A6000 `dvd_dump_small.vob` (`vob_bench`):** `22,52` → **`22,74 fps` (`7.960,87 ms`, `0,91×` PAL)**!
  - **Kombinierte 8-Bit-VLC-Fast-LUTs ([vlc_fast_lut.inc](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/vlc_fast_lut.inc), `2.048 B`):** `_DCT_B14AC_8FAST` + `_DCT_B14DC_8FAST` in [vlc_68080.s](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/vlc_68080.s) (`1.718 B` Code, `VLC BRANCHES CLEAN`) — eliminiert `$28000000`-Branch + `DCT_B14_8`-Sonderzweig.
  - **Kombinierte 10-Bit-VLC-Fast-LUTs ([vlc_fast_lut.inc](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/vlc_fast_lut.inc), `9.216 B`):** `_DCT_B14AC_10FAST` + `_DCT_B15_10FAST` + `_DCT_B14DC_8FAST` in [vlc_68080.s](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/vlc_68080.s) (`1.618 B` Code, `VLC BRANCHES CLEAN`) — inkl. Fix für `_DCT_B14DC_8FAST` (`$02000000..$03FFFFFF` Fallback auf `_DCT_B14AC_10FAST`) und `b15_escape`-Parität mit `slice.c`.
    - **Bit-exakt verifiziert:** `test_pal_250.m2v` `FNV1a=0xFAF7A23F`, `dvd_dump_small.vob` `FNV1a=0x2882BAB4`, `IDCT [775.365 calls]`, `MC [668.529 calls]`.
    - **A6000 `test_pal_250.m2v` (`vob_bench`, `--no-crc`):** `35,55` → **`35,84 fps` (`6.975,24 ms`, `1,43×` PAL, `3,11×` vs. C-Baseline!)**.
    - **A6000 `dvd_dump_small.vob` (`vob_bench`, `--no-crc`):** `22,74` → **`22,79 fps` (`7.942,19 ms`, `0,91×` PAL)**.
    - **Frisches CCC-Stage-Profil (`vob_bench_prof`, `dvd_dump_small.vob`, `5.305.163 CCC/f`, `18,72 fps`):** `VLC+DQ` **`2.912.804` (54,9 %, −31,5K)**, `IDCT` **`1.426.971` (26,9 %)**, `MC` **`752.567` (14,2 %)**, `Header` **`212.820` (4,0 %)**.
  - **`swap`-`FAST_TAB` + schneller `SATURATE`-Fastpath (`cmpi.l #32752,d5; bhi.s`) + Single-Branch `NEEDBITS`-Tail (`tst.l d1; ble.s .loop`) in [vlc_68080.s](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/vlc_68080.s) (`1.626 B` Code, `VLC BRANCHES CLEAN`):**
    - **Bit-exakt verifiziert:** `test_pal_250.m2v` `FNV1a=0xFAF7A23F`, `dvd_dump_small.vob` `FNV1a=0x2882BAB4`, `IDCT [775.365 calls]`, `MC [668.529 calls]`.
    - **A6000 `test_pal_250.m2v` (`vob_bench`, `--no-crc`):** `35,84` → **`36,15 fps` (`6.915,12 ms`, `1,45×` PAL, `3,14×` vs. C-Baseline!)**.
    - **A6000 `dvd_dump_small.vob` (`vob_bench`, `--no-crc`):** `22,79` → **`23,29 fps` (`7.771,99 ms`, `0,93×` PAL)**.
    - **Frisches CCC-Stage-Profil (`vob_bench_prof`, `dvd_dump_small.vob`, `4.612.354 CCC/f`, `21,53 fps`!):** `VLC+DQ` **`2.314.884` (50,2 %, −598K / −20,5 %)**, `IDCT` **`1.399.974` (30,4 %)**, `MC` **`680.127` (14,7 %)**, `Header` **`217.367` (4,7 %)**.
    - *(Verworfen: Byte-3 `2*level+1` in LUT war auf A6000 leicht langsamer durch zusätzlichen Memory-Read: `7.938 ms` / `7.050 ms`.)*
  - **VLC-Scheduling + Sparse-Row2-Skip in [vlc_68080.s](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/vlc_68080.s) (`1.608 B`) & [idct_ammx.s](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/idct_ammx.s) (`3.212 B`):**
    - Redundante `moveq #0,d4`/`d6` entfernt, `quant_matrix[j]` vorgezogen, `bra.w` → `bra.s` (`VLC BRANCHES CLEAN`).
    - Sparse-Row2-Skip: bei Zeilen 4–7 = `0` werden alle **8× `load` + 8× `store`** auf Bytes `64..127` übersprungen und `E4..E7`/`E12..E15` per `peor` genullt (`IDCT BRANCHES CLEAN`).
    - **Bit-exakt verifiziert:** `test_pal_250.m2v` `FNV1a=0xFAF7A23F`, `dvd_dump_small.vob` `FNV1a=0x2882BAB4`, `IDCT [775.365 calls]`, `MC [668.529 calls]`.
    - **A6000 `test_pal_250.m2v` (`vob_bench`, `--no-crc`):** `36,15` → **`36,59 fps` (`6.831,66 ms`, `1,46×` PAL, `3,17×` vs. C-Baseline!)**.
    - **A6000 `dvd_dump_small.vob` (`vob_bench`, `--no-crc`):** `23,29` → **`23,45 fps` (`7.720,18 ms`, `0,94×` PAL)**.
    - **Frisches CCC-Stage-Profil (`vob_bench_prof`, `dvd_dump_small.vob`, `4.587.533 CCC/f`, `21,64 fps`):** `VLC+DQ` **`2.278.593` (49,7 %)**, `IDCT` **`1.412.391` (30,8 %)**, `MC` **`681.640` (14,9 %)**, `Header` **`214.908` (4,7 %)**.
  - **`IDCT_1D_ROW` Register-Shuffle von 9× auf 6× `paddw.w #0` reduziert ([idct_ammx.s](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/idct_ammx.s), `3.140 B`, `IDCT BRANCHES CLEAN`):**
    - **Bit-exakt verifiziert:** `test_pal_250.m2v` `FNV1a=0xFAF7A23F`, `dvd_dump_small.vob` `FNV1a=0x2882BAB4`.
    - **A6000 `test_pal_250.m2v` (`vob_bench`, `--no-crc`):** `36,59` → **`36,78 fps` (`6.797,90 ms`, `1,47×` PAL, `3,19×` vs. C-Baseline!)**.
    - **A6000 `dvd_dump_small.vob` (`vob_bench`, `--no-crc`):** `23,45` → **`23,52 fps` (`7.695,77 ms`, `0,94×` PAL)**.
    - **Frisches CCC-Stage-Profil (`vob_bench_prof`, `dvd_dump_small.vob`, `4.583.453 CCC/f`, `21,66 fps`):** `VLC+DQ` **`2.297.604` (50,1 %)**, `IDCT` **`1.387.109` (30,3 %, −25,3K)**, `MC` **`681.995` (14,9 %)**, `Header` **`216.744` (4,7 %)**.
  - **2×-Unrolling aller MC O/X-Loops (`put_o_16/8`, `avg_o_16/8`, `put_x_16/8`, `avg_x_16/8`) in [mc_ammx.s](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/mc_ammx.s) (`2.818 B`, `MC BRANCHES CLEAN`):**
    - `mc_harness`: **16/16 `PASS memcmp==0`** (`put_o_16`: `91` → **`84 CCC` / 7,08×**, `put_x_16`: **`171 CCC` / 15,83×**, `avg_x_16`: **`241 CCC` / 21,05×**).
    - **Bit-exakt verifiziert:** `test_pal_250.m2v` `FNV1a=0xFAF7A23F`, `dvd_dump_small.vob` `FNV1a=0x2882BAB4`.
    - **A6000 `test_pal_250.m2v` (`vob_bench`, `--no-crc`):** `36,78` → **`37,07 fps` (`6.743,79 ms`, `1,48×` PAL, `3,22×` vs. C-Baseline!)**.
    - **A6000 `dvd_dump_small.vob` (`vob_bench`, `--no-crc`):** `23,52` → **`23,66 fps` (`7.650,07 ms`, `0,95×` PAL)**.
  - **Exakte 8-Byte-SIMD-`AVG4_BYTE`-MC ([mc_ammx.s](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/mc_ammx.s), `2.120 B`, −698 B, `MC BRANCHES CLEAN`) + Cache-Alignment (`cnop 0,64` LUTs / `cnop 0,16` VLC-Entrys):**
    - `mc_harness`: **16/16 `PASS memcmp==0`** (`put_xy_16`: `583` → **`425 CCC` / 7,60×, −27,1 %**, `avg_xy_16`: `677` → **`495 CCC` / 11,30×, −26,9 %**, `put_xy_8`: `174` → **`132 CCC`**, `avg_xy_8`: `191` → **`146 CCC`**).
    - **Bit-exakt verifiziert:** `test_pal_250.m2v` `FNV1a=0xFAF7A23F`, `dvd_dump_small.vob` `FNV1a=0x2882BAB4`.
    - **A6000 `test_pal_250.m2v` (`vob_bench`, `--no-crc`):** `37,07` → **`37,31 fps` (`6.700,01 ms`, `1,49×` PAL, `3,24×` vs. C-Baseline!)**.
    - **A6000 `dvd_dump_small.vob` (`vob_bench`, `--no-crc`):** `23,66` → **`24,06 fps` (`7.521,96 ms`, `0,96×` PAL!)**.
  - **Interlaced-Support (`fpfd=0`, `FRAME_PICTURE`, 4:2:0) in [slice_68080.s](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/asm/slice_68080.s) (`3.416 B` fast, `SLICE BRANCHES CLEAN`):**
    - Kompletter `DCT_TYPE_INTERLACED`- und `MC_FIELD`-Pfad (`do_motion_fr_field` + `emit_mc_field_420`) für I-/P-/B-Frames.
    - **Bit-exakt verifiziert:** `tests/test_interlaced_pal.m2v` `FNV1a=0x0583A6A6` (== `mpeg2_slice_c`!), `test_pal_250.m2v` `0xFAF7A23F`, `dvd_dump_small.vob` `0x2882BAB4`.
    - **A6000 `tests/test_interlaced_pal.m2v` (`720×576`, `+ildct+ilme`, `--no-crc`):** `28,37 fps` (`3.524,57 ms`) → **`35,14 fps` (`2.845,55 ms`, +23,9 %, `1,41×` PAL!)**.
  - **Out-of-the-Box- & `MOVEC CCC`-Hardware-Messreihe auf A6000 (protokolliert):**
    - **`addr_bench` / `ft_bench` (`MOVEC CCC,d0`, 50.000 iters):**
      - `move.w (a3,d4.l),d6`: **`1,00 CCC`** (`.w`: `1,04 CCC`, `lea+move.w`: `1,25 CCC`)
      - `add.l d6,d5` (seriell): **`1,00 CCC`**
      - `mulu.w d6,d5` (seriell): **`3,20 CCC`**
      - `FAST_TAB`: `swap; lsr.w #4; andi.w #$FFC; lea.w` **`7,00–7,03 CCC`** vs. `moveq/lsr.l/lsl.l` `7,00 CCC` (isoliert) / im echten Loop `swap` schneller wegen `d5`-Konflikt (`7.577` vs. `7.596 ms` VOB, `6.718` vs. `6.761 ms` PAL)
    - **AMMX-Register-MUL-Check auf echtem Silizium:**
      - **`pmulh E0,E1,E2`** (ohne `.w`): funktioniert nativ als 4-wide signed `(a*b)>>16` (`16384*100>>16=25`, `32767*1000>>16=499`, `16384*-400>>16=-100`).
      - **`pmula E0,E1,E2`**: ist 8-Bit-Byte/Alpha (`1000,100 -> 233`), **kein** 16-Bit-MAC.
      - **Idee #1 (Deferred 4-wide AMMX-Dequant):** technisch über `pmulh E0,E1,E2` machbar, verliert aber 5 Bit Genauigkeit gegenüber `(2*level+1)*q>>1` (nicht bit-exakt `0x2882BAB4`) → vorerst verworfen für bit-exakten Pfad.
    - **Idee #2 (`level == 1`-Fastpath ohne `mulu.w`):** `7.594 ms` VOB / `6.849 ms` PAL / `2.903 ms` IL → langsamer als `mulu.w` (Branch-Overhead) → verworfen.
    - **Idee #3 (`vob_play --fast-b`, alle B-Frames skippen):** eingebaut in [vob_play.c](file:///D:/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder/src/vob_play.c) — `dvd_dump_small.vob`: `60` I-/P-Frames (`+120 B-skipped`) in **`2.212,95 ms` → `27,11 fps shown`**, `dt_avg=36,4 ms`, `>60ms: 6` (vs. `52,0 ms` / `>60ms: 33`).
    - **Idee #4 (`yuv420_to_yuv422_ammx` isoliert, `720×480`):** `561.608 CCC/Frame` (`5,673 ms/Frame`) → **2-Row-Fused `yuv2saga_ammx.s` (`618 B`, `YUV BRANCHES CLEAN`, `PASS memcmp==0`):** **`503.451 CCC/Frame` (`5,085 ms/Frame`, −10,4 % / −58,2K CCC/Frame!)**.
      - **`vob_play` live (`dvd_dump_small.vob`):** `4.992,07 ms` (`19,23 fps shown`) → **`4.969,48 ms` (`19,32 fps shown`, `dt_avg=51,8 ms`, `vbls=284`)**.
    - **VLC-Statistik (`dvd_dump_small.vob`, `276.857` Blöcke / `3,79M` Non-Intra-AC):** `avg=13,69/blk`, `first=1s: 40,8 %`, `11s+11s: 16,3 %` (`619.627`×), `11s+EOB: 2,0 %`, `len=2: 52,3 %`, `3: 17,6 %`, `4: 18,3 %`, `5: 11,8 %`.
    - **Weitere verworfene VLC-Tests:** `11s/EOB`-Branch-Bypass (`+121 ms` VOB, `+136 ms` PAL — 50/50-Münzwurf!), sprungfreies `subx.l`-Vorzeichen (`+57 ms` VOB, `+69 ms` PAL).
  - **Backup:** `D:\programmier_ordner\Apollocrossdev_windows\mpeg2_video_decoder_backup_2026-12-25.zip` + privates GitHub-Repo `Rudi7503/mpeg2_Rudi`.
  - **`CacheClearE(691200, CACRF_ClearD)` auf A6000:** nur **`25 CCC` (`0,000 ms`)** — komplett kostenlos!
  - **Feingranulares 38-Bucket-CCC-Tiefenprofil + Live-`vob_play`-Profil (`tools/deep_prof/baseline_2026-12-25.txt`, `DIRECT_REG=1`, alle 3 CRCs bit-exakt, `-0,03%..+1,02%` Fehler vs. uninstrumentiert):**
    - **`dvd_dump_small.vob` (`41,94 ms/f`, `23,84 fps`):** VLC rein **38,6%** (`NI 27,6%`, `B15 11,0%`), IDCT **30,8%** (`Add 19,0%`, `Copy 11,8%`), MC gesamt **18,4%** (`Kernels 13,8%`, `Setup+Clamp 3,7%`, `MV 0,9%`), Slice-Control/DC/Glue **7,0%**, `decode.c` **5,1%** (`copy_chunk 4,8%`).
    - **`test_pal_250.m2v` (`27,38 ms/f`, `36,52 fps`):** VLC rein **44,2%** (`NI 36,6%`, `B14 7,6%`), MC gesamt **23,2%** (`Kernels 16,5%`, `Setup+Clamp 6,1%`, `MV 0,6%`), IDCT **19,5%** (`Add 10,5%`, `Copy 9,0%`), `decode.c` **6,7%** (`copy_chunk 6,1%`), Slice-Control/DC/Glue **6,4%**.
    - **`test_interlaced_pal.m2v` (`29,01 ms/f`, `34,47 fps`):** VLC rein **45,5%**, MC gesamt **22,2%**, IDCT **18,8%**, `decode.c` **7,2%** (`copy_chunk 6,6%`), Slice-Control/DC/Glue **6,3%**.
    - **5 Hauptbefunde:** (1) `vob_play.c` Z.217 `ring_count >= 5` blockiert 50-Frame-Ring für `1,34 s`! (2) `copy_chunk`/`skip_chunk` kostet `4,8%–6,6%` + `1,74 ms` pro B-Skip. (3) Mismatch-Bit `dest[63]^=16` hemmt IDCT `dc-only` (`0%`) & `r2=0` (`1,3%–3,8%`). (4) 67% Skipped-MBs auf PAL treiben `MC Setup+Clamp` (`6,1%`) + `put_o_8` (`7,3%`). (5) Live-Audio: AC-3 = `1,51 ms/f` (`9,8%`), MP2 = `1,02 ms/f` (`4,3%`), `CacheClearE` = `0,00 ms`.

## Phase 4: DVD-Player (.VOB A/V-Sync)
- [x] `src/demux_ps.c`: 2048-Byte `.VOB`-Pack-Parser (`0xE0` Video, `0xBD`/`0x80..0x87` AC-3, `0xC0..0xDF` MP2, `0xA0..0xA7` LPCM, 33-Bit-PTS).
  - Verifiziert an `tests/dvd_dump_small.vob`: `2560 Packs`, `video=4.988.299 B`, `AC-3 (0x83) 181.436 B`, `A/V offset=-83 ms`.
- [x] `src/vob_play.c`: `LIBS:mpega.library` v2.7 (`AC-3 48 kHz 2ch 192 kbps`, `378 Frames / 290.304 Samples` in Lockstep mit `181 Video-Frames`) + SAGA PiP1 YUV422 (`11,30 fps` inkl. AC-3 + PiP1 auf A6000).
- [x] `src/audio_arne.c`: SAGA Arne DMA Double-Buffer (`48 kHz` 16-Bit Stereo, auf A6000 verifiziert) + PiP1 Double-Buffering in `src/saga_display.c` (`11,05 fps` inkl. AC-3 + Arne DMA + PiP1).

## Phase 6: Profil-getriebene Bit-Exakte Optimierungen (Detailplan in `HANDOFF_PLAN.md`)
- [x] **6.1** `src/vob_play.c`: Ring-Bugfix (`ring_count >= ring_size - 1`, Cleanup `i < 64`).
  - **A6000 `dvd_dump_small.vob` (normal + AC-3):** `19,33` → **`23,78 fps shown` (+23,0%)**, `124` Frames gezeigt / `56` B-skipped (vorher `96` / `84`), `dt_avg` `51,7` → **`41,9 ms`**, `dt_max` `110,7` → **`98,6 ms`**.
  - **A6000 `dvd_dump_small.vob --fast-b`:** `27,25` → **`30,43 fps shown`** (`1.972 ms`, volle 29,97-fps-Echtzeit!), `ring_min` `0` → **`37`**, `dt_avg` `36,2` → **`30,3 ms`**, `>60ms: 5`.
  - **A6000 `test_pal_av.vob` (PAL + MP2):** **`25,13 fps shown`**, `0` B-Drops, `dt_avg=39,9 ms`, `>60ms: 0`, `ring_min` `4` → **`48`**.
- [x] **6.2** `asm/scan_68080.s` (218 B, 4-Byte-SWAR Startcode-Scanner, 0 ungerade `.s`-Branches) + `memcpy` in `decode.c` (`copy_chunk`/`skip_chunk`).
  - **100% bit-exakt auf A6000:** `dvd_dump` `0x2882BAB4`, `test_pal_250` `0xFAF7A23F`, `test_il_pal` `0x0583A6A6`.
  - **A6000 `dvd_dump_small.vob`:** `7.591` → **`7.363 ms` (`23,84` → `24,58 fps`, −228 ms / +3,1%)**.
  - **A6000 `test_pal_250.m2v`:** `6.845` → **`6.570 ms` (`36,52` → `38,05 fps`, −275 ms / +4,2%)**.
  - **A6000 `test_interlaced_pal.m2v`:** `2.901` → **`2.785 ms` (`34,47` → `35,90 fps`, −116 ms / +4,2%)**.
  - *(Zero-Copy-Variante war zwar nochmals schneller — `7.302` / `6.464` / `2.740 ms` — verursachte aber auf `dvd_dump` CRC `0x36BE9F23`, weil ein Slice in `dvd_dump` über den Startcode liest; sauber verworfen!)*
- [x] **6.3** `asm/mc_ammx.s` (4-Zeilen-gruppiertes `put_o_8` + abgerolltes `put_o_16`, `2.368 B`, 0 ungerade `.s`-Branches) + `asm/slice_68080.s` (Row-Batching für `.skip_p_loop` & `.skip_b_loop` inkl. `do_motion_reuse_batch`, `4.102 B` fast, 0 ungerade `.s`-Branches).
  - **100% bit-exakt auf A6000:** `dvd_dump` `0x2882BAB4`, `test_pal_250` `0xFAF7A23F`, `test_il_pal` `0x0583A6A6`.
  - **A6000 `dvd_dump_small.vob`:** `7.363` → **`7.170 ms` (`24,58` → `25,24 fps`, −193 ms / +2,7%, 1,01× PAL!)**.
  - **A6000 `test_pal_250.m2v`:** `6.570` → **`6.093 ms` (`38,05` → `41,03 fps`, −477 ms / +7,8%, 1,64× PAL, 3,56× vs. C-Baseline!)**.
  - **A6000 `test_interlaced_pal.m2v`:** `2.785` → **`2.594 ms` (`35,90` → `38,54 fps`, −191 ms / +7,4%, 1,54× PAL!)**.
- [x] **6.4** `asm/idct_ammx.s`: Tote `16×/32× or.l`-Scans auf Zeilen 4–7 & 0–3 in `_idct_copy_reg` und `_idct_add_reg` entfernt + `_idct_copy_reg` inline (weil Mismatch `block[63]=16` `dc-only=0,0%` und `r2=0=1,3–3,8%` verursacht).
  - **100% bit-exakt auf A6000:** `dvd_dump` `0x2882BAB4`, `test_pal_250` `0xFAF7A23F`, `test_il_pal` `0x0583A6A6`.
  - **A6000 `dvd_dump_small.vob`:** `7.170` → **`7.031 ms` (`25,24` → `25,74 fps`, −139 ms / +2,0%, 1,03× PAL!)**.
  - **A6000 `test_pal_250.m2v`:** `6.093` → **`6.006 ms` (`41,03` → `41,63 fps`, −87 ms / +1,5%, 1,67× PAL!)**.
  - **A6000 `test_interlaced_pal.m2v`:** `2.594` → **`2.560 ms` (`38,54` → `39,07 fps`, −34 ms / +1,4%, 1,56× PAL!)**.
  - *(Verworfen: 4-Zeilen-gebatchtes `ADD_4ROWS` in `idct_ammx.s` war zwar bit-exakt, aber auf allen 3 Clips langsamer: `+127 ms` VOB [`7.297 ms`], `+87 ms` PAL [`6.180 ms`], `+29 ms` IL [`2.623 ms`] — weil `dest` nach MC bereits heiß im 68080 L1-D-Cache liegt und `(a1,d0.l)` + doppeltes `adda.l` nur Zusatz-Zyklen kosten! Sauber revertiert.)*
- [x] **6.5** `slice_68080.s` / `vlc_68080.s`: Geprüft & vermessen.
  - *(Verworfen: `MBA=1` Single-Bit-Fastpath in `slice_68080.s` (+12 B) war zwar bit-exakt, aber auf allen 3 Clips leicht langsamer: `+44 ms` VOB [`7.075 ms`], `+62 ms` PAL [`6.068 ms`], `+16 ms` IL [`2.576 ms`] — Branch-Mispredict/Alignment-Shift. Sauber revertiert!)*

## Vorgemerkte spätere Phasen
- [ ] **Phase 7:** AC-3-Audio-Optimierung in `mpega_rudi_combo` (`9,8%` Live-Anteil auf `dvd_dump`).
- [ ] **Phase 8:** Optionale visuell-identische Fast-Modi (`--fast`: 4-wide AMMX `pmulh`-Dequant, Mismatch-relaxed IDCT, Fast-XY-MC).
- [ ] **Phase 9:** Disk-Streaming für echte 1-GB-DVD-`.VOB`s, `CTRL-C`/Window-Close, Seek.
