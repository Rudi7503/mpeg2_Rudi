# Master-Handover & Optimierungsplan (Apollo A6000 MPEG-2 / DVD Player)

> **Zweck dieses Dokuments:** Vollständiger, selbstständiger Übergabe- und Ausführungsplan für das nächste Modell (**Helium**), damit beim Modellwechsel **null Kontext, null Messdaten und null Designentscheidungen** verloren gehen.
> **Stand:** 2026-12-25 · Basis-Code-Commit: `041b513` (`origin` = privates Repo `https://github.com/Rudi7503/mpeg2_Rudi.git`, Branch `main`).

---

## 1. Verbindliche Regeln & Design-Entscheidungen (User-abgestimmt via `/grill-me`)

1. **A6000-Strompflicht (AUSNAHMSLOS!):**
   - Der A6000 MUSS nach **jedem einzelnen Test** sofort wieder stromlos geschaltet werden:
     ```powershell
     python C:\Users\Papa\Documents\Codex\a6000-relay.py off
     ```
   - Immer Skripte mit `try ... finally: relay("off")` nutzen — fertige Runner liegen direkt im Repo:
     - `python tools/a6000_bench_safe.py bench` (3 Clips Speed + exakte CRCs + Auto-OFF)
     - `python tools/a6000_bench_safe.py play` (Live `vob_play` auf `dvd_dump` + `--fast-b` + `test_pal_av` + Auto-OFF)
     - `python tools/a6000_bench_safe.py harnesses` (`idct_harness` + `mc_harness` + Auto-OFF)
     - `python tools/deep_prof/run_deep_prof.py` (komplettes 38-Bucket-CCC-Tiefenprofil + Live-Player-Profil + Auto-OFF)
   - **Cold-Boot-Hinweis:** Nach jedem Ausschalten ist `RAM:` auf dem A6000 **leer**! Clips und Binaries müssen nach dem Einschalten immer neu nach `RAM:` geschrieben werden (die Runner-Skripte machen das automatisch).
2. **Qualitäts- & Korrektheitsregel:**
   - Der **Standard-Pfad bleibt 100% bit-exakt** (alle 3 FNV1a-CRCs müssen exakt passen, Harnesses `memcmp == 0`).
   - Optionale visuell-identische Fast-Modi (z.B. 4-wide AMMX `pmulh`-Dequant oder Mismatch-relaxed IDCT) werden **erst in Phase 8** hinter explizitem CLI-Flag (`--fast`) umgesetzt — **niemals** den bit-exakten Standard-Pfad aufweichen!
3. **Primärfokus:**
   - Zuerst maximale Decoder- & Live-Speed auf **DVD-High-Bitrate (`tests/dvd_dump_small.vob`, Ziel ≥ 25–28+ fps, flüssig ohne Stottern)** UND **PAL (`tests/test_pal_250.m2v`, `tests/test_interlaced_pal.m2v`)**.
   - Danach erst Disk-Streaming für echte 1-GB-`.VOB`-Dateien (Phase 9).
4. **Arbeitsweise (1 Optimierung pro Zyklus):**
   - Pro Optimierungsschritt: Code ändern → in WSL kompilieren → `vasm -L` Odd-Branch-Check → `python tools/a6000_bench_safe.py bench` (bzw. `play` / `harnesses`) → A6000 schaltet automatisch AUS → wenn **schneller UND 100% bit-exakt**: committen, in `OPTIMIZATION_PLAN.md` loggen und nach `origin main` pushen; sonst **sofort reverten** und Misserfolg mit Ursache in `OPTIMIZATION_PLAN.md` vermerken!
   - Nach jedem abgeschlossenen Schritt/Paket einen kurzen, präzisen Zwischenbericht (Deutsch) an den User geben.
5. **Repo- & Sicherheitspflicht:**
   - **Nur** in `D:\programmier_ordner\Apollocrossdev_windows\mpeg2_video_decoder` arbeiten und **nur** nach `Rudi7503/mpeg2_Rudi` (privat) pushen.
   - **NIEMALS** das übergeordnete Repo `WDrijver/ApolloCrossDev` anfassen oder pushen!

---

## 2. Build-, Hardware- & Verbindungs-Referenz

