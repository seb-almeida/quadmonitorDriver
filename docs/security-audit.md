# Security audit: Quad Monitor personal privacy build

## Scope and assurance

Baseline: upstream `v0.3.2`, commit
[`44873e7d47dbe4150cf027604cc15799b39f5cff`](https://github.com/kimmingul/quadmonitorDriver/tree/44873e7d47dbe4150cf027604cc15799b39f5cff).
Fork: `seb-almeida/quadmonitorDriver`; this work is personal, not Westy.

Three complementary source reviews covered capture/data flow and permissions;
build/dependency/process/filesystem boundaries; and native buffers/USB/codec
parsing. The production Swift/C/Objective-C sources, package manifest, six
upstream shell scripts and relevant test contracts were reviewed. The normal
native desktop path was distinguished from old opt-in diagnostic transports.

**No implemented network exfiltration, telemetry, clipboard collection, keyboard
logging, microphone or camera capture was found in the reviewed source.** This
is bounded negative evidence, not proof that no vulnerability exists and not an
authentication or audit of the publisher's distributed executable.

The threat model includes accidental persistence of screen contents, an
untrusted distributed binary, malformed/spoofed USB hardware, and local path/
state manipulation. It does not establish protection against an already fully
compromised same-UID account, malicious OS/compiler/SDK, Apple framework defects,
or device firmware behavior.

## Findings and selected remediation

Locations below refer to the **baseline commit**, not necessarily final line
numbers after the fork's changes. Severity incorporates reachability; opt-in
legacy defects are not represented as demonstrated normal-streaming exploits.

| ID | Finding and attack prerequisites | Selected personal-build remediation |
|---|---|---|
| P1 — Medium | `VerifiedUSB/NativeFrameOutput.swift:57` saves the first complete encoded screen frame as `first_frame.bin` every session, including simulated/no-USB sessions. No opt-in or deletion. | Remove content persistence entirely, not merely change its permissions. Existing publisher-session captures are not silently deleted or uploaded. |
| P2 — Medium, conditional | `QuadMonitor/App/DesktopApp.swift:315–320,224–230` accepts a JSON-supplied Stop destination. A process able to tamper with control state can redirect a write; PID matching is not authentication. | Stop the known coordinator through its signal handler; validate Logs directories against the private run root. |
| P3 — Low/conditional Medium | Runtime state/log/lock/config creation lacks consistent private permissions and symlink/owner/type checks. Requires access to the chosen hierarchy; normal macOS private Library ancestors reduce other-user exposure. | Private directories/files, safe descriptor opens, bounded state reads, symlink/type/owner/link checks and atomic replacements. These are not a complete same-UID sandbox. |
| P4 — Medium, legacy only | `ProtocolTraceRecorder.swift:11,28–39` opens predictable `/tmp/racerusb_protocol_trace.log` without safe-path checks. Another local user can pre-create the path; elevated legacy execution worsens impact. | Exclude the entire legacy CLI/trace/transport/probe code from the privacy target. Do not run the old diagnostic entry points or their sudo suggestions. |
| N1 — P1 impact, legacy only | `CIOKitUSB/iokit_usb.c:92–93` casts a one-byte object to Apple's two-byte `USBDeviceAddress*` output. An offline SDK-type mock overwrote an adjacent canary; benign hardware can trigger the path. No RCE demonstrated. | Do not compile/link CIOKitUSB in the privacy app. Source is retained for historical reference, not represented as repaired or safe in other builds. |
| N2 — P1 impact, legacy opt-in | `DriverOrchestrator.swift:397–446,466–470,733–747` can initialize/wrap caller-sized IOSurface ranges without checking actual allocation. Explicit diagnostic flags/environment are required; conditional OOB write/read or USB disclosure. | Remove these raw IOSurface probes and their CLI from the compiled app. No live dangerous probe was run. |
| N3 — P2, legacy only | IOKit worker lifetime uses a 20ms delay rather than a readiness/join barrier; old async libusb cancellation frees requests after a fixed pump count rather than terminal callbacks. Conditional UAF; not reproduced against hardware. | Exclude the legacy IOKit and async diagnostic transports. The retained production USB path is synchronous and checks exact completion. |
| N4 — P2/P3 | `CFrameEncoder/FrameValidator.c:138` accepts JPEG ZRL beyond coefficient64; the Python oracle shares the unchecked branch. Current production inputs come from its own encoder, not USB. Not a host OOB write. | Correct C and independent Python parsing, preserve legal exact-boundary syntax and add hand-authored malformed-entropy regression tests. |
| D1 — Medium, physical-device prerequisite | Homebrew libusb1.0.29 has published descriptor-parser advisories. Native Darwin interface-claim fallback can parse endpoints; not all public advisory API paths were shown reachable. | Build pinned libusb1.0.30 from source into a project-local prefix, verify source/archive identity, link only that library and record its hash. This is targeted advisory remediation, not a CVE-free certification. |
| B1 — Medium, test supply chain | Upstream `scripts/test_product.sh:18` dynamically resolves unpinned NumPy/Pillow despite calling tests offline. | Do not execute that resolver in the audited build. Use existing approved Python packages for separately recorded oracle checks; Swift production build has no remote Swift packages/plugins/binary targets. |
| B2 — Medium, provenance | Upstream `--skip-build` can sign old cached binaries alongside current source hashes. The source manifest alone omits compiler, scripts and dependency bytes. | New fresh-scratch build/test/package pipeline, no skip path; full input hashes, Git state, compiler/SDK and source-built dependency provenance. |
| H1 — Defense in depth | Standalone capture arguments can select arbitrary displays after a broad OS grant; normal desktop mode selects its own newly created virtual displays. | Require a valid parent-owned native configuration and a Quad virtual-display identity policy for actual capture; reject physical/built-in/mirrored and unrelated displays. Identifiers are not cryptographic authentication. |
| H2 — Least privilege | Dock pinning subscribes to mouse motion and requires Accessibility; default was on. No keyboard-event collection found. | Default off, including absent saved preferences. Basic monitor use does not require Accessibility. |

### Dependency advisory sources

- [CVE-2026-23679 / OSV](https://api.osv.dev/v1/vulns/CVE-2026-23679)
- [CVE-2026-47104 / OSV](https://api.osv.dev/v1/vulns/CVE-2026-47104)
- [libusb issue1813](https://github.com/libusb/libusb/issues/1813)
- [Parser fix](https://github.com/libusb/libusb/commit/bc0886173ea15b8cc9bba2918f58a97a7f185231)
- [libusb1.0.30](https://github.com/libusb/libusb/releases/tag/v1.0.30), pinned source
  `87a55632db62c9bdc58cd31d3ccfa673f1bb017f`

Some advisory links reference the fuzz-test commit rather than the underlying
parser repair. This audit did not treat a test-only diff as the actual fix.

## Data flow and intended privacy boundary

Normal capture is virtual display -> ScreenCaptureKit BGRA buffer -> canonical
pixel rows -> changed-tile JPEG4:4:4 encoding -> validation -> synchronous USB
bulk transfer. Selected virtual screens include their visible capture-eligible
windows and cursor. Row padding is not sent as pixel data. No USB-supplied EDID
controls frame allocation geometry in this path.

The source review and offline probes did not identify host-memory corruption or
uninitialized-byte transmission in that normal pipeline. Output length/lifetime
checks are positive evidence, not an exhaustive proof. Buffer copies and OS
framework state mean complete memory zeroization is not claimed.

## Build and verification records

Use [the personal build guide](privacy-build.md). The output app is
`Quad Monitor Local.app` with bundle ID `com.sebalmeida.quadmonitor.local` and a
separate `Quad Monitor Local` state directory. It is locally ad-hoc signed, not
Apple Developer ID signed or notarized. Building does not install it, grant
permissions, change launchd, or take over the connected displays.

Final build/test results are recorded by the actual build outputs and logs,
not inferred from this remediation plan. Each artifact includes a source/input
provenance record; external archive and file hashes accompany it. This does not
assert bit-for-bit reproducibility with the publisher's binary.

## Executed local checks

- Development build and packaging of all four native release products succeeded
  with the installed Swift6.2.1 compiler and source-built libusb1.0.30.
- Apple XCTest could not compile because the installed Command Line Tools do not
  provide the XCTest module. It is **blocked**, not passed.
- The explicitly labelled portable assertion runner executed all62 currently
  supported non-legacy test methods against freshly compiled production objects:
  **62 passed,0 failed,0 skipped;1203 assertion checks,0 assertion failures**.
  It is not XCTest, discovery/lifecycle equivalence is not claimed, and unsupported
  lifecycle/async syntax causes rejection. Initial execution correctly exposed
  two fixtures whose simulated Application Support parent did not exist; those
  fixtures now create that parent instead of weakening private-storage checks.
- Python oracle/security suite:33 tests passed, including204 hand-authored native
  ZRL cases. NumPy emitted floating-point warnings in the independent DCT oracle;
  they remain visible in the logs rather than being suppressed.
- C/C++ core suite:4 of4 tests passed (concurrent initialization, vendor frames,
  encoder and guards).
- Full bundle signature verification and three helper preflight/help smoke
  checks passed. Capture preflight reported no Screen Recording authorization
  for this distinct local app; no permission was requested or changed.
- No physical-display takeover, main-app GUI launch, firmware test, reconnect,
  sleep/wake or endurance acceptance was performed by these checks.

These results precede the final clean-commit rebuild, whose actual source commit,
input hashes, test runner/results logs and final artifact hashes are recorded
beside/inside that build. There is no CI-green or independent-certification claim.

## Residual risks / explicit non-claims

- No outbound-network sandbox is enforced yet. Absence of networking source is
  not proof of impossible exfiltration, including through filesystem/IPC brokers.
- Apple's broad Screen Recording grant is still sensitive. Application display
  checks are not an OS-enforced per-display permission boundary.
- Private virtual-display APIs and firmware remain unaudited dependencies. Some
  runtime recovery/metadata logs may persist; they must not include image bytes.
- Existing first-frame files from publisher-app tests were observed but were not
  opened, uploaded or deleted by this source audit.
- Upstream lifecycle tests are not non-disruptive: they can boot out RacerUSB,
  create real virtual displays and use ScreenCaptureKit even without USB bulk
  output. They are not part of this build's offline acceptance.
- Stop restores the original RacerUSB service if takeover stopped it. Permanent
  RacerUSB removal, startup disabling and permission revocation are separate
  decisions; this source build alone does not complete that privacy migration.
- SIGKILL/crash recovery of external vendor ownership is not fully guaranteed.
- Native ASan/UBSan audit experiments compiled but hung before main on this host.
  Plain canary/corpus tests ran; no sanitizer-clean claim is made.
- Broader licensing is unresolved. No upstream license grant is invented by
  this fork. No independent formal review or third-party certification claimed.
