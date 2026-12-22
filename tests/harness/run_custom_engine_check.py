"""Runs custom_engine_check.lua on the gmodkit server and copies the JSON out.

usage: python run_custom_engine_check.py <output.json>
Needs the server up with the engines-p1 profile (python -m gmodkit up engines-p1, run from
E:/GMODDS/gmodkit). Prints the problems the check found and the Lua error count.
"""
import json, shutil, subprocess, sys, time
from pathlib import Path

KIT = Path("E:/GMODDS/gmodkit")
SCRIPT = Path(__file__).with_name("custom_engine_check.lua")
DATA = Path("E:/GMODDS/server/garrysmod/data/ace_custom_engine_check.json")


def kit(*args):
    r = subprocess.run([sys.executable, "-m", "gmodkit", *args], cwd=KIT, capture_output=True, text=True)
    return r.stdout + r.stderr


def main(out):
    kit("lua", "--file", str(SCRIPT))
    for _ in range(120):
        time.sleep(2)
        status = json.loads(kit("lua", "return CUSTOM_CHECK_STATUS"))[0]
        if status != "running":
            break
    if status != "done":
        sys.exit("check did not finish: " + status)
    shutil.copyfile(DATA, out)
    result = json.loads(Path(out).read_text(encoding="utf-8"))
    print("ok" if result.get("ok") else "PROBLEMS", *result.get("problems", []), sep="\n  ")
    print(kit("errors").strip().splitlines()[-1])


if __name__ == "__main__":
    main(sys.argv[1])