- **Projektpfad Windows:** `D:\programmier_ordner\Apollocrossdev_windows\mpeg2_video_decoder`
- **Projektpfad WSL:** `/mnt/d/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder`
- **Shell:** Windows PowerShell 5.1 (kein `&&`/`||` direkt in PowerShell — `;` nutzen; Linux-Build per `wsl -e bash -c "..."`).
- **Compiler (WSL):** `/home/papa/Vampire_V4/ApolloCrossDev/Compilers/GCC-6.50-Dev/bin/m68k-amigaos-gcc`
  - **KRITISCH:** Für C-Code **NIEMALS `-m68080`** verwenden! Immer `-O2 -m68020 -m68881 -ffast-math -fomit-frame-pointer -noixemul -fno-builtin`.
- **Assembler (WSL):** `/home/papa/Vampire_V4/ApolloCrossDev/Compilers/GCC-6.50-Dev/bin/vasmm68k_mot`
  - Flags: `-Fhunk -m68080 -opt-speed` (`slice_68080_fast.o` zusätzlich `-DDIRECT_REG=1`).
  - **PFLICHTCHECK gegen `vasm 2.0f` Odd-Branch-Bug** nach jeder ASM-Änderung:
    ```bash
    vasmm68k_mot -Fhunk -m68080 -opt-speed -L /tmp/check.lst asm/<file>.s -o /tmp/check.o
    grep -E 'bra\.s|b[a-z]{2}\.s' /tmp/check.lst | grep -E ' 6[0-9A-F][0-9A-F]?[13579BDF] '
    ```
    Ausgabe MUSS **komplett leer** sein! Falls nicht, betroffene `.s`-Branches auf `.w` umstellen.
- **A6000 Zugang:**
  - Host: `192.168.178.51:7846` · Token: `%TEMP%\apollo-a6000-update\mcp\A6000-AmiAgent`
  - Amiga-CLI: `D:\programmier_ordner\my_crossdev\Tools\amiga_tool.py` (`probe`, `write`, `shell`)
  - Strom-Relais: `C:\Users\Papa\Documents\Codex\a6000-relay.py on` / `off`
  - CPU: Apollo 68080 Core 12900 @ **99 MHz** + AMMX + SAGA PiP1 YUV422 (`0x0006`) + `LIBS:mpega.library` v2.7 + SAGA Arne DMA.
- **Standard-Build in WSL:**
  ```bash
  wsl -e bash -c "cd /mnt/d/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder && make vob_bench vob_play idct_harness mc_harness"
  ```
- **Deep-Profiler neu bauen (WSL):**
  ```bash
  wsl -e bash -c "cd /mnt/d/programmier_ordner/Apollocrossdev_windows/mpeg2_video_decoder && python3 tools/deep_prof/build_deep_prof.py && python3 tools/deep_prof/build_play_prof.py"
  ```

---

## 3. Verifizierter Spitzenstand (Baseline für Phase 6)

### Decoder (`vob_bench`, uninstrumentiert, A6000)
| Testclip | Auflösung / Typ | Frames | Zeit | FPS | Exakte FNV1a-CRC |
|---|---|---:|---:|---:|---|
| `tests/dvd_dump_small.vob` | 720×480 NTSC, ~6,6 Mbps, B15 | 181 (I=16 P=45 B=120) | `7.591 ms` (Peak `7.522 ms`) | **23,84–24,06 fps** | `0x2882BAB4` |
| `tests/test_pal_250.m2v` | 720×576 PAL prog, B14 | 250 (I=21 P=63 B=166) | `6.845 ms` (Peak `6.700 ms`) | **36,52–37,31 fps** | `0xFAF7A23F` |
| `tests/test_interlaced_pal.m2v` | 720×576 PAL interlaced (`fpfd=0`), B14 | 100 (I=9 P=25 B=66) | `2.901 ms` (Peak `2.846 ms`) | **34,47–35,14 fps** | `0x0583A6A6` |

