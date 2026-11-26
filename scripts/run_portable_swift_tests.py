#!/usr/bin/env python3
"""Execute simple offline Swift test methods without Apple's absent XCTest.

This is an explicitly labelled portable assertion runner, NOT an XCTest run.
It reuses unchanged test bodies against freshly compiled production modules.
Only imports/assertion names/base-class names are adapted in generated copies.
Unsupported lifecycle/async features cause rejection, never silent omission.
"""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def run(args, env, cwd=ROOT):
    subprocess.run(list(map(str, args)), cwd=cwd, env=env, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--libusb-prefix", type=Path, required=True)
    parser.add_argument("--scratch", type=Path, required=True)
    args = parser.parse_args()
    scratch = args.scratch.resolve()
    scratch.mkdir(parents=True, exist_ok=True)
    generated = scratch / "generated"
    generated.mkdir(exist_ok=True)
    for name in ("tmp", "home", "cache"):
        (scratch / name).mkdir(exist_ok=True)
    env = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin", "HOME": str(scratch / "home"),
           "TMPDIR": str(scratch / "tmp"), "LC_ALL": "C",
           "CLANG_MODULE_CACHE_PATH": str(scratch / "cache"),
           "SWIFTPM_MODULECACHE_OVERRIDE": str(scratch / "cache"),
           "PKG_CONFIG_LIBDIR": str(args.libusb_prefix.resolve() / "lib/pkgconfig"),
           "PKG_CONFIG_PATH": str(args.libusb_prefix.resolve() / "lib/pkgconfig")}
    common = ["--package-path", ROOT / "App", "--scratch-path", scratch / "swift",
              "--build-system", "native", "--configuration", "debug", "--jobs", "4",
              "--disable-automatic-resolution", "-Xswiftc", "-enable-testing"]
    for product in ("QuadMonitor", "VerifiedSession"):
        run(["xcrun", "swift", "build"] + common + ["--product", product], env)
    binpath = Path(subprocess.check_output(list(map(str, ["xcrun", "swift", "build"] + common +
                                                     ["--show-bin-path"])), env=env, text=True).strip())
    adapted = []
    methods = []
    for path in sorted((ROOT / "App/Tests").rglob("*.swift")):
        if path.name == "QuadMonitorTests.swift":
            continue  # Explicitly excluded legacy diagnostics, same as Package.swift.
        text = path.read_text()
        if re.search(r"^\s*override\s+func\b|^\s*func\s+(?:setUp|tearDown)\b|func\s+test\w+\s*\([^)]*\)[^{]*\basync\b", text, re.M):
            raise RuntimeError(f"Unsupported test lifecycle/async feature in {path}")
        classes = re.findall(r"\bclass\s+(\w+)\s*:\s*XCTestCase\b", text)
        if len(classes) != 1:
            raise RuntimeError(f"Expected one simple test class in {path}")
        found = re.findall(r"^\s*func\s+(test\w+)\s*\(\s*\)\s*(?:throws\s*)?\{", text, re.M)
        if not found:
            raise RuntimeError(f"No explicitly supported test methods in {path}")
        methods += [(classes[0], name) for name in found]
        text = re.sub(r"^import XCTest\s*$", "", text, flags=re.M)
        text = re.sub(r"\bXCTestCase\b", "AuditTestCase", text)
        text = re.sub(r"\bXCTSkip\b", "AuditSkip", text)
        text = re.sub(r"\bXCTUnwrap\b", "AuditUnwrap", text)
        text = re.sub(r"\bXCTFail\b", "AuditFail", text)
        text = re.sub(r"\bXCTAssert(\w+)\b", r"AuditAssert\1", text)
        if re.search(r"\bXCT\w+", text):
            raise RuntimeError(f"Unsupported XCTest API remains in {path}")
        destination = generated / ("adapted_" + path.name)
        destination.write_text("import Foundation\n#sourceLocation(file: " + json.dumps(str(path)) +
                               ", line: 1)\n" + text + "\n#sourceLocation()\n")
        adapted.append(destination)
    calls = []
    for cls, method in methods:
        name = cls + "." + method
        calls.append(f'        execute({json.dumps(name)}) {{ try {cls}().{method}() }}')
    runner = generated / "PortableMain.swift"
    runner.write_text('''import Foundation
import Darwin

@main struct PortableMain {
    @MainActor static func main() {
        setbuf(stdout, nil)
        var passed=0,failed=0,skipped=0
        func execute(_ name:String, _ body:() throws -> Void) {
            let before=auditResults.counts.failures
            do { try body() }
            catch let skip as AuditSkip { skipped += 1;print("SKIP \\(name): \\(skip.reason)");return }
            catch { auditResults.check(false,"Unexpected thrown error: \\(error)",file:#filePath,line:#line) }
            if auditResults.counts.failures == before { passed += 1;print("PASS \\(name)") }
            else { failed += 1;print("FAIL \\(name)") }
        }
''' + "\n".join(calls) + '''
        let summary:[String:Any]=["runner":"portable assertions, NOT XCTest", "passed":passed,
            "failed":failed,"skipped":skipped,"assertions":auditResults.counts.assertions,
            "assertion_failures":auditResults.counts.failures]
        print("PORTABLE_SUMMARY " + String(decoding:try! JSONSerialization.data(withJSONObject:summary,options:.sortedKeys),as:UTF8.self))
        exit(failed == 0 && auditResults.counts.failures == 0 ? 0 : 1)
    }
}
''')
    objects = []
    for module in ("CFrameEncoder", "VerifiedDisplayCore", "VerifiedUSB", "VerifiedSession", "QuadMonitor"):
        for path in sorted((binpath / (module + ".build")).glob("*.o")):
            if (module == "QuadMonitor" and path.name == "QuadMonitor.swift.o") or (
                    module == "VerifiedSession" and path.name == "main.swift.o"):
                continue
            objects.append(path)
    if not objects:
        raise RuntimeError("No compiled production objects found")
    executable = binpath / "QuadPortableAssertions"
    compile_args = ["xcrun", "swiftc", "-parse-as-library", "-swift-version", "6",
                    "-target", "arm64-apple-macosx26.0", "-enable-testing",
                    "-I", binpath / "Modules", "-I", binpath / "CFrameEncoder.build",
                    "-Xcc", "-fmodule-map-file=" + str(binpath / "CFrameEncoder.build/module.modulemap"),
                    "-Xcc", "-I" + str(ROOT / "App/Sources/CFrameEncoder/include"),
                    "-Xcc", "-fmodule-map-file=" + str(ROOT / "App/Sources/CLibUSB/module.modulemap"),
                    "-Xcc", "-I" + str(args.libusb_prefix.resolve() / "include/libusb-1.0"),
                    ROOT / "tests/portable/Assertions.swift"]
    compile_args += adapted + [runner] + objects
    compile_args += ["-L", args.libusb_prefix.resolve() / "lib", "-lusb-1.0", "-o", executable]
    run(compile_args, env)
    print("PORTABLE_TEST_METHODS:", len(methods), flush=True)
    run([executable], env)


if __name__ == "__main__":
    main()
