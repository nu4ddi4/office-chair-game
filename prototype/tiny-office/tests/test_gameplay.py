"""Run the headless gameplay checks: goal boxes, coyote time, jump buffer, seats."""

import argparse
from pathlib import Path
import subprocess
import sys

PROJECT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    args = parser.parse_args()
    result = subprocess.run(
        [args.godot, "--headless", "--path", str(PROJECT), "--script", "res://tests/gameplay_check.gd"],
        capture_output=True,
        text=True,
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