### Live-Player (`vob_play`, 50-Frame-Predecode, PiP1 YUV422, Arne DMA)
- `tests/test_pal_av.vob` (720×576 PAL + MP2 48 kHz): **`25,13 fps shown` (`7.920 ms`), 0 B-Drops**, `dt_avg=39,9 ms`, `>60ms: 0`, `ring_min=4`.
- `tests/dvd_dump_small.vob` (720×480 NTSC + AC-3 48 kHz): **`19,33 fps shown` (`4.966 ms`), 96 shown / 84 B-skipped**, `dt_avg=51,7 ms`, `>60ms: 33`, `ring_min=0` *(wegen Ring-Bug 6.1!)*.
- `tests/dvd_dump_small.vob --fast-b`: **`27,25 fps shown` (`2.201 ms`), 60 I/P shown / 120 B-skipped**, `dt_avg=36,2 ms`, `>60ms: 6`.

### Harnesses (alle `PASS memcmp==0`)
- `mc_harness`: 16/16 PASS (`put_o_16: 84 CCC`, `put_xy_16: 425 CCC`, `avg_xy_16: 495 CCC`).
- `yuv420_to_yuv422_ammx` (`720×480`, 2-Row-Fused): **`503.451 CCC/f` (`5,085 ms/f`)**, PASS `memcmp==0`.

---

## 4. Exaktes Tiefenprofil (`tools/deep_prof/baseline_2026-12-25.txt`)

Alle Werte sind Probe-korrigiert (`DP_START+STOP = 10,1 CCC`, `DP_INC = 2,0 CCC`, Abweichung zur uninstrumentierten `vob_bench` nur **`-0,03%` bis `+1,02%`**, `c_fb=0` auf allen 3 Clips):

### 4.1 Decoder-Flaschenhälse (`CCC/Frame`, `ms/Frame` @ 99 MHz, `%`)
| # | Komponente | `dvd_dump` (41,94 ms/f) | `test_pal_250` (27,38 ms/f) | `test_il_pal` (29,01 ms/f) |
|---:|---|---:|---:|---:|
| 1 | **VLC Non-Intra (AC)** | `1.158.751` (11,70 ms / **27,6%**) | `992.915` (10,03 ms / **36,6%**) | `1.072.172` (10,83 ms / **37,5%**) |
| 2 | **IDCT Add (P/B 8×8)** | `796.247` (8,04 ms / **19,0%**) | `283.245` (2,86 ms / **10,5%**) | `276.526` (2,79 ms / **9,7%**) |
| 3 | **MC Kernels (16 AMMX)** | `580.382` (5,86 ms / **13,8%**) | `446.462` (4,51 ms / **16,5%**) | `442.006` (4,46 ms / **15,5%**) |
| 4 | **IDCT Copy (Intra 8×8)** | `496.791` (5,02 ms / **11,8%**) | `244.358` (2,47 ms / **9,0%**) | `261.872` (2,65 ms / **9,2%**) |
| 5 | **VLC Intra (B15/B14)** | `460.497` (4,65 ms / **11,0%**) | `204.921` (2,07 ms / **7,6%**) | `227.156` (2,29 ms / **8,0%**) |
| 6 | **`copy_chunk` (`decode.c`)** | `201.916` (2,04 ms / **4,8%**) | `166.445` (1,68 ms / **6,1%**) | `188.178` (1,90 ms / **6,6%**) |
| 7 | **MC Setup + Clamp + Addr** | `153.166` (1,55 ms / **3,7%**) | `165.229` (1,67 ms / **6,1%**) | `172.355` (1,74 ms / **6,0%**) |
| 8 | **MB Modes / CBP / MBA** | `140.939` (1,42 ms / **3,4%**) | `103.599` (1,05 ms / **3,8%**) | `109.145` (1,10 ms / **3,8%**) |
| 9 | **Intra DC + Call Glue** | `106.602` (1,08 ms / **2,5%**) | `47.794` (0,48 ms / **1,8%**) | `50.293` (0,51 ms / **1,8%**) |
| 10 | **MV Delta (VLC)** | `38.097` (0,38 ms / **0,9%**) | `16.028` (0,16 ms / **0,6%**) | `18.726` (0,19 ms / **0,7%**) |
| 11 | **Non-Intra Call Glue** | `37.640` (0,38 ms / **0,9%**) | `13.613` (0,14 ms / **0,5%**) | `12.744` (0,13 ms / **0,4%**) |
| 12 | **Header / `next_mb` / `qscale`** | `23.497` (0,23 ms / **0,5%**) | `25.233` (0,25 ms / **0,9%**) | `25.332` (0,26 ms / **0,9%**) |

