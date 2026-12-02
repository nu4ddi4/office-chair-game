"""Run the headless checks for the play feedback, the round countdown and the aiming fixes."""

import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile

PROJECT = Path(__file__).resolve().parents[1]


def check_round_count_source():
    """The HUD must take the round count from the session, not from a literal /3."""
    source = (PROJECT / "view.gd").read_text(encoding="utf-8")
    hardcoded = [line.strip() for line in source.splitlines() if "%d/3" in line]
    if hardcoded:
        print(f"view.gd hardcodes the shift round count: {hardcoded}")
        return 1
    if "session.SHIFT_ROUNDS" not in source:
        print("view.gd does not read session.SHIFT_ROUNDS")
        return 1
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    args = parser.parse_args()
    if check_round_count_source():
        return 1
    with tempfile.TemporaryDirectory(prefix="gameplay-ux-") as temp:
        home = Path(temp)
        env = dict(os.environ, XDG_DATA_HOME=str(home), XDG_CONFIG_HOME=str(home), XDG_CACHE_HOME=str(home))
        result = subprocess.run(
            [args.godot, "--headless", "--path", str(PROJECT), "--script", "res://tests/gameplay_ux.gd"],
            capture_output=True,
            text=True,
            env=env,
            timeout=180,
        )
        output = result.stdout + result.stderr
        if result.returncode != 0 or "GAMEPLAY_UX_TEST passed" not in output:
            print(output)
            print(f"gameplay ux test failed with exit code {result.returncode}")
            return 1
        if "ERROR" in output:
            print(output)
            print("gameplay ux test logged engine errors")
            return 1
    print("GAMEPLAY_UX_TEST passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
