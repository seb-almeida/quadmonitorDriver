# Build the personal privacy app

This is the build path for the `seb-almeida` fork's `security/audit-local-build`
branch. It does not use the upstream signed downloads or `--skip-build` path.
Read [the audit and its limits](security-audit.md) first.

## Prerequisites

- Apple Silicon macOS 26 or later, Apple command-line developer tools with Swift
  6.2 or newer, clang, Git, Python 3, make, and pkg-config.
- The pinned libusb source archive and Git checkout are downloaded on the first
  dependency build. Subsequent dependency builds can reuse those verified inputs.
- No Apple Developer ID certificate is required. The result is locally ad-hoc
  signed, **not** Developer ID signed or notarized.
- This procedure makes no Homebrew/system installs and does not change Xcode's
  selected toolchain, launch agents, Screen Recording grants, or installed apps.

## Clean source and private dependency build

Review/commit the intended source on this branch. The app builder rejects dirty
source by default. `--allow-dirty` is for explicitly labelled development builds,
not the final provenance record.

```sh
python3 scripts/build_libusb_local.py
```

The dependency builder prints `LIBUSB_PREFIX: /absolute/path/to/prefix`. Pass that
path to the next command:

```sh
python3 scripts/build_privacy_app.py --libusb-prefix '/absolute/path/to/prefix' --allow-portable-tests
```

The dependency is libusb **1.0.30**, Git commit
`87a55632db62c9bdc58cd31d3ccfa673f1bb017f`. The release archive checksum is pinned
in the builder. C/header/Objective-C and autotools source inputs in the archive
are compared to that pinned Git revision. Generated configure comes from the
checksum-verified release archive; it is not regenerated from autotools locally.
The build copies outputs into a **project-local prefix** instead of installing
anything globally. This is not a comprehensive audit of all libusb internals.

## What the app build does

1. Validates the dependency's recorded version/hash and records current Git state.
2. Uses a newly created private scratch directory and a restricted build
   environment with no inherited API credentials. There are no remote SwiftPM
   dependencies, plugins or binary targets.
3. Attempts Swift release XCTest tests, then builds all four native products
   from source. The removed historical diagnostic modules are not compiled.
   On a Command Line Tools-only host without XCTest, the explicit
   `--allow-portable-tests` flag enables a labelled assertion runner over the
   existing simple test bodies linked to fresh production objects. It adapts
   assertion names/base classes in generated copies and rejects unsupported
   lifecycle/async features. This is **not an Apple XCTest pass**. Its results
   and the original XCTest blocker are both retained in logs/provenance.
4. Packages the app, helpers, localization resources, device-role template and
   the newly source-built libusb library. Runtime library paths are rewritten to
   the app's own `Contents/Frameworks`; remaining dependencies must be Apple
   system libraries/frameworks.
5. Embeds `Contents/Resources/build-provenance.json`: commit, dirty status,
   hashes of source/build/config inputs, compiler and SDK, dependency source
   identity/hash, and test-log hash.
6. Ad-hoc signs the library, helpers and app; verifies the full bundle signature;
   runs helper **preflight/help only** smoke checks. These checks do not create
   displays, open/claim USB devices, or request screen permission.
7. Writes the app ZIP, external full-file hashes and build/test logs alongside
   the app under a fresh `build/privacy/run-*` directory.

This is a **local provenance record**, not a GitHub/Sigstore build attestation or
an independently reproduced bit-for-bit match to an upstream download.

## Identity, state and eventual screen testing

- App: `Quad Monitor Local.app`
- Bundle ID: `com.sebalmeida.quadmonitor.local`
- State: `~/Library/Application Support/Quad Monitor Local/`
- Per-unit device mapping, if needed:
  `~/Library/Application Support/Quad Monitor Local/panel-layout.json`

Do not commit a user's panel identifiers, screenshots, local runtime logs or
private configuration into the public fork. The bundled upstream mapping is a
**template**, not automatic validation of another physical unit.

The app must be installed/launched and granted its **own** Screen Recording
permission before a physical-screen test. The published app's permission is not
proof of authorization for this different signing identity. Do not run both USB
clients concurrently. Building does not switch the running screens to this app.
Dock pinning is default-off; Accessibility is not needed for basic display use.

## Important residual limitations

- No outbound-network sandbox is imposed by this build. Static source review
  found no implemented exfiltration path, which is not an egress guarantee.
- The private virtual-display API, macOS, compiler/SDK and device firmware remain
  trust dependencies. The source and dependencies may still have undiscovered
  defects.
- `Stop` can restore the original RacerUSB launch agent when that session took
  ownership from it. A permanent removal/revocation of RacerUSB is a separate,
  explicit user decision; do not claim the privacy migration is finished merely
  because the local app builds.
- Self-build and offline test success do not establish physical-panel, USB
  throughput, reconnect, sleep/wake or endurance acceptance. Those are separate
  tests. Ad-hoc signing is integrity metadata, not independent publisher trust.
- No license is invented for upstream code. Licensing remains unresolved and
  should be clarified before broader redistribution.