### 4.2 Entscheidende Mikro-Befunde aus dem Profil
- **IDCT Sparse-Problem (`dest[63] ^= 16` Mismatch-Control):**
  - `IDCT_COPY dc-only`: **0 / 330.810 (0,0%)** auf `dvd_dump`, **0 / 225.438 (0,0%)** auf `test_pal_250`!
  - `IDCT_COPY r2=0`: nur **3,1%** (`dvd_dump`) / **1,3%** (`test_pal_250`).
  - `IDCT_ADD r2=0`: nur **3,8%** (`dvd_dump`) / **1,4%** (`test_pal_250`). `IDCT_ADD dc-only`: **3,9%** / **1,2%**.
  - `IDCT_COPY full` = `279–280 CCC/blk`, `IDCT_ADD full` = `343–368 CCC/blk` (**+63..89 CCC** allein für `STORE_ADD_ROW`!).
- **MC Kernel-Hotspots & Skipped-MBs:**
  - Skipped-MB-Anteil: **`test_pal_250` = 67%** (`272.775` Skips vs. `132.225` MBs), **`test_il_pal` = 67%** (`107.912` vs. `54.088`), **`dvd_dump` = 36%** (`88.304` vs. `155.782`).
  - `test_pal_250` Top-Kernels: **`put_o_8`** (`214K CCC/f`, `711.092`×, `75 CCC/call`, **46% aller MC-Kernels!**) + **`put_o_16`** (`141K CCC/f`, `337.868`×, `104 CCC/call`).
  - `dvd_dump` Top-Kernels: **`put_xy_16`** (`106K CCC/f`, `543 CCC/call`), **`put_o_8`** (`103K CCC/f`, `70 CCC/call`), **`avg_xy_16`** (`75K CCC/f`, `793 CCC/call`), **`put_o_16`** (`70K CCC/f`, `103 CCC/call`).
  - `mc_reuse_fn` wird `199.244`× (`test_pal_250`) / `64.272`× (`dvd_dump`) und `mc_zero_fn` `79.567`× / `26.969`× aufgerufen.
- **VLC Mikro-Stats:**
  - `dvd_dump`: `VLC_NI = 4,55M` Coeffs (`~47 CCC/coeff` netto, `1,44M` Refills, `173K` `lt02`, `22K` Escapes), `VLC_B15 = 1,74M` Coeffs (`~49 CCC/coeff`, `549K` Refills, `50K` `lt02`, `13,7K` Escapes).
  - `test_pal_250`: `VLC_NI = 5,35M` Coeffs (`~46 CCC/coeff`, `2,02M` Refills, `373K` `lt02` = **7,0%**), `VLC_B14 = 995K` Coeffs (`~52 CCC/coeff`, `388K` Refills, `116K` `lt02` = **11,7%**, `28K` Escapes).
- **Live `vob_play_prof` Befunde:**
  - `CacheClearE(dst_buf, 691200, CACRF_ClearD)` = **`0,00 ms/Frame`** (`0,1 ms` gesamt — komplett kostenlos!).
  - `yuv420_to_yuv422_ammx`: `5,31 ms/f` (`720×480`) / `6,58 ms/f` (`720×576`).
  - Audio (`mpega.library v2.7`): AC-3 = `1,51 ms/Frame` (`486 ms` = **9,8%** auf `dvd_dump`), MP2 = `1,02 ms/Frame` (`340 ms` = **4,3%** auf `test_pal_av`).
  - `skip_chunk` bei übersprungenen B-Frames: **`1,74 ms/Frame`** (`146 ms` für 84 Skips!).
  - **`dvd_dump` Szenen-Profil:** Frames 1–50 leicht (`9,1 ms/f` Mittel), Frames 51–181 sehr schwer (`I=56,4 ms`, `P=60,9 ms`, `B=45,7 ms`).

---

## 5. Gemessene 68080-Silizium-Fakten & NO-GO-Liste (NICHT WIEDERHOLEN!)

