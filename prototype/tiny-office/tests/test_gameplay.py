"""Run the headless gameplay checks: puzzle rules, coyote time, jump buffer, seats."""

import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile

PROJECT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="gameplay-") as temp:
        home = Path(temp)
        env = dict(os.environ, XDG_DATA_HOME=str(home), XDG_CONFIG_HOME=str(home), XDG_CACHE_HOME=str(home))
        result = subprocess.run(
            [args.godot, "--headless", "--path", str(PROJECT), "--script", "res://tests/gameplay_check.gd"],
            capture_output=True,
            text=True,
            env=env,
            timeout=300,
        )
    output = result.stdout + result.stderr
    print(output.strip())
    if "GAMEPLAY_CHECK" not in output:
        sys.exit("Gameplay checks did not run")
    if "FAIL" in output or result.returncode != 0:
        sys.exit("Gameplay checks failed")
    if "ERROR:" in output:
        sys.exit("Godot reported an error")


if __name__ == "__main__":
    main()
