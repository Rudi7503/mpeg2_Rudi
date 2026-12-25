#!/usr/bin/env python3
"""
Safe A6000 benchmark & verification runner for mpeg2_video_decoder.
ALWAYS powers OFF the A6000 in finally: (no exceptions!).

Usage (Windows PowerShell):
  python tools/a6000_bench_safe.py bench         # vob_bench: 3 clips speed + exact CRC check
  python tools/a6000_bench_safe.py play          # vob_play: dvd_dump (normal + --fast-b) + test_pal_av
  python tools/a6000_bench_safe.py fast          # compare exact default (CRCs) vs --fast mode
  python tools/a6000_bench_safe.py harnesses     # idct_harness + mc_harness
  python tools/a6000_bench_safe.py all           # harnesses + bench + play
"""
import os, re, sys, time, subprocess

AMIGA_TOOL = r"D:\programmier_ordner\my_crossdev\Tools\amiga_tool.py"
RELAY      = r"C:\Users\Papa\Documents\Codex\a6000-relay.py"
HERE       = os.path.dirname(os.path.abspath(__file__))
PROJ       = os.path.abspath(os.path.join(HERE, ".."))

EXPECTED_CRCS = {
    "RAM:dvd_dump.vob":     "0x2882BAB4",
    "RAM:test_pal_250.m2v": "0xFAF7A23F",
    "RAM:test_il_pal.m2v":  "0x0583A6A6",
}

ENV = os.environ.copy()
ENV["AMIGA_HOST"] = "192.168.178.51"
ENV["AMIGA_PORT"] = "7846"


def load_token():
    p = os.path.expandvars(r"%TEMP%\apollo-a6000-update\mcp\A6000-AmiAgent")
    txt = open(p, "r", encoding="utf-8", errors="ignore").read()
    m = re.search(r'(?im)\bTOKEN\s*(?:=\s*|\s+)(?:"([^"]+)"|(\S+))', txt)
    ENV["AMIGA_TOKEN"] = m.group(1) or m.group(2)


def relay(state):
    out = subprocess.check_output(
        ["python", RELAY, state], stderr=subprocess.STDOUT, timeout=30
    ).decode("utf-8", errors="replace").strip()
    print(f"[RELAY {state.upper()}] {out}", flush=True)


def am(*args, timeout=180):
    out = subprocess.check_output(
        ["python", AMIGA_TOOL] + list(args),
        stderr=subprocess.STDOUT, timeout=timeout, env=ENV
    ).decode("utf-8", errors="replace").strip()
    print(out, flush=True)
    return out


def wait_for_a6000(max_tries=45, delay=2.0):
    for i in range(1, max_tries + 1):
        try:
            r = subprocess.run(
                ["python", AMIGA_TOOL, "probe"],
                capture_output=True, text=True, timeout=5, env=ENV
            )
            if r.returncode == 0 and r.stdout.strip():
                print(f"[BOOT] A6000 online after {i} probes", flush=True)
                return True
        except Exception:
            pass
        time.sleep(delay)
    raise RuntimeError("A6000 did not come online in time!")


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "bench"
    load_token()
    failures = []
    try:
        relay("on")
        wait_for_a6000()

        if mode in ("harnesses", "all"):
            for bin_name in ("idct_harness", "mc_harness"):
                src = os.path.join(PROJ, bin_name)
                if os.path.exists(src):
                    am("write", f"RAM:{bin_name}", src)
                    print(f"\n>>> {bin_name}", flush=True)
                    out = am("shell", f"RAM:{bin_name}")
                    if "FAIL" in out:
                        failures.append(f"{bin_name} reported FAIL")

        if mode in ("bench", "all"):
            am("write", "RAM:vob_bench", os.path.join(PROJ, "vob_bench"))
            am("write", "RAM:dvd_dump.vob", os.path.join(PROJ, "tests", "dvd_dump_small.vob"))
            am("write", "RAM:test_pal_250.m2v", os.path.join(PROJ, "tests", "test_pal_250.m2v"))
            am("write", "RAM:test_il_pal.m2v", os.path.join(PROJ, "tests", "test_interlaced_pal.m2v"))

            print("\n=== SPEED (--no-crc) ===", flush=True)
            for clip in ("RAM:dvd_dump.vob", "RAM:test_pal_250.m2v", "RAM:test_il_pal.m2v"):
                print(f"\n>>> vob_bench {clip} --no-crc", flush=True)
                am("shell", f"RAM:vob_bench {clip} --no-crc")

            print("\n=== BIT-EXACT CRC VERIFICATION ===", flush=True)
            for clip, exp in EXPECTED_CRCS.items():
                print(f"\n>>> vob_bench {clip} (expect {exp})", flush=True)
                out = am("shell", f"RAM:vob_bench {clip}")
                if exp.lower() not in out.lower():
                    failures.append(f"CRC MISMATCH on {clip}: expected {exp}")

        if mode == "fast":
            am("write", "RAM:vob_bench", os.path.join(PROJ, "vob_bench"))
            am("write", "RAM:vob_play", os.path.join(PROJ, "vob_play"))
            am("write", "RAM:dvd_dump.vob", os.path.join(PROJ, "tests", "dvd_dump_small.vob"))
            am("write", "RAM:test_pal_250.m2v", os.path.join(PROJ, "tests", "test_pal_250.m2v"))
            am("write", "RAM:test_il_pal.m2v", os.path.join(PROJ, "tests", "test_interlaced_pal.m2v"))

            print("\n=== DEFAULT BIT-EXACT CRC CHECK ===", flush=True)
            for clip, exp in EXPECTED_CRCS.items():
                print(f"\n>>> vob_bench {clip} (expect {exp})", flush=True)
                out = am("shell", f"RAM:vob_bench {clip}")
                if exp.lower() not in out.lower():
                    failures.append(f"CRC MISMATCH on {clip}: expected {exp}")

            print("\n=== --FAST MODE SPEED (--no-crc) ===", flush=True)
            for clip in ("RAM:dvd_dump.vob", "RAM:test_pal_250.m2v", "RAM:test_il_pal.m2v"):
                print(f"\n>>> vob_bench {clip} --fast --no-crc", flush=True)
                am("shell", f"RAM:vob_bench {clip} --fast --no-crc")

            print("\n>>> RAM:vob_play RAM:dvd_dump.vob --fast", flush=True)
            am("shell", "RAM:vob_play RAM:dvd_dump.vob --fast")

        if mode in ("play", "all"):
            am("write", "RAM:vob_play", os.path.join(PROJ, "vob_play"))
            if mode == "play":
                am("write", "RAM:dvd_dump.vob", os.path.join(PROJ, "tests", "dvd_dump_small.vob"))
            am("write", "RAM:test_pal_av.vob", os.path.join(PROJ, "tests", "test_pal_av.vob"))

            for cmd in (
                "RAM:vob_play RAM:dvd_dump.vob",
                "RAM:vob_play RAM:dvd_dump.vob --fast-b",
                "RAM:vob_play RAM:test_pal_av.vob",
            ):
                print(f"\n>>> {cmd}", flush=True)
                am("shell", cmd)
    finally:
        print("\n=== POWERING OFF A6000 (MANDATORY) ===", flush=True)
        relay("off")

    if failures:
        print("\n!!! FAILURES DETECTED !!!", flush=True)
        for f in failures:
            print("  -", f, flush=True)
        sys.exit(1)
    print("\nALL CHECKS PASSED!", flush=True)


if __name__ == "__main__":
    main()
