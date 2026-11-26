#!/usr/bin/env python3
"""Build pinned libusb source privately in build/: no brew/system installation."""
import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import urllib.request

ROOT = Path(__file__).resolve().parents[1] / "build/deps"
VERSION = "1.0.30"
COMMIT = "87a55632db62c9bdc58cd31d3ccfa673f1bb017f"
ARCHIVE_SHA256 = "fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf"


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    ROOT.mkdir(parents=True, exist_ok=True)
    archive = ROOT / f"libusb-{VERSION}.tar.bz2"
    if not archive.exists():
        url = f"https://github.com/libusb/libusb/releases/download/v{VERSION}/{archive.name}"
        with urllib.request.urlopen(url, timeout=60) as response:
            data = response.read(20 * 1024 * 1024)
        if hashlib.sha256(data).hexdigest() != ARCHIVE_SHA256:
            raise RuntimeError("Downloaded release archive checksum mismatch")
        archive.write_bytes(data)
    if digest(archive) != ARCHIVE_SHA256:
        raise RuntimeError("Local release archive checksum mismatch")
    git = ROOT / "libusb-git"
    if not git.exists():
        subprocess.run(["git", "clone", "--branch", f"v{VERSION}", "--depth", "1",
                        "https://github.com/libusb/libusb.git", str(git)], check=True)
    actual = subprocess.check_output(["git", "-C", str(git), "rev-parse", "HEAD"], text=True).strip()
    if actual != COMMIT or subprocess.check_output(["git", "-C", str(git), "status", "--porcelain"], text=True).strip():
        raise RuntimeError("Dependency Git checkout is not the clean pinned revision")
    work = Path(tempfile.mkdtemp(prefix="libusb-source-build-", dir=ROOT))
    with tarfile.open(archive, "r:bz2") as source:
        for member in source.getmembers():
            destination = (work / member.name).resolve()
            if work.resolve() not in destination.parents or member.issym() or member.islnk():
                raise RuntimeError(f"Unsafe archive member: {member.name}")
        source.extractall(work)
    src = work / f"libusb-{VERSION}"
    matched = []
    for path in src.rglob("*"):
        if path.is_file() and path.suffix in (".c", ".h", ".m", ".ac", ".am"):
            relative = path.relative_to(src)
            reference = git / relative
            if not reference.is_file() or path.read_bytes() != reference.read_bytes():
                raise RuntimeError(f"Release source differs from pinned Git revision: {relative}")
            matched.append(str(relative))
    build = work / "compile"
    build.mkdir()
    for name in ("home", "tmp"):
        (build / name).mkdir(mode=0o700)
    prefix = work / "prefix"
    cflags = "-O2 -fstack-protector-strong -mmacosx-version-min=13.0"
    env = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin", "HOME": str(build / "home"),
           "TMPDIR": str(build / "tmp"), "LC_ALL": "C", "CC": "/usr/bin/clang",
           "CXX": "/usr/bin/clang++", "CFLAGS": cflags, "LDFLAGS": "-mmacosx-version-min=13.0"}
    commands = [["/bin/sh", str(src / "configure"), "--prefix=" + str(prefix),
                 "--disable-dependency-tracking", "--disable-static", "--disable-examples-build", "--disable-tests-build"],
                ["/usr/bin/make", "-j4", "-C", "libusb"]]
    for index, command in enumerate(commands):
        log = build / f"step-{index}.log"
        with log.open("w") as handle:
            result = subprocess.run(command, cwd=build, env=env, stdout=handle, stderr=subprocess.STDOUT)
        if result.returncode:
            print(log.read_text(errors="replace")[-10000:])
            raise RuntimeError(f"Dependency build failed; see {log}")
    for name in ("lib/pkgconfig", "include/libusb-1.0"):
        (prefix / name).mkdir(parents=True)
    copies = {build / "libusb/.libs/libusb-1.0.0.dylib": prefix / "lib/libusb-1.0.0.dylib",
              src / "libusb/libusb.h": prefix / "include/libusb-1.0/libusb.h",
              build / "libusb-1.0.pc": prefix / "lib/pkgconfig/libusb-1.0.pc",
              src / "COPYING": prefix / "COPYING"}
    for source, destination in copies.items():
        shutil.copy2(source, destination)
    (prefix / "lib/libusb-1.0.dylib").symlink_to("libusb-1.0.0.dylib")
    record = {"project": "https://github.com/libusb/libusb", "version": VERSION,
              "source_commit": COMMIT, "release_archive_sha256": ARCHIVE_SHA256,
              "library_sha256": digest(prefix / "lib/libusb-1.0.0.dylib"),
              "compared_source_files": matched, "cflags": cflags,
              "compiler": subprocess.check_output(["xcrun", "clang", "--version"], text=True).strip(),
              "build": "Fresh local shared library, no system install; generated configure from pinned release archive",
              "tests": "No hardware tests or libusb_init executed"}
    (prefix / "source-provenance.json").write_text(json.dumps(record, indent=2) + "\n")
    print("LIBUSB_PREFIX:", prefix)
    print("LIBRARY_SHA256:", record["library_sha256"])


if __name__ == "__main__":
    main()
