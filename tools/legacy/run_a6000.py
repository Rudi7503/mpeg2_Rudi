import os, re, sys, subprocess, time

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
    args = sys.argv[1:]
    keep_on = False
    no_relay = False
    if "--keep-on" in args:
        keep_on = True
        args = [a for a in args if a != "--keep-on"]
    if "--no-relay" in args:
        no_relay = True
        keep_on = True
        args = [a for a in args if a != "--no-relay"]
    if len(args) < 1:
        print("Usage: python run_a6000.py [--keep-on] [--no-relay] <binary_rel> [args...]")
        sys.exit(1)
    bin_name = args[0]
    cmd_args = " ".join(args[1:])
    load_token()
    if not no_relay:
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

        remote_bin = f"RAM:{os.path.basename(bin_name)}"
        amiga("write", remote_bin, os.path.join(PROJ, bin_name), timeout=60)
        cmd = f"{remote_bin} {cmd_args}".strip()
        print(f"Running: {cmd}", flush=True)
        try:
            out = amiga("shell", cmd, timeout=180)
            print(out.strip(), flush=True)
        except subprocess.CalledProcessError as e:
            print(e.output.decode("utf-8", errors="replace").strip(), flush=True)
        amiga("shell", f"Delete {remote_bin} QUIET", timeout=30)
    finally:
        if keep_on:
            print("A6000 bleibt eingeschaltet.", flush=True)
        else:
            print("Powering OFF A6000...", flush=True)
            subprocess.run(["python", RELAY, "off"], check=False)

if __name__ == "__main__":
    main()