### Verifizierte 68080-Hardware-Timings (`MOVEC CCC,d0`, 50.000 iters)
- `move.w (a3,d4.l),d6` = **`1,00 CCC`** (`.w`: `1,04 CCC`, `lea+move.w`: `1,25 CCC`).
- `add.l d6,d5` (seriell) = **`1,00 CCC`** · `mulu.w d6,d5` (seriell) = **`3,20 CCC`**.
- `FAST_TAB` (`swap; lsr.w #4; andi.w #$FFC; lea (a6,d4.w),a5`) = **`7,00 CCC`**.
- `pmulh E0,E1,E2` (ohne `.w`): nativ 4-wide signed `(a*b)>>16` auf A6000.
- `pmula E0,E1,E2`: 8-Bit-Alpha/Byte-Op, **kein** 16-Bit-MAC!
- 68080 Dual-MAC (`EMAC` `MACL`/`ACC0`/`ACC1`): nur 2 skalare 32×32 MACs, langsamer als 4-wide In-Register AMMX `pmulh.w` für 8×8-IDCT.

### Bereits getestete & verworfene Ideen (ALLE auf A6000 langsamer — NICHT nochmal bauen!)
1. Byte-3 `2*level+1` in VLC-LUT (`+39 ms` VOB, `+23 ms` PAL — zusätzlicher Memory-Read).
2. Extra `cnop 0,16` in `idct_ammx.s` / `mc_ammx.s` (`+31 ms` VOB, `+19 ms` PAL).
3. Inlining von `_vlc_non_intra_reg` in `slice_68080.s` (`+11 ms` VOB, `+23 ms` PAL — Return-Stack macht `bsr`/`rts` fast gratis).
4. 4×4 Sparse-IDCT-Fastpath (`+15 ms` VOB, `+12 ms` PAL — Extra-Checks + `paddw #0` fressen Gewinn auf).
5. VLC `add.l d0,d0` + `bge.s` Umordnung (`+46 ms` VOB, `+34 ms` PAL — Alignment-Shift).
6. `slice_68080.s` `btst #7`/`#6` MC-Dispatch-Tweak (`+30 ms` PAL, `+10 ms` IL).
7. `11s/EOB`-Branch-Bypass in `vlc_68080.s` (`+121 ms` VOB, `+136 ms` PAL — 52/48% unvorhersagbarer Branch!).
8. Sprungfreies Vorzeichen `add.l d0,d0; subx.l d6,d6; eor.l d6,d5; sub.l d6,d5` (`+57 ms` VOB, `+69 ms` PAL — 4-Takt-Kette langsamer als `bpl.s`).
9. `level == 1`-Fastpath ohne `mulu.w` (`+17 ms` VOB, `+130 ms` PAL, `+57 ms` IL — Branch-Overhead).
10. `FAST_TAB` `moveq/lsr.l/lsl.l` oder `andi.l #$FFC00000; swap` statt `swap/lsr.w` (`+19 ms` VOB, `+43 ms` PAL — `d5`-Konflikt nach `mulu.w`).
11. Deferred 4-wide AMMX-Dequant via `pmulh E0,E1,E2`: verliert 5 Bit Präzision (nicht bit-exakt — erst für Phase 8 `--fast` vorgemerkt!).

---

## 6. Konkreter Ausführungsplan: Phase 6 (strikt 1 Schritt pro A6000-Zyklus!)

### Schritt 6.1 — `src/vob_play.c`: Ringpuffer-Blockade & Cleanup-Leak fixen *(Sofort-Fix, geringstes Risiko)*
- **Problem (im Profil bewiesen):**
  - [src/vob_play.c](src/vob_play.c) Zeile 217: `while (started && ring_count >= 5)` blockiert nach Start des 50-Frame-Rings den Decoder **1,34 Sekunden lang komplett**, bis `ring_count` auf 4 gefallen ist — erst dann trifft die schwere Action-Szene (`56–61 ms/f`) auf fast leeren Puffer (`ring_min=0`, 84 B-Drops)!
  - [src/vob_play.c](src/vob_play.c) Zeile 442: `for (int i = 0; i < 16; i++)` leakt Slots `16..51` beim Beenden.
- **Änderung:**
  - Zeile 217: `while (started && ring_count >= ring_size - 1)` (Decoder nur pausieren, wenn der Ring wirklich voll ist; darunter läuft bereits der non-blocking Flip `if (started && ring_count > 0 && now >= next_t)`!).
  - Hinweis: Prüfen, ob auch die B-Skip-Schwelle Zeile 307 (`ring_count <= 2`) sinnvoll bleibt (bei 50 Slots schützt `ring_count <= 2` sauber vor Leerlauf, ohne zu früh zu droppen!).
  - Zeile 442: `for (int i = 0; i < 64; i++)`.
