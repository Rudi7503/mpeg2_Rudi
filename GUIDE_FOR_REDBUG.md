# Anleitung für redbug — `mpeg2_video_decoder` (Apollo A6000 / 68080 + AMMX)

Kurzer Einstieg, damit du dich sofort zurechtfindest, ohne dich durch alte Commits wühlen zu müssen.

---

## 1. Basis & Architektur auf einen Blick

- **Video-Basis:** `libmpeg2` (`mpeg2dec 0.5.1`) in `third_party/libmpeg2/`
- **Kein Shared-Library-Decoder:** Video wird aktuell statisch in die Executables **`vob_play`** (Live-Player) und **`vob_bench`** (Benchmark + CRC-Prüfung) gelinkt.
- **Audio:** Läuft über die separate Amiga-Library **`LIBS:mpega.library` v2.7** (AC-3 auf Basis von `liba52` Fixed-Point + AMMX/MAC, sowie MP2).
  - *Hinweis zum Build:* `Makefile` bindet `-I../mpega_rudi_combo/src` für `libraries/mpega.h` ein. Falls dir dieses Repo fehlt, brauchst du nur den `mpega.h`-Header (bzw. für `vob_bench` gar nichts davon).

---

## 2. Die interessantesten Dateien (wo die Musik spielt)

| Datei | Zweck |
|---|---|
| `asm/vlc_68080.s` | Bitstream-Reader & VLC/Dequant (`VLC_NON_INTRA`, `B15`, `B14`, optionales `--fast` `pmull` mit Overflow-Guard) |
| `asm/slice_68080.s` | Macroblock-/Slice-Schleife (mit `-DDIRECT_REG=1` gebaut als `slice_68080_fast.o`) |
| `asm/idct_ammx.s` | 4×16-Bit AMMX 8×8 2D-IDCT (`idct_copy` / `idct_add`) |
| `asm/mc_ammx.s` | 16 AMMX Motion-Compensation-Kernels (`16×16` / `8×8`, `put`/`avg`, Half-Pel) |
| `asm/yuv2saga_ammx.s` | YUV420p → SAGA PiP1 YUV422 (2-Row fused 64-Byte Burst) |
| `asm/scan_68080.s` | 4-Byte SWAR-Startcode-Scanner (`0x000001xx`) |
| `src/demux_ps.c` | MPEG-2 & MPEG-1 PS-Demuxer (bevorzugt AC-3 `0x80`, trimmt auf erstes `0x0B77`-Syncword) |
| `src/vob_play.c` | Live-Player mit FastRAM-Ring (bis 256 Slots), 0-Copy B-Skip-Hold, 3:2-Pulldown (`nb_fields == 3`) |
| `src/saga_display.c` | SAGA PiP1 YUV422 + lock-free `INTB_VERTB` VBL-Ring-Flip (50/60 Hz Snap) |
| `tools/deep_prof/baseline_2026-12-25.txt` | Vollständiges 68080-CCC-Profil pro Funktion (`dvd_dump`, `test_pal_250`, `test_il_pal`) |

---

## 3. Aktuell gemessene A6000-Werte (68080 @ 99 MHz)

### Reiner Video-Decode (`vob_bench`, bit-exakt)
| Clip | Format | Zeit / FPS (exact) | `--fast` | FNV1a-CRC (exact) |
|---|---|---|---|---|
| `dvd_dump_small.vob` | 720×480 NTSC DVD (181 f) | `7.031 ms` / **`25,74 fps`** | `25,86 fps` | `0x2882BAB4` |
| `test_pal_250.m2v` | 720×576 PAL prog. (250 f) | `6.006 ms` / **`41,63 fps`** | `42,66 fps` | `0xFAF7A23F` |
| `test_interlaced_pal.m2v` | 720×576 PAL interlaced (100 f) | `2.560 ms` / **`39,07 fps`** | `40,15 fps` | `0x0583A6A6` |
| `A6000-PAL-Test.VOB` | 720×576 PAL + AC-3 192 kbps | `6.332 ms` / **`47,38 fps`** | `49,32 fps` | — |
| `groundhog.vob` | ~10 Mbps, B15 (255 f, ohne Ton) | `15.914 ms` / **`16,02 fps`** | `15,67 fps` | — |

