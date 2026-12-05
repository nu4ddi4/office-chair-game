#!/usr/bin/env python3
"""Build the SMALL BUSINESS clients and headless server with Godot 4.7.2."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tarfile
import tempfile
import zipfile

PROJECT = Path(__file__).resolve().parent
LICENSES = PROJECT / "licenses"
VERSION = "4.7.2.stable"
PACKAGE_NAME = "tiny-office"
MAINTAINER = "SMALL BUSINESS contributors <95563468+nu4ddi4@users.noreply.github.com>"
DISTRIBUTIONS = {
    "server": ("Linux Server", "tiny-office-server", ".tar.gz"),
    "linux": ("Linux Client", "tiny-office", ".tar.gz"),
    "windows": ("Windows Client", "TinyOffice.exe", ".zip"),
}
## Files a build may leave in dist/. Only these are cleaned, so anything else a user keeps there
## is left alone.
ARTIFACT_NAMES = (
    "TinyOffice-Linux.tar.gz",
    "TinyOffice-Linux-Server.tar.gz",
    "TinyOffice-Windows.zip",
    "TinyOffice.exe",
    "install-linux.sh",
    "SHA256SUMS.txt",
    "client-updates.json",
)


def godot(executable, *args, env=None):
    result = subprocess.run(
        [executable, *args],
        text=True, encoding="utf-8", errors="replace",
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        timeout=180, env=env,
    )
    print(result.stdout, end="", flush=True)
    if result.returncode or any(line.lstrip().startswith(("ERROR:", "SCRIPT ERROR:", "Parse Error:"))
                                for line in result.stdout.splitlines()):
        raise RuntimeError("Godot could not complete " + " ".join(str(arg) for arg in args))
    return result.stdout


def template_environment(templates, work):
    if templates is None:
        return os.environ.copy()
    if os.name != "posix":
        raise ValueError("--templates is for a Linux build host. On Windows install the templates in Godot.")
    data = work / "data"
    dest = data / "godot" / "export_templates" / VERSION
    dest.mkdir(parents=True)
    for filename in ("linux_release.x86_64", "windows_release_x86_64.exe"):
        source = templates / filename
        if source.is_file():
            (dest / filename).symlink_to(source.resolve())
    return {**os.environ, "XDG_DATA_HOME": str(data)}


CLIENT_ASSETS = ("assets/props", "assets/textures", "assets/characters", "assets/fonts", "voice_native")


## The notices shipped with a package: this game, the engine with its bundled third-party
## components, and the Korean font and the voice chat libraries, which only the clients bundle.
def notices_for(kind):
    notices = (LICENSES / "GAME.txt").read_bytes()
    notices += b"\n\n" + (LICENSES / "ENGINE.txt").read_bytes()
    if kind != "server":
        notices += b"\n\n" + (LICENSES / "OFL.txt").read_bytes()
        notices += b"\n\n" + (LICENSES / "VOICE.txt").read_bytes()
    return notices


def archive_distribution(kind, executable, work, output):
    _, executable_name, extension = DISTRIBUTIONS[kind]
    folder = {"server": "TinyOffice-Linux-Server", "linux": "TinyOffice-Linux", "windows": "TinyOffice-Windows"}[kind]
    bundle = work / folder
    bundle.mkdir()
    shutil.copy2(executable, bundle / executable_name)
    shutil.copy2(PROJECT / "README.md", bundle / "README.md")
    notices = notices_for(kind)
    if kind == "server":
        shutil.copy2(PROJECT / "server.example.cfg", bundle / "server.example.cfg")
    if kind == "windows":
        shutil.copy2(PROJECT / "install-windows.cmd", bundle / "install-windows.cmd")
    (bundle / "LICENSES.txt").write_bytes(notices)
    target = output / (folder + extension)
    if extension == ".zip":
        with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as archive:
            for file in sorted(bundle.iterdir()):
                archive.write(file, folder + "/" + file.name)
    else:
        with tarfile.open(target, "w:gz") as archive:
            archive.add(bundle, arcname=folder)
    return target


def control_text(version, installed_kib):
    """The DEBIAN/control body. Kept separate so the packaging test can read it without dpkg."""
    return f"""Package: {PACKAGE_NAME}
