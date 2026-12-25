# mpeg2_video_decoder (Apollo A6000 / 68080 + AMMX)

Ziel: Flüssiges Abspielen von **DVD-Video (`.VOB` / MPEG-2 Program Stream, 720×576 @ 25 fps PAL)** auf dem **Apollo A6000 (68080 Core 12900, 99 MHz)** mit AMMX-Beschleunigung, SAGA-Ausgabe und `mpega.library` v2.7 für Audio (AC-3 / MP2).

---

## Architektur

- **`third_party/libmpeg2/`**: `libmpeg2` (v0.5.1) — schlanker MPEG-1/2-Videodecoder mit austauschbaren `idct`- und `mc`-Funktionspointern.
- **`src/`**:
  - `demux_ps.c`: Kompakter MPEG-2 Program-Stream-Demuxer (2048-Byte `.VOB`-Sektoren: `0x000001BA`, Video `0xE0`, Audio AC-3 `0xBD`/`0x80..0x87`, MP2 `0xC0..0xDF`, LPCM `0xA0..0xA7`, PTS-Timestamps).
  - `vob_bench.c`: CLI-Benchmark & CCC-Stage-Profiler für den A6000 (dekodiert nach RAM + optionaler YUV-CRC/Dump für bitgenaue Prüfung).
  - `audio_mpega.c`: Anbindung an `LIBS:mpega.library` v2.7 (AC-3 5.1→2.0 `6,4×`, AC-3 2.0 `9,5×`, MP2 HQ `13,2×`).
- **`asm/`** (68080 / AMMX Kernels):
  - `idct_ammx.s`: 4×16-Bit AMMX 8×8 2D-IDCT (`pmulh`/`paddw`/`psubw` + `vperm`-Transposition + `idct_dc` Fastpath).
  - `mc_ammx.s`: AMMX Motion Compensation (`16×16`, `8×8`, `16×8` Half-Pel `put`/`avg` mit 64-Bit `load`/`store`).
  - `yuv2saga_ammx.s`: Schnelle YUV420→SAGA-Ausgabe (YUV-Overlay/PIP oder AMMX YUV→RGB565).
- **`tests/`**: Host-Referenz-Checks (gegen `ffmpeg` / Host-`libmpeg2` YUV420) & A6000 PMU-Harness (`Forbid()`/`Disable()`, `memcmp == 0`).

---

## Verbindliche 68080 / A6000 Regeln (aus Audio-DB)

Siehe `D:\programmier_ordner\my_crossdev\68080-db\68080-best-practices.md`:
1. **GCC-Flags:** C immer mit `m68k-amigaos-gcc -O2 -m68020 -m68881 -noixemul` bauen (nie `-m68080` für C).
2. **vasm-Regeln (`vasmm68k_mot -Fhunk -m68080 -opt-speed`):**
   - **Nie** Scaled-Index `(aN,d0.l*2)` / `(aN,d0.l*4)` verwenden → `add.l`/`lsl.l` + `(aN,d0.l)`.
   - Bei AMMX-Nutzung in Tasks/Libraries: `ori.w #$0800,sr` (Apollo-Bit) setzen.
   - `ACC2`/`ACC3` nicht über `$2036`/`$2436` ansprechen; 16-Bit-AMMX setzt kein Overflow-Flag.
3. **Harness-First:** Jeden ASM-Kernel erst isoliert per PMU (`CCC`, `IEP1`, `IEP2`) und `memcmp == 0` / IEEE-1180 auf dem A6000 gegen die C-Referenz prüfen.
4. **Ein Stream pro Schleife:** DDR3-Burst-Streaming und Write-Combine beachten; Register-Bitreader (`bptr`/`bbuf`/`bbits`) statt Struct-Zugriffen im Hot-Loop.