- **Verifikation:** `make vob_play` → `python tools/a6000_bench_safe.py play`.
- **Erwartung:** Deutlich weniger B-Drops und höhere Live-FPS auf `dvd_dump_small.vob`, `test_pal_av.vob` bleibt bei `25,13 fps / 0 Drops`.

### Schritt 6.2 — `copy_chunk` & `skip_chunk` in 68080/AMMX (oder Zero-Copy-Scanner) *(Ziel: +5%–6% auf ALLEN 3 Clips!)*
- **Problem:** `third_party/libmpeg2/libmpeg2/decode.c` Zeilen 50–106 kopieren/scannen 5 MB Video-ES **1 Byte pro Schleifendurchlauf** → **`202K CCC/f` (4,8%) auf `dvd_dump`, `166K CCC/f` (6,1%) auf `test_pal_250`, `188K CCC/f` (6,6%) auf `test_il_pal`** + **`1,74 ms` pro geskipptem B-Frame**!
- **Ansatz (zwei Stufen, A oder B):**
  - **Stufe A (einfach & 100% safe, z.B. `asm/scan_68080.s`):** Schneller 68080/AMMX Startcode-Scanner für `0x00 0x00 0x01` in 4-Byte- (SWAR: `(x - 0x01010101) & ~x & 0x80808080` sucht Nullbytes in 4B/step) oder 8-Byte-AMMX-Schritten (`load` + `pcmpeqb` gegen 0), danach Slice per `MOVE16` kopieren (für `copy_chunk`) bzw. nur Zeiger weiterschieben (für `skip_chunk`).
  - **Stufe B (Zero-Copy-Bonus):** Wenn `mpeg2dec->chunk_ptr == mpeg2dec->chunk_start` und der nächste Startcode innerhalb von `buf_start..buf_end` liegt (mit ≥16 Bytes Puffer am Ende), kann `mpeg2_parse` in `decode.c` direkt `mpeg2_slice(&decoder, code, slice_ptr)` ohne Umkopieren in `chunk_buffer` aufrufen! *(Vorsicht: am Stream-Ende / Buffer-Grenze immer sauber auf `chunk_buffer` zurückfallen, damit kein Overread über `buf_end` passiert!)*
- **Verifikation:** `make vob_bench vob_play` → `python tools/a6000_bench_safe.py bench` (alle 3 CRCs + Speed!).
- **Erwartung:** `-150K` bis `-185K CCC/f` (**+4,5% bis +6%** auf allen 3 Clips; B-Skip in `vob_play` ~8× schneller).

### Schritt 6.3 — Skipped-MB Batching (`do_motion_zero`/`reuse`) + abgerolltes `put_o_8` (U+V vereint) *(Ziel: 12%–18% Anteil auf PAL, 6%–8% auf VOB!)*
- **Problem:**
  - `MC Setup + Clamp + Addr` kostet **`153K–172K CCC/f` (3,7%–6,1%)**.
  - Auf `test_pal_250`/`test_il_pal` sind **67% aller MBs geskippt** (`272.775` Skips!), `put_o_8` allein frisst **`214K CCC/f` (7,3% des ganzen Decoders!)** + `put_o_16` **`141K CCC/f` (4,8%)**.
  - In [asm/slice_68080.s](asm/slice_68080.s) Zeilen 715–772 ruft `.skip_p_loop` / `.skip_b_loop` für **jeden einzelnen Skipped-MB** `do_motion_zero` / `do_motion_reuse` + `do_next_mb` auf → `2× muls.l`, Clamping, `xy_half`, `movem.l` und 3 Funktionsaufrufe (`put_o_16` + 2× `put_o_8`) pro MB!
