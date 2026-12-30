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
        for _ in range(30):
            try:
                amiga("probe", timeout=5)
                print("A6000 Probe OK!", flush=True)
                break
            except Exception:
                time.sleep(2)
        else:
            raise RuntimeError("A6000 probe timed out")

        print("Uploading vob_bench + dvd_dump_small.vob...", flush=True)
        amiga("write", "RAM:vob_bench", os.path.join(PROJ, "vob_bench"), timeout=60)
        amiga("write", "RAM:dvd_dump_small.vob", os.path.join(PROJ, "tests", "dvd_dump_small.vob"), timeout=120)

        print("Playing dvd_dump_small.vob on A6000 SAGA screen (--display --no-crc --loops 2)...", flush=True)
        out = amiga("shell", "RAM:vob_bench RAM:dvd_dump_small.vob --display --no-crc --loops 2", timeout=180)
        print(out.strip(), flush=True)

        amiga("shell", "Delete RAM:vob_bench RAM:dvd_dump_small.vob QUIET", timeout=30)
    finally:
        print("A6000 bleibt eingeschaltet (wie gewünscht).", flush=True)

if __name__ == "__main__":
    main()
