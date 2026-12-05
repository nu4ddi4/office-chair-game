"""Run several rooms on one open server: create, join by code, refuse a wrong code, keep rooms apart."""

import argparse
from contextlib import ExitStack
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import time

PROJECT = Path(__file__).resolve().parents[1]


def launch(stack, command, log):
    home = log.parent / log.stem
    home.mkdir()
    env = dict(os.environ, XDG_DATA_HOME=str(home), XDG_CONFIG_HOME=str(home), XDG_CACHE_HOME=str(home))
    with log.open("w", encoding="utf-8") as output:
        process = subprocess.Popen(command, stdout=output, stderr=subprocess.STDOUT, env=env)
    stack.callback(stop, process)
    return process


def stop(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=3)


def wait_for(process, log, pattern):
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        found = re.search(pattern, log.read_text(encoding="utf-8", errors="replace"))
        if found:
            return found
        if process.poll() is not None:
            break
        time.sleep(0.05)
    raise RuntimeError(f"Missing {pattern} in {log.name}:\n" + log.read_text(encoding="utf-8", errors="replace"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="rooms-") as temp, ExitStack() as stack:
        root = Path(temp)
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
            probe.bind(("127.0.0.1", 0))
            port = probe.getsockname()[1]
        config = root / "server.cfg"
        # No room key: an open server, where only room codes keep games apart.
        config.write_text(f'[server]\nbind_address="127.0.0.1"\nport={port}\nroom_key=""\nmax_rooms=4\n')
        base = [args.godot, "--headless", "--path", str(PROJECT), "--max-fps", "60"]
        server_log = root / "server.log"
        server = launch(stack, base + ["--", "--server", "--config", str(config)], server_log)
        wait_for(server, server_log, r"TINY_OFFICE_READY .*open=true")
        client = base + ["--script", "res://tests/rooms_client.gd", "--", str(port)]
        logs = {name: root / f"{name}.log" for name in ("host", "solo", "guest", "stranger")}
        host = launch(stack, client + ["host"], logs["host"])
        host_code = wait_for(host, logs["host"], r"ROOM_CODE=([A-Z0-9]{6})").group(1)
        solo = launch(stack, client + ["solo"], logs["solo"])
        solo_code = wait_for(solo, logs["solo"], r"ROOM_CODE=([A-Z0-9]{6})").group(1)
        if host_code == solo_code:
            raise RuntimeError("Two rooms got the same code")
        guest = launch(stack, client + ["guest", host_code[:3].lower() + "-" + host_code[3:].lower()], logs["guest"])
        wrong = next(code for code in ("ZZZZZZ", "YYYYYY") if code not in (host_code, solo_code))
        stranger = launch(stack, client + ["stranger", wrong], logs["stranger"])
        processes = {"host": host, "solo": solo, "guest": guest, "stranger": stranger}
        for name, process in processes.items():
            if process.wait(timeout=60) != 0:
                raise RuntimeError(f"{name} failed:\n" + logs[name].read_text(encoding="utf-8", errors="replace"))
        texts = {path.name: path.read_text(encoding="utf-8", errors="replace") for path in root.glob("*.log")}
        for name, text in texts.items():
            if "ERROR:" in text:
                raise RuntimeError(f"Godot reported an error in {name}:\n{text}")
        if texts["server.log"].count("TINY_OFFICE_ROOM ") != 4:
            raise RuntimeError("Expected two rooms made, one join and one reconnect:\n" + texts["server.log"])
        if host_code in texts["server.log"] or solo_code in texts["server.log"]:
            raise RuntimeError("Server log contains a room invite")
        for name in processes:
            print(next(line for line in texts[f"{name}.log"].splitlines() if "ROOMS_TEST passed" in line))
    print("ROOMS_TEST passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