- **Ansatz:**
  1. **`put_o_8` (und `put_o_16`) in `asm/mc_ammx.s`:** Für `height == 8` (progressive 4:2:0, 99% aller Calls!) die 8 `load/store/adda`-Zeilen komplett abrollen (kein `lsr`/`dbra`) oder speziellen `_mc_put_o_8x8_uv_reg`-Kernel bauen, der U und V direkt in einem Aufruf abarbeitet (spart 1× `jsr`/`rts` + Setup bei 711.092 Calls!).
  2. **Row-Batching in `.skip_p_loop` (`slice_68080.s`):** Berechne `k = min(mba_inc, (width - offset) >> 4)` (Anzahl Skips bis Zeilenende). Für diese `k` aufeinanderfolgenden P-Skips: `muls.l` nur **1×** am Anfang berechnen, dann Y (`k * 16` Bytes × 16 Zeilen mit `MOVE16`) und U/V (`k * 8` Bytes × 8 Zeilen mit `load`/`store`) in einer engen Schleife durchziehen!
  3. **Row-Precompute in `.skip_b_loop` (`slice_68080.s`):** Solange alle `k` Skips in derselben Zeile innerhalb der Clamp-Grenzen liegen (`0 <= 2*offset + mx <= limit_x` für Start & Ende), `xy_half`, Kernel-Pointer `(a6,d6.l)` und Startadressen **1×** berechnen, dann pro MB nur noch `ref += 16`, `dest += 16` (Y) bzw. `+8` (U/V) inkrementieren!
  4. **Bonus in `emit_mc_420_16`:** `muls.l` für Y/UV prüfen (z.B. `O_SLSTRIDE`/`O_VOFFSET` oder Shift-Add für `stride=720`? Vorsicht: muss für beliebige Breiten gelten, aber `O_OFFSET(a4)` in Register halten und `movem.l`-Redundanz zwischen `do_motion_frame` und `emit_mc_420_16` streichen!).
- **Verifikation:** `vasm -L` Odd-Branch-Check → `python tools/a6000_bench_safe.py all` (Harnesses + 3 Clips + exakte CRCs!).

### Schritt 6.4 — IDCT Mismatch/Sparse-Analyse & `IDCT_ADD` `STORE_ADD_ROW`-Pipelining *(Ziel: 30,8% auf `dvd_dump`!)*
- **Problem:**
  - `IDCT_ADD` (`19,0%`, `343–368 CCC/blk`) + `IDCT_COPY` (`11,8%`, `279–280 CCC/blk`) = **`30,8%` auf `dvd_dump`** (`13,06 ms/f`!).
  - Wegen MPEG-2 Mismatch (`dest[63] ^= 16`) greift `IDCT_COPY dc-only` **0,0%** und `r2=0` nur **1,3%–3,8%** — trotzdem führen wir bei **97% aller Blöcke** `16× or.l` (bzw. `32× or.l`) umsonst aus!
- **Ansatz (zuerst kurz per Host-Skript echte Block-Sparsity ohne `block[63]=16` messen!):**
  1. **Host-Statistik (5 Minuten, ohne A6000):** Mit einem kleinen C/Python-Check auf `dvd_dump` & `test_pal_250` messen, wie viele Blöcke bei Intra (`idct_copy`) wirklich DC-only sind (inkl. `block[63]==16`) und wie oft Zeilen 4–7 abgesehen von `block[63]==16` leer sind!
  2. **`IDCT_COPY` DC-only mit Mismatch-Check (100% bit-exakt):** Genau wie bei `IDCT_ADD` (`last == 0` / kein AC aus `_vlc_b14/b15_reg` zurückgeben!): Wenn kein AC-Koeffizient dekodiert wurde UND `(block[0] & 0x70) != 0x40`, reicht ein einzelner konstanter DC-Wert für alle 8×8 Pixel + `clr.w (a0); clr.w 126(a0)`! Spart komplette 32× `or.l`-Scans bei Intra-Blöcken!
  3. **16× `or.l`-Scan eliminieren:** Wenn `_vlc_*_reg` bereits ein Flag/Maske (z.B. `or.w d4,d7`? Achtung `d7=64`, oder oberes Wort eines freien Registers bzw. `last_row` trackt) liefert, entfallen die 16× `or.l` in `idct_copy` & `idct_add` komplett (oder wenn `r2=0` echt <4% ist, kann der ganze 16× `or.l`-Scan testweise gegen VLC-Flag getauscht werden!).
  4. **`STORE_ADD_ROW` Pipelining in `asm/idct_ammx.s`:** `IDCT_ADD` kostet `+63..89 CCC` mehr als `IDCT_COPY` wegen `load (a1); 2× vperm; 2× paddw; packuswb; store (a1)` seriell pro Zeile. Zwei Zeilen überlappen (`load` von Zeile `i+1` vor `packuswb`/`store` von Zeile `i` ausgeben, DDR3-Read/Write-Turnaround reduzieren durch Vorab-Laden von 2–4 Zeilen in freie E-Register oder 2er-Paare!).