Version: {version}
Architecture: amd64
Maintainer: {MAINTAINER}
Section: games
Priority: optional
Installed-Size: {installed_kib}
Depends: libc6, libgcc-s1, libstdc++6, libfontconfig1, libx11-6, libxcursor1, libxinerama1, libxrandr2, libxi6, libxrender1, libasound2t64 | libasound2, libpulse0, libgl1, libvulkan1, libwayland-client0, libwayland-cursor0, libwayland-egl1, libxkbcommon0
Recommends: libgl1-mesa-dri, libegl1
Description: SMALL BUSINESS cooperative office climbing puzzle
 One or two tiny workers climb from beneath a desk to a high shelf,
 crossing a quiet plank or outrunning a cleaner along a metal ramp.
"""


def project_version():
    project_config = (PROJECT / "project.godot").read_text(encoding="utf-8")
    version = re.search(r'^config/version="(\d+\.\d+\.\d+)"$', project_config, re.MULTILINE)
    if version is None:
        raise ValueError("Expected a semantic config/version in project.godot")
    return version.group(1)


def build_deb(bundle, work):
    version = project_version()
    staging = work / "debian"
    files = (
        (bundle / "tiny-office", "usr/bin/tiny-office", 0o755),
        (bundle / "LICENSES.txt", "usr/share/doc/tiny-office/copyright", 0o644),
        (bundle / "README.md", "usr/share/doc/tiny-office/README.md", 0o644),
        (PROJECT / "tiny-office.desktop", "usr/share/applications/tiny-office.desktop", 0o644),
        (PROJECT / "tiny-office.png", "usr/share/icons/hicolor/256x256/apps/tiny-office.png", 0o644),
        (PROJECT / "com.github.nu4ddi4.TinyOffice.metainfo.xml",
         "usr/share/metainfo/com.github.nu4ddi4.TinyOffice.metainfo.xml", 0o644),
    )
    installed_size = 0
    for source, relative_path, mode in files:
        destination = staging / relative_path
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, destination)
        destination.chmod(mode)
        installed_size += destination.stat().st_size

    control = staging / "DEBIAN/control"
    control.parent.mkdir()
    control.write_text(control_text(version, (installed_size + 1023) // 1024), encoding="utf-8")
    # A restrictive build umask must not limit access to installed directories.
    for directory in (staging, *(path for path in staging.rglob("*") if path.is_dir())):
        directory.chmod(0o755)
    control.chmod(0o644)
    package = work / f"{PACKAGE_NAME}_{version}_amd64.deb"
    subprocess.run(["dpkg-deb", "--root-owner-group", "--build", staging, package], check=True)
    return package


def clean_distribution(output):
    """Delete the artifacts an earlier build left in dist/.

    Only known artifact names are removed, so a file a user keeps there survives. Without this
    a stale package from an older version would be listed in this build's SHA256SUMS.txt and
    uploaded with it.
    """
    removed = []
    for pattern in (f"{PACKAGE_NAME}_*_amd64.deb", *ARTIFACT_NAMES):
        for path in sorted(output.glob(pattern)):
            if path.is_file():
                path.unlink()
                removed.append(path.name)
    return removed


def update_manifest(artifacts, work):
    version = project_version()
    by_name = {path.name: path for path in artifacts}
    assets = {}
    candidates = {
        "windows": ("TinyOffice-Windows.zip",),
        "linux": (f"{PACKAGE_NAME}_{version}_amd64.deb", "TinyOffice-Linux.tar.gz"),
    }
    for platform, names in candidates.items():
        for name in names:
            if name in by_name:
                path = by_name[name]
                with path.open("rb") as package:
                    digest = hashlib.file_digest(package, "sha256").hexdigest()
                assets[platform] = {"file": name, "sha256": digest, "size": path.stat().st_size}
                break
    if not assets:
        return None
    manifest = work / "client-updates.json"
    manifest.write_text(json.dumps({"version": version, "assets": assets}, indent=2) + "\n", encoding="utf-8")
    return manifest


def publish_artifacts(artifacts, output):
    """Move exactly the files this run produced into dist/ and write their checksums."""
    published = []
    for artifact in artifacts:
        target = output / artifact.name
        if artifact != target:
            artifact.replace(target)
        published.append(target)
    published.sort(key=lambda path: path.name)
    (output / "SHA256SUMS.txt").write_text("".join(
        f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n" for path in published
    ), encoding="ascii")
    print("Built " + ", ".join(path.name for path in published), flush=True)
    return published


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    parser.add_argument("--templates", type=Path, help="Extracted 4.7.2 release templates on Linux")
    parser.add_argument("--target", choices=["all", *DISTRIBUTIONS], default="all")
    parser.add_argument("--deb", action="store_true", help="Also package the Linux client as an amd64 DEB")
    args = parser.parse_args()
    if args.deb and args.target not in ("all", "linux"):
        parser.error("--deb requires the Linux client")
    if args.deb and shutil.which("dpkg-deb") is None:
        parser.error("--deb requires dpkg-deb")
    if not godot(args.godot, "--version").strip().startswith(VERSION):
        raise RuntimeError("Godot " + VERSION + " is required")

    chosen = list(DISTRIBUTIONS) if args.target == "all" else [args.target]
    output = PROJECT / "dist"
    output.mkdir(exist_ok=True)
    clean_distribution(output)
    with tempfile.TemporaryDirectory(prefix="pack-", dir=output) as temporary:
        work = Path(temporary)
        stage = work / "source"
        stage.mkdir()
        for filename in ("project.godot", "export_presets.cfg", "main.tscn"):
            shutil.copy2(PROJECT / filename, stage / filename)
        for pattern in ("*.gd", "*.gd.uid"):
            for path in PROJECT.glob(pattern):
                shutil.copy2(path, stage / path.name)
        if any(kind != "server" for kind in chosen):
            generated = stage / "generated"
            generated.mkdir()
            shutil.copy2(PROJECT / "assets" / "fonts" / "NotoSansKR.ttf", generated / "NotoSansKR.ttf")
            # Models, textures, the rigged character, the display fonts and the voice chat libraries
            # only ship with clients;
            # the server preset excludes these folders and never loads them.
            for folder in CLIENT_ASSETS:
                shutil.copytree(PROJECT / folder, stage / folder)
        env = template_environment(args.templates, work)
        godot(args.godot, "--headless", "--path", str(stage), "--editor", "--import", "--quit", env=env)
        artifacts = []
        for kind in chosen:
            preset, executable_name, _ = DISTRIBUTIONS[kind]
            binaries = work / kind
            binaries.mkdir()
            executable = binaries / executable_name
            godot(args.godot, "--headless", "--path", str(stage), "--export-release", preset, str(executable), env=env)
            artifacts.append(archive_distribution(kind, executable, work, work))
            if kind == "windows":
                portable_exe = work / executable_name
                shutil.copy2(executable, portable_exe)
                artifacts.append(portable_exe)
            if kind == "linux" and args.deb:
                artifacts.append(build_deb(work / "TinyOffice-Linux", work))
                installer = work / "install-linux.sh"
                shutil.copy2(PROJECT / installer.name, installer)
                artifacts.append(installer)
        manifest = update_manifest(artifacts, work)
        if manifest is not None:
            artifacts.append(manifest)
        publish_artifacts(artifacts, output)


if __name__ == "__main__":
    main()
