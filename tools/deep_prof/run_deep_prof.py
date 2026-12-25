import os, re, sys, time, subprocess

AMIGA_TOOL = r"D:\programmier_ordner\my_crossdev\Tools\amiga_tool.py"
RELAY      = r"C:\Users\Papa\Documents\Codex\a6000-relay.py"
HERE       = os.path.dirname(os.path.abspath(__file__))
PROJ       = os.path.abspath(os.path.join(HERE, "..", ".."))
PROF_DIR   = os.path.join(HERE, "build")

ENV = os.environ.copy()
ENV["AMIGA_HOST"] = "192.168.178.51"
ENV["AMIGA_PORT"] = "7846"

def load_token():
    p = os.path.expandvars(r"%TEMP%\apollo-a6000-update\mcp\A6000-AmiAgent")
    txt = open(p, "r", encoding="utf-8", errors="ignore").read()
    m = re.search(r'(?im)\bTOKEN\s*(?:=\s*|\s+)(?:"([^"]+)"|(\S+))', txt)
    ENV["AMIGA_TOKEN"] = m.group(1) or m.group(2)

def relay(state):
    out = subprocess.check_output(["python", RELAY, state], stderr=subprocess.STDOUT, timeout=30).decode("utf-8", errors="replace").strip()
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
            r = subprocess.run(["python", AMIGA_TOOL, "probe"], capture_output=True, text=True, timeout=5, env=ENV)
            if r.returncode == 0 and ("OK" in r.stdout or "pong" in r.stdout.lower() or "AmiAgent" in r.stdout or r.stdout.strip()):
                print(f"[BOOT] A6000 online after {i} probes ({r.stdout.strip()})", flush=True)
                return True
        except Exception:
            pass
        time.sleep(delay)
    raise RuntimeError("A6000 did not come online in time!")

def main():
    load_token()
    try:
        relay("on")
        wait_for_a6000()

        print("\n=== UPLOADING BINARIES & TEST CLIPS TO RAM: ===", flush=True)
        uploads = [
            ("RAM:vob_bench",       os.path.join(PROJ, "vob_bench")),
            ("RAM:vob_deep_prof",   os.path.join(PROF_DIR, "vob_deep_prof")),
            ("RAM:vob_play_prof",   os.path.join(PROF_DIR, "vob_play_prof")),
            ("RAM:dvd_dump.vob",    os.path.join(PROJ, "tests", "dvd_dump_small.vob")),
            ("RAM:test_pal_250.m2v",os.path.join(PROJ, "tests", "test_pal_250.m2v")),
            ("RAM:test_il_pal.m2v", os.path.join(PROJ, "tests", "test_interlaced_pal.m2v")),
            ("RAM:test_pal_av.vob", os.path.join(PROJ, "tests", "test_pal_av.vob")),
        ]
        for dst, src in uploads:
            if not os.path.exists(src):
                print(f"MISSING FILE: {src}", flush=True)
                sys.exit(1)
            am("write", dst, src)

        print("\n================ 1. UNINSTRUMENTED BASELINE (vob_bench) ================", flush=True)
        for clip in ("RAM:dvd_dump.vob", "RAM:test_pal_250.m2v", "RAM:test_il_pal.m2v"):
            print(f"\n>>> vob_bench {clip} --no-crc", flush=True)
            am("shell", f"RAM:vob_bench {clip} --no-crc")

        print("\n================ 2. DEEP 68080 CCC PROFILE (vob_deep_prof) ================", flush=True)
        for clip in ("RAM:dvd_dump.vob", "RAM:test_pal_250.m2v", "RAM:test_il_pal.m2v"):
            print(f"\n>>> vob_deep_prof {clip} --crc", flush=True)
            am("shell", f"RAM:vob_deep_prof {clip} --crc")

        print("\n================ 3. LIVE VOB_PLAY PROFILE (vob_play_prof) ================", flush=True)
        print("\n>>> vob_play_prof RAM:dvd_dump.vob", flush=True)
        am("shell", "RAM:vob_play_prof RAM:dvd_dump.vob")
        print("\n>>> vob_play_prof RAM:dvd_dump.vob --fast-b", flush=True)
        am("shell", "RAM:vob_play_prof RAM:dvd_dump.vob --fast-b")
        print("\n>>> vob_play_prof RAM:test_pal_av.vob", flush=True)
        am("shell", "RAM:vob_play_prof RAM:test_pal_av.vob")
    finally:
        print("\n=== POWERING OFF A6000 (MANDATORY) ===", flush=True)
        relay("off")

if __name__ == "__main__":
    main()
