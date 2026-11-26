#!/usr/bin/env python3
"""Fresh, offline personal app build. No system installs or runtime takeover.

Prepare a source-built libusb 1.0.30 prefix first. This intentionally does not
use the upstream --skip-build/sign-an-old-cache packaging path.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BUNDLE_ID = "com.sebalmeida.quadmonitor.local"
PRODUCTS = ("QuadMonitor", "VerifiedCapture", "VerifiedDesktopHost", "VerifiedSession")


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def output(args, **kwargs):
    return subprocess.check_output(args, text=True, **kwargs).strip()


def run(args, env, log=None, cwd=ROOT):
    print("+", " ".join(map(str, args)), flush=True)
    if log:
        with log.open("w") as handle:
            result = subprocess.run(list(map(str, args)), cwd=cwd, env=env,
                                    stdout=handle, stderr=subprocess.STDOUT)
        if result.returncode:
            print(log.read_text(errors="replace")[-18000:])
            raise RuntimeError(f"Command failed ({result.returncode}); see {log}")
    else:
        subprocess.run(list(map(str, args)), cwd=cwd, env=env, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--libusb-prefix", type=Path, required=True)
    parser.add_argument("--allow-portable-tests", action="store_true",
                        help="If XCTest is absent, explicitly use the labelled offline assertion runner")
    parser.add_argument("--allow-dirty", action="store_true",
                        help="Development only: record dirty inputs; not a release attestation")
    args = parser.parse_args()
    prefix = args.libusb_prefix.resolve()
    dependency = prefix / "lib/libusb-1.0.0.dylib"
    dep_record = prefix / "source-provenance.json"
    if not dependency.is_file() or not dep_record.is_file():
        raise RuntimeError("A source-built dependency plus source-provenance.json is required")
    dependency_provenance = json.loads(dep_record.read_text())
    if dependency_provenance.get("version") != "1.0.30":
        raise RuntimeError("This audited build requires reviewed libusb 1.0.30")
    if dependency_provenance.get("library_sha256") != sha(dependency):
        raise RuntimeError("Dependency bytes do not match their recorded source build")
    status = output(["git", "status", "--porcelain", "--untracked-files=normal"], cwd=ROOT)
    if status and not args.allow_dirty:
        raise RuntimeError("Commit reviewed inputs first (or explicitly use --allow-dirty for development)")
    base = ROOT / "build/privacy"
    base.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix="run-", dir=base))
    os.chmod(work, 0o700)
    for name in ("home", "tmp", "cache", "module-cache"):
        (work / name).mkdir(mode=0o700)
    env = {
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin",
        "HOME": str(work / "home"), "TMPDIR": str(work / "tmp"),
        "XDG_CACHE_HOME": str(work / "cache"), "LC_ALL": "C",
        "CLANG_MODULE_CACHE_PATH": str(work / "module-cache"),
        "SWIFTPM_MODULECACHE_OVERRIDE": str(work / "module-cache"),
        "PKG_CONFIG_LIBDIR": str(prefix / "lib/pkgconfig"),
        "PKG_CONFIG_PATH": str(prefix / "lib/pkgconfig"),
    }
    version = output(["/opt/homebrew/bin/pkg-config", "--modversion", "libusb-1.0"], env=env)
    if version != "1.0.30":
        raise RuntimeError(f"Unexpected pkg-config dependency: {version}")
    scratch = work / "swift"
    common = ["--build-system", "native", "--package-path", ROOT / "App",
              "--scratch-path", scratch, "--configuration", "release",
              "--disable-automatic-resolution", "--jobs", "4"]
    test_runner = "Apple XCTest"
    test_logs = [work / "swift-tests.log"]
    try:
        run(["/usr/bin/xcrun", "swift", "test"] + common, env, test_logs[0])
    except RuntimeError:
        if not args.allow_portable_tests or "no such module 'XCTest'" not in test_logs[0].read_text():
            raise
        test_runner = "Portable assertions against production objects; Apple XCTest unavailable"
        print("XCTest unavailable: executing explicitly requested portable assertion runner", flush=True)
        portable_log = work / "portable-tests.log"
        run(["/usr/bin/python3", ROOT / "scripts/run_portable_swift_tests.py",
             "--libusb-prefix", prefix, "--scratch", work / "portable"], env, portable_log)
        test_logs.append(portable_log)
    for product in PRODUCTS:
        run(["/usr/bin/xcrun", "swift", "build"] + common + ["--product", product],
            env, work / (product + "-build.log"))
    release = Path(output(["/usr/bin/xcrun", "swift", "build"] +
                          list(map(str, common)) + ["--show-bin-path"], env=env))
    app = work / "Quad Monitor Local.app"
    contents = app / "Contents"
    for name in ("MacOS", "Helpers", "Frameworks", "Resources"):
        (contents / name).mkdir(parents=True, exist_ok=True)
    shutil.copy2(release / "QuadMonitor", contents / "MacOS/QuadMonitor")
    for product in PRODUCTS[1:]:
        shutil.copy2(release / product, contents / "Helpers" / product)
    resource = release / "QuadMonitor_QuadMonitor.bundle"
    if not resource.is_dir():
        raise RuntimeError(f"Missing localization bundle: {resource}")
    shutil.copytree(resource, contents / "Resources" / resource.name)
    shutil.copy2(ROOT / "config/panel-layout.json", contents / "Resources/panel-layout.json")
    shutil.copy2(dependency, contents / "Frameworks/libusb-1.0.0.dylib")
    shutil.copy2(prefix / "COPYING", contents / "Resources/libusb-COPYING.txt")
    info = {
        "CFBundleExecutable": "QuadMonitor", "CFBundleIdentifier": BUNDLE_ID,
        "CFBundleName": "Quad Monitor Local", "CFBundleDisplayName": "Quad Monitor Local",
        "CFBundlePackageType": "APPL", "CFBundleVersion": "1",
        "CFBundleShortVersionString": "0.3.2", "CFBundleDevelopmentRegion": "en",
        "CFBundleLocalizations": ["en", "ko", "zh-Hans"], "LSUIElement": True,
        "LSMinimumSystemVersion": "26.0", "NSHighResolutionCapable": True,
    }
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    binaries = [contents / "MacOS/QuadMonitor"] + [contents / "Helpers" / p for p in PRODUCTS[1:]]
    bundled_lib = contents / "Frameworks/libusb-1.0.0.dylib"
    run(["/usr/bin/install_name_tool", "-id", "@rpath/libusb-1.0.0.dylib", bundled_lib], env)
    for binary in binaries:
        linked = output(["/usr/bin/otool", "-L", str(binary)])
        for line in linked.splitlines()[1:]:
            name = line.strip().split(" (", 1)[0]
            if "libusb-1.0" in name:
                if Path(name).resolve() != dependency.resolve():
                    raise RuntimeError(f"Build linked an unapproved libusb: {name}")
                run(["/usr/bin/install_name_tool", "-change", name,
                     "@executable_path/../Frameworks/libusb-1.0.0.dylib", binary], env)
    names = output(["git", "ls-files", "--cached", "--others", "--exclude-standard"], cwd=ROOT).splitlines()
    inputs = {name: sha(ROOT / name) for name in names if (ROOT / name).is_file()}
    provenance = {
        "source_commit": output(["git", "rev-parse", "HEAD"], cwd=ROOT),
        "source_tree_dirty": bool(status), "inputs_sha256": inputs,
        "compiler": output(["/usr/bin/xcrun", "swift", "--version"], env=env),
        "sdk": output(["/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-version"], env=env),
        "dependency": dependency_provenance, "dependency_input_sha256": sha(dependency),
        "test_runner": test_runner,
        "test_logs_sha256": {p.name: sha(p) for p in test_logs},
        "fresh_scratch_build": True, "signing": "local ad-hoc; not Developer ID or notarized",
        "privacy_scope": "No persisted frames; only Quad virtual displays; legacy diagnostics excluded",
        "limits": ["Not a reproducible-build claim", "No network sandbox enforcement",
                   "No physical-screen, sleep/wake, or endurance test performed by this build script"],
    }
    (contents / "Resources/build-provenance.json").write_text(json.dumps(provenance, indent=2) + "\n")
    for binary, identifier in [(bundled_lib, BUNDLE_ID + ".libusb")] + [
            (contents / "Helpers" / p, BUNDLE_ID + "." + p) for p in PRODUCTS[1:]]:
        run(["/usr/bin/codesign", "--force", "--sign", "-", "--identifier", identifier, binary], env)
    run(["/usr/bin/codesign", "--force", "--sign", "-", "--identifier", BUNDLE_ID, app], env)
    run(["/usr/bin/codesign", "--verify", "--deep", "--strict", app], env)
    # These modes neither create displays nor open/claim USB devices.
    for product, flag in [("VerifiedCapture", "--preflight"), ("VerifiedDesktopHost", "--preflight"),
                          ("VerifiedSession", "--help")]:
        run([contents / "Helpers" / product, flag], env, work / (product + "-smoke.log"))
    for binary in [bundled_lib] + binaries:
        linked = output(["/usr/bin/otool", "-L", str(binary)])
        (work / (binary.name + "-dependencies.txt")).write_text(linked + "\n")
        for line in linked.splitlines()[1:]:
            name = line.strip().split(" (", 1)[0]
            if binary == bundled_lib and name == "@rpath/libusb-1.0.0.dylib":
                continue  # The dylib's own install name, not an external dependency.
            if not name.startswith(("/usr/lib/", "/System/Library/", "@executable_path/../Frameworks/")):
                raise RuntimeError(f"Unexpected runtime library: {name}")
    archive = work / "QuadMonitor-Local-0.3.2-arm64.app.zip"
    run(["/usr/bin/ditto", "-c", "-k", "--keepParent", app, archive], env)
    artifacts = {str(p.relative_to(app)): sha(p) for p in app.rglob("*") if p.is_file()}
    (work / "artifact-hashes.json").write_text(json.dumps({
        "archive_sha256": sha(archive), "app_files_sha256": artifacts,
        "source_commit": provenance["source_commit"], "source_tree_dirty": bool(status),
    }, indent=2) + "\n")
    print("BUILD_ARTIFACT:", app)
    print("BUILD_ARCHIVE:", archive)
    print("BUILD_LOGS:", work)
    print("ARCHIVE_SHA256:", sha(archive))


if __name__ == "__main__":
    main()
