import os, re, subprocess, time

AMIGA_TOOL = r"D:\programmier_ordner\my_crossdev\Tools\amiga_tool.py"
RELAY = r"C:\Users\Papa\Documents\Codex\a6000-relay.py"
PROJ = r"D:\programmier_ordner\Apollocrossdev_windows\mpeg2_video_decoder"

ENV = os.environ.copy()
ENV["AMIGA_HOST"] = "192.168.178.51"
ENV["AMIGA_PORT"] = "7846"

def load_token():
    if "AMIGA_TOKEN" in ENV:
        return
    p = os.path.expandvars(r"%TEMP%\apollo-a6000-update\mcp\A6000-AmiAgent")
    txt = open(p, "r", encoding="utf-8", errors="ignore").read()
    m = re.search(r'(?im)\bTOKEN\s*(?:=\s*|\s+)(?:"([^"]+)"|(\S+))', txt)
    if not m:
        raise RuntimeError("TOKEN not found")
    ENV["AMIGA_TOKEN"] = m.group(1) or m.group(2)

def amiga(*args, timeout=180):
    return subprocess.check_output(
        ["python", AMIGA_TOOL] + list(args),
        stderr=subprocess.STDOUT, timeout=timeout, env=ENV
    ).decode("utf-8", errors="replace")

def main():
    load_token()
    print("Powering ON A6000...", flush=True)
    subprocess.run(["python", RELAY, "on"], check=True)
    try:
        print("Waiting for A6000 probe...", flush=True)
        for _ in range(30):
            try:
                out = amiga("probe", timeout=5)
                print("Probe OK:\n" + out.strip(), flush=True)
                break
            except Exception:
                time.sleep(2)
        else:
            raise RuntimeError("A6000 probe timed out")

        print("Uploading vob_bench, vob_bench_prof, test_pal_250.m2v, ref_10.yuv...", flush=True)
        amiga("write", "RAM:vob_bench", os.path.join(PROJ, "vob_bench"), timeout=60)
        amiga("write", "RAM:vob_bench_prof", os.path.join(PROJ, "vob_bench_prof"), timeout=60)
        amiga("write", "RAM:test_pal_250.m2v", os.path.join(PROJ, "tests", "test_pal_250.m2v"), timeout=120)
        amiga("write", "RAM:test_pal_10.m2v", os.path.join(PROJ, "tests", "test_pal_10.m2v"), timeout=60)
        amiga("write", "RAM:ref_10.yuv", os.path.join(PROJ, "tests", "ref_10.yuv"), timeout=120)

        for label, cmd in [
            ("C-Baseline 250f (pure --no-crc)", "RAM:vob_bench RAM:test_pal_250.m2v --no-crc"),
            ("C-Baseline 250f (with FNV1a CRC)", "RAM:vob_bench RAM:test_pal_250.m2v"),
            ("C-Baseline 10f (memcmp==0 vs ref_10.yuv)", "RAM:vob_bench RAM:test_pal_10.m2v --verify RAM:ref_10.yuv"),
            ("C-Baseline 250f (CCC Stage Profile)", "RAM:vob_bench_prof RAM:test_pal_250.m2v --no-crc"),
        ]:
            print(f"\n=== {label} ===", flush=True)
            try:
                out = amiga("shell", cmd, timeout=180)
                print(out.strip(), flush=True)
            except subprocess.CalledProcessError as e:
                print(e.output.decode("utf-8", errors="replace").strip(), flush=True)

        amiga("shell", "Delete RAM:vob_bench RAM:vob_bench_prof RAM:test_pal_250.m2v RAM:test_pal_10.m2v RAM:ref_10.yuv QUIET", timeout=30)
    finally:
        print("Powering OFF A6000...", flush=True)
        subprocess.run(["python", RELAY, "off"], check=False)

if __name__ == "__main__":
    main()