### Live-Wiedergabe (`vob_play`, mit VBL-Ring + Audio)
- **`Starship_Troopers.vob`** (720×480, ~4,6 Mbps, 3:2-Pulldown 23,976→29,97 fps + AC-3 Stereo 48 kHz 192 kbps, 51,22 s):
  - Raw Decode (ohne Display/Audio): **`46,30 s` (`26,53 fps`)**
  - AC-3 Stereo-Anteil (`mpega.library` v2.7): **`4.941 ms` (`1,54 ms/f` ≈ 9,7 % CPU)**
  - Live `--predecode 50` (34 MB Ring): `50,82 s` (**`29,95 fps`** Anzeige), **`170–193` B-Skips**, `ring_min=1`
  - Live `--predecode 120` (80 MB Ring): `50,20 s`, **`138` B-Skips**
  - Live `--predecode 200` (133 MB Ring): `49,51 s`, **`55` B-Skips**
  - Live `--predecode 120 --no-audio`: `50,20 s`, **`6` B-Skips**
- **`intro2.mpg`** (MPEG-1 PS, 320×160 @ 30 fps + MP2 22,05 kHz Mono):
  - `3.867` Frames in `128,87 s` (**`30,01 fps`**), **`0` B-Skips**, `ring_min=48/50`
- **`A6000-PAL-Test.VOB`** (720×576 PAL + AC-3 192 kbps):
  - **`25,08 fps`**, **`0` Drops**, `ring_min=47/50`
- **AC-3 5.1 → 2.0 (48 kHz, 448 kbps):** In `mpega.library` v2.7 separat gemessen mit **`6,36×–6,41×` Echtzeit (~15,6 % CPU)**; noch nicht mit `Starship_Troopers.vob` kombiniert gemessen.

---

## 4. Wo die Zeit bleibt (Deep-Profile `tools/deep_prof/baseline_2026-12-25.txt`)

- **VLC (`VLC_NON_INTRA` + `B15/B14` + `MB/CBP/MBA`):** **~42–48 % der Slice-Zeit** (Haupt-Engpass, stark seriell!)
- **IDCT (`IDCT_COPY` + `IDCT_ADD`):** ~18–29 % der Slice-Zeit
- **Motion Compensation (16 Kernels + Setup/Clamp):** ~17–23 % der Slice-Zeit
- **AC-3 Stereo (live):** ~9,7 % der Gesamtzeit

---

## 5. Bereits getestete & verworfene Ideen (spart dir Zeit!)

Diese Versuche waren alle in der Git-Historie dokumentiert und wurden **bewusst verworfen**, weil sie auf echter 68080-Hardware langsamer oder nicht bit-exakt waren:
- **Zero-Copy in `decode.c`:** minimal schneller, aber CRC-Fehler (`0x36BE9F23`) durch Overread über Startcodes.
- **`ADD_4ROWS` gebündelte IDCT-Stores:** langsamer (`+29..127 ms`), weil `dest` heiß im L1 D-Cache liegt.
- **`MBA=1` Single-Bit-Fastpath in `slice_68080.s`:** langsamer (`+16..62 ms`).
- **`FAST_IDCT` (Mismatch-Relaxation):** zu großer Fehler (`max_err=124..255`).
- **Intra `B15/B14` `pmull` unter `--fast`:** sauber, aber langsamer (`+54..141 ms`), da Intra-Blöcke nur ~4,4–5,3 AC-Koeffizienten haben.

---

## 6. Bauen & Testen

Cross-Toolchain: `m68k-amigaos-gcc` (GCC 6.50) + `vasmm68k_mot` (Pfade stehen oben im `Makefile`).

```bash
# Benchmarks & Live-Player bauen
make vob_bench vob_play

# Alle Targets inkl. Harnesses
make all

# Benchmark auf dem A6000 (bit-exakter CRC-Check)
vob_bench dvd_dump.vob
vob_bench test_pal_250.m2v
vob_bench test_il_pal.m2v

# Live-Player auf dem A6000
vob_play video.vob
vob_play video.vob --predecode 120    # größerer FastRAM-Ring
vob_play video.vob --no-audio         # AC-3-Anteil isolieren
vob_play video.vob --fast             # experimentelles MC/VLC-Fast
vob_play video.vob --fast-b           # alle B-Frames skippen
```

**Wichtige Compiler-Regel:**
- C immer mit `-O2 -m68020 -m68881 -ffast-math -fomit-frame-pointer -noixemul -fno-builtin` (nie `-m68080` für C).
- ASM immer mit `vasmm68k_mot -Fhunk -m68080 -opt-speed` (keine Scaled-Index-Adressierung `(aN,d0.l*2)`).
- Der Standardpfad muss exakt die 3 CRCs oben liefern.

*(Hinweis: `tools/legacy/` enthält ältere lokale A6000-Steuerskripte mit privaten LAN-Pfaden und ist für den Build nicht nötig.)*
