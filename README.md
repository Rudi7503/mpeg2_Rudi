# mpeg2_video_decoder (Apollo A6000 / 68080 + AMMX)

Ziel: Flüssiges Abspielen von **DVD-Video (`.VOB` / MPEG-2 & MPEG-1 Program Stream)** auf dem **Apollo A6000 (68080 Core 12900, 99 MHz)** mit AMMX-Beschleunigung, SAGA PiP1 YUV422-Ausgabe, lock-free `INTB_VERTB` VBL-Ring-Flip, SAGA Arne DMA Audio und `LIBS:mpega.library` v2.7 (AC-3 / MP2).

> **Einstieg für externe Reviewer / Entwickler:** Siehe [GUIDE_FOR_REDBUG.md](GUIDE_FOR_REDBUG.md) für eine kompakte Übersicht über Architektur, Messwerte, Hotspots, verworfene Versuche und Build-Anleitung.

---

## Architektur

- **`third_party/libmpeg2/`**: `libmpeg2` (`mpeg2dec 0.5.1`) — schlanker MPEG-1/2-Videodecoder mit austauschbaren `idct`-, `mc`- und Slice-Kernels.
- **`src/`**:
  - `demux_ps.c`: MPEG-2 & MPEG-1 Program-Stream-Demuxer (`.VOB`/`.mpg`: Video `0xE0..0xEF`, AC-3 `0xBD`/`0x80..0x87` mit `0x80`-Priorisierung & `0x0B77`-Sync-Trim, MP2 `0xC0..0xDF`, LPCM `0xA0..0xA7`, PTS-Offsets).
  - `vob_play.c`: Live-Player mit FastRAM-Ring-Buffer (bis 256 Slots via `--predecode N`), 0-Copy B-Skip-Hold, 3:2-Pulldown (`nb_fields == 3`), `--fast`-Schalter und AC-3/MP2-Lockstep-Audio.
  - `saga_display.c` / `.h`: SAGA PiP1 YUV422 (`0x0006`) + lock-free `INTB_VERTB` VBL-Ring-Flip (mit 50/60 Hz Snap).
  - `audio_arne.c` / `.h`: Direkte SAGA Arne DMA Double-Buffer-Audioausgabe (18.432 Samples / 384 ms Chunks).
  - `vob_bench.c`: CLI-Benchmark & bitgenauer FNV1a-CRC-Verifier für den A6000.
- **`asm/`** (68080 / AMMX Kernels, `vasmm68k_mot -Fhunk -m68080 -opt-speed`):
  - `vlc_68080.s`: Register-gecachter Bitstream-Reader & VLC/Dequant-Kernels (`VLC_NON_INTRA`, `B15`, `B14`, `--fast` `pmull` mit Overflow-Guard).
  - `slice_68080.s`: Optimierte Macroblock-/Slice-Schleife (`-DDIRECT_REG=1` → `slice_68080_fast.o`, Row-Batched Skip/Reuse).
  - `idct_ammx.s`: 4×16-Bit AMMX 8×8 2D-IDCT (`pmulh`/`paddw`/`psubw` + `vperm`-Transposition).
  - `mc_ammx.s`: 16 AMMX Motion-Compensation-Kernels (`16×16`, `8×8` `put`/`avg`, Half-Pel, `--fast` `pavgb`).
  - `yuv2saga_ammx.s`: 2-row fused 64-Byte Burst YUV420p → SAGA PiP1 YUV422 (`Y0 U0 Y1 V0`).
  - `scan_68080.s`: 4-Byte SWAR-Startcode-Scanner (`0x000001xx`).
- **`tools/`**:
  - `a6000_bench_safe.py`: Sicherer Benchmark-/CRC-Runner (schaltet A6000 im `finally:` immer aus).
  - `deep_prof/`: 68080 CCC-Deep-Profiler + Baseline (`baseline_2026-12-25.txt`).
  - `legacy/`: Ältere Hilfsskripte (`run_a6000.py`, `show_video_a6000.py`, `test_vob_a6000.py`).
- **`tests/`**: Host-/A6000-Harnesses (`idct_harness.c`, `mc_harness.c`) und kleine Referenz-Clips.

---

## Verbindliche 68080 / A6000 Regeln

1. **GCC-Flags:** C immer mit `m68k-amigaos-gcc -O2 -m68020 -m68881 -ffast-math -fomit-frame-pointer -noixemul -fno-builtin` bauen (nie `-m68080` für C).
2. **vasm-Regeln (`vasmm68k_mot -Fhunk -m68080 -opt-speed`):**
   - **Nie** Scaled-Index `(aN,d0.l*2)` / `(aN,d0.l*4)` verwenden → `add.l`/`lsl.l` + `(aN,d0.l)`.
   - Nach jedem ASM-Edit auf ungerade `.s`-Branches im Listing prüfen (`bra.s` / `bxx.s` auf ungeraden Adressen vermeiden).
   - Bei AMMX-Nutzung in Tasks/Libraries: `ori.w #$0800,sr` (Apollo-Bit) setzen.
3. **Bitgenauigkeit zuerst:** Der Standardpfad muss alle 3 FNV1a-CRCs unverändert treffen (`0x2882BAB4`, `0xFAF7A23F`, `0x0583A6A6`).
4. **Harness-First:** Jede ASM-Änderung erst im isolierten Harness (`idct_harness` / `mc_harness`) und auf realer A6000-Hardware messen.