- **Verifikation:** `idct_harness` (`memcmp==0` / exakter Fehlervergleich) + `python tools/a6000_bench_safe.py bench` (exakte 3 CRCs!).

### Schritt 6.5 — Slice-Control (`Intra DC`, `MB modes/CBP/MBA`) & VLC `B14/NI` Feintuning
- **Problem:**
  - `MB modes/CBP/MBA` = `104K–141K CCC/f` (3,4%–3,8%), `Intra DC + call glue` = `48K–107K CCC/f` (1,8%–2,5%, `~54 CCC/blk` auf `dvd_dump`!).
  - `VLC_B14` hat `11,7%` `lt02`-Misses (`52 CCC/coeff`), `VLC_NI` auf PAL `7,0%` `lt02`-Misses (`46 CCC/coeff`).
- **Ansatz:**
  - `do_intra_dct`: `get_luma/chroma_dc_dct_diff` straffen (kombinierte LUT statt Branches + Register-Spill reduzieren; `O_DCPRED`/`O_DCPREC` caching).
  - `MB modes/CBP/MBA`: `mba_inc == 1` (häufigster Fall: `bit_buf < 0` → `1`-Bit!) per sofortigem `tst.l d0; bmi.s .mb_loop_fast` ohne `_MBA_5`-Tabellenlookup abhandeln! (Im Durchschnitt sind >50% aller MBA-Codes das einzelne `1`-Bit = kein Skip → spart pro MB `cmpi`, `rol`, `andi`, `subq`, `lea`, `adda`, 2× `move.b`, `lsl`, `add`!)
  - `VLC_B14/NI`: Prüfen, ob eine größere Fast-LUT (11-Bit = 8 KB für B14/NI) die `7%–11,7%` `lt02`-Misses halbiert ohne den 68080 D-Cache zu sprengen (auf A6000 gegenmessen!).
- **Verifikation:** `python tools/a6000_bench_safe.py bench` + ggf. frischer `tools/deep_prof/run_deep_prof.py`-Lauf zum Nachmessen der neuen Flaschenhälse!

---

## 7. Vorgemerkte spätere Phasen (erst nach Phase 6!)

- **Phase 7 — AC-3 Audio-Optimierung (`mpega_rudi_combo` / `LIBS:mpega.library`):**
  - Aktuell kostet AC-3 im Live-Betrieb **`1,51 ms/Frame` (`486 ms` = 9,8% auf `dvd_dump`)**, MP2 **`1,02 ms/Frame` (4,3%)**. Eigenes Projekt/Repo, separat nach Phase 6 angehen.
- **Phase 8 — Visuell-identische Fast-Modi (`--fast` CLI-Flag, User-Wunsch aus `/grill-me` Option 3):**
  - Standard-Pfad bleibt 100% bit-exakt; hinter `--fast` können extrem schnelle Approximationen aktiviert werden:
    1. **4-wide AMMX-Dequant via `pmulh E0,E1,E2`** (auf echtem A6000 bereits als funktionsfähig verifiziert!) — ersetzt skalares `mulu.w` im VLC-Innerloop (VLC ist `38%–45%`!).
    2. **Mismatch-relaxed Sparse-IDCT** (ignoriert `block[63]=16` für `r2=0` / 4×4-Skip — halbiert IDCT-Arbeit bei vielen Blöcken mit max ±1 LSB Differenz).
    3. **Fast-Halfpel-MC (`put_xy`/`avg_xy` ohne Error-Korrektur-Term `AVG4_BYTE`)** — spart 5 AMMX-Instruktionen pro 8 Pixel auf den teuersten `dvd_dump`-MC-Kernels (`put_xy_16` + `avg_xy_16` = `181K CCC/f`).
- **Phase 9 — Echter DVD-Player (1-GB-`.VOB`-Streaming & UX):**
  - Chunked Disk-Streaming-Demuxer (statt komplettes `.VOB` in RAM laden), sauberes `CTRL-C` / Window-Close-Handling, A/V-PTS-Drift-Korrektur über lange Laufzeiten, optional Seek.
