"""Check the packaged notices, the Debian control text and the dist/ handling.

Runs without Godot and without dpkg, so it can verify the packaging strings on any machine.
"""

import hashlib
import json
import importlib.util
from pathlib import Path
import sys
import tarfile
import tempfile
import zipfile

PROJECT = Path(__file__).resolve().parents[1]
failures = []


def check(condition, label):
    if condition:
        print("PACKAGING_TEST ok: " + label)
    else:
        failures.append(label)
        print("PACKAGING_TEST fail: " + label)


def load_build():
    spec = importlib.util.spec_from_file_location("tiny_office_build", PROJECT / "build.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def tar_member(archive_path, name):
    with tarfile.open(archive_path, "r:gz") as archive:
        return archive.extractfile(name).read().decode("utf-8")


def zip_member(archive_path, name):
    with zipfile.ZipFile(archive_path) as archive:
        return archive.read(name).decode("utf-8")


def test_notices(build, work):
    """Every package describes this game, its engine and, for clients, the bundled font and voice libraries."""
    executable = work / "fake-executable"
    executable.write_bytes(b"#!/bin/sh\n")
    output = work / "out"
    output.mkdir()
    client = build.archive_distribution("linux", executable, work, output)
    server = build.archive_distribution("server", executable, work, output)
    windows = build.archive_distribution("windows", executable, work, output)

    client_notices = tar_member(client, "TinyOffice-Linux/LICENSES.txt")
    font_license = (PROJECT / "licenses" / "OFL.txt").read_text(encoding="utf-8")
    check(client_notices.startswith("SMALL BUSINESS"), "the client notices start with the product name")
    check("Godot Engine" in client_notices, "the client notices include the engine")
    check(font_license in client_notices, "the client notices include the font licence")
    voice_license = (PROJECT / "licenses" / "VOICE.txt").read_text(encoding="utf-8")
    check(voice_license in client_notices, "the client notices include the voice chat libraries")
    check("Noto Sans KR" in client_notices, "the client notices attribute the font")
    check("godot/" not in client_notices, "the client notices do not point at the retired tree")
    check("Security Lab" not in client_notices, "the retired game is not credited")
    check("Quaternius" not in client_notices, "unused third-party assets are not credited")
    check("Black Han Sans" in client_notices and "Gaegu" in client_notices,
          "the bundled display and handwriting fonts are credited")

    server_notices = tar_member(server, "TinyOffice-Linux-Server/LICENSES.txt")
    check(server_notices.startswith("SMALL BUSINESS"), "the server notices start with the product name")
    check("Godot Engine" in server_notices, "the server notices include the engine")
    check(font_license not in server_notices, "the server does not ship the font licence")
    check(voice_license not in server_notices, "the server does not ship the voice chat licences")

    windows_notices = zip_member(windows, "TinyOffice-Windows/LICENSES.txt")
    check(windows_notices.startswith("SMALL BUSINESS"), "the Windows notices start with the product name")
    check(font_license in windows_notices, "the Windows notices include the font licence")
    check(voice_license in windows_notices, "the Windows notices include the voice chat libraries")
    check(zip_member(windows, "TinyOffice-Windows/README.md").startswith("# SMALL BUSINESS"),
          "the Windows package carries the README")

    readme = tar_member(client, "TinyOffice-Linux/README.md")
    check("SMALL BUSINESS" in readme, "the client package carries the README")

    game = (PROJECT / "licenses" / "GAME.txt").read_text(encoding="utf-8")
    check("nu4ddi4" in game, "the game notice names the contributors")
    engine = (PROJECT / "licenses" / "ENGINE.txt").read_text(encoding="utf-8")
    check(engine.startswith("Godot Engine"), "the engine notice starts at the engine section")


def test_control(build):
    """The Debian package describes SMALL BUSINESS, not the retired prototype."""
    text = build.control_text("0.2.0", 12000)
    check(text.startswith("Package: tiny-office\n"), "the package name is kept")
    check("Version: 0.2.0" in text, "the version comes from project.godot")
    check("Maintainer: SMALL BUSINESS contributors" in text, "the maintainer matches the product")
    check("Description: SMALL BUSINESS cooperative office climbing puzzle" in text,
          "the description names the product")
    check("Tiny Office" not in text and "escape an office" not in text,
          "the old product text is gone")
    check("Installed-Size: 12000" in text, "the installed size is written in KiB")
    lines = text.splitlines()
    start = lines.index("Description: SMALL BUSINESS cooperative office climbing puzzle")
    extended = lines[start + 1:]
    check(bool(extended) and all(line.startswith(" ") and line.strip() for line in extended),
          "the long description lines are indented continuation lines")


def test_dist(build, work):
    """A package from an earlier build must not reach this build's checksums or artifact."""
    dist = work / "dist"
    dist.mkdir(parents=True)
    stale = [dist / "tiny-office_0.1.0_amd64.deb", dist / "TinyOffice-Linux.tar.gz"]
    for path in stale:
        path.write_bytes(b"previous build")
    keep = dist / "notes.txt"
    keep.write_text("mine", encoding="utf-8")
    removed = build.clean_distribution(dist)
    check(all(not path.exists() for path in stale), "previous artifacts are removed")
    check(set(removed) == {path.name for path in stale}, "the removed artifacts are reported")
    check(keep.exists(), "a file that is not an artifact is left alone")

    fresh = work / "build" / "TinyOffice-Windows.zip"
    fresh.parent.mkdir()
    fresh.write_bytes(b"this build")
    published = build.publish_artifacts([fresh], dist)
    check([path.name for path in published] == ["TinyOffice-Windows.zip"], "only this build is published")
    sums = (dist / "SHA256SUMS.txt").read_text(encoding="ascii")
    expected = hashlib.sha256(b"this build").hexdigest()
    check(sums.strip().splitlines() == [f"{expected}  TinyOffice-Windows.zip"],
          "the checksum list holds exactly this build's artifacts")


def test_update_manifest(build, work):
    work.mkdir()
    version = build.project_version()
    client_files = [
        work / "TinyOffice-Windows.zip",
        work / "TinyOffice-Linux.tar.gz",
        work / f"tiny-office_{version}_amd64.deb",
    ]
    for path in client_files:
        path.write_bytes(path.name.encode("utf-8"))
    manifest = build.update_manifest(client_files, work)
    info = json.loads(manifest.read_text(encoding="utf-8"))
    check(info["version"] == version, "update manifest uses the client version")
    for key, path in (("windows", client_files[0]), ("linux", client_files[2])):
        check(info["assets"][key] == {
            "file": path.name, "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
            "size": path.stat().st_size,
        }, f"update manifest points to the correct {key} package")
    manifest = build.update_manifest([client_files[1]], work)
    check(json.loads(manifest.read_text())["assets"]["linux"]["file"] == client_files[1].name,
          "update manifest falls back to the Linux archive")
    check(build.update_manifest([], work) is None, "server-only builds have no client update manifest")


def main():
    build = load_build()
    with tempfile.TemporaryDirectory(prefix="packaging-test-") as temp:
        root = Path(temp)
        test_notices(build, root)
        test_control(build)
        test_dist(build, root / "dist-work")
        test_update_manifest(build, root / "manifest-work")
    if failures:
        print(f"PACKAGING_TEST failed {len(failures)} check(s)")
        return 1
    print("PACKAGING_TEST passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
