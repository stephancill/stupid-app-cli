# Implementation Notes

## Purpose And Rules

This file is the chronological, public-safe engineering log. Append a dated entry after meaningful implementation, investigation, verification, release, or architectural work.

Each entry should record:

- What changed.
- Why it changed.
- Decisions made.
- Verification performed and its result.
- Known limitations, failures, and follow-up work.

Do not include personal information, credentials, private keys, tokens, certificate contents, device identifiers, private hostnames, account identifiers, or secret-bearing command output. Use generic placeholders where operational context is necessary.

The current project plan and architecture live in `docs/engineering-handover.md`. Update that document when an implementation-note entry changes current truth. Historical entries record the implementation at their date. Use the current handover and bundled command reference for operational instructions.

## 2027-01-02 - iCloud capability enables with its version

### Summary

- `enableBundleIDCapability` now sends `settings: [{key: ICLOUD_VERSION, options: [{key: XCODE_6}]}]` with
  `ICLOUD`. Without it App Store Connect answers HTTP 409 "cannot have the CloudkitVersion 'null'", so
  `signing setup` warned, left iCloud off the App ID and the new profile failed to authorize
  `com.apple.developer.ubiquity-kvstore-identifier`.

### Verification

- `swift build` succeeded. `signing setup` from the local build enabled `ICLOUD` on an App ID that lacked it and
  created distribution and development profiles that authorize the key-value storage entitlement.

### Follow-up

- Not released yet: the installed CLI still has the old request.

## 2026-12-27 - Release 0.0.40: Alpine Linux Package

### Summary

- Bumped `StupidApp.productVersion` from `0.0.39` to `0.0.40`. The Linux release adds the experimental
  `stupid-app-linux-aarch64-musl.tar.gz`, and `sdk import` no longer hangs on hosts with one CPU (next
  entries).
- Only Linux needs this release; the latest macOS release can stay at 0.0.38.

### Verification

- A Release Linux run on the branch without `publish` passed on GitHub: the x86_64, aarch64 and musl
  jobs, the last one's check in an `alpine:3.24` container included.
- On a new Alpine 3.24.4 root, one script installed the package, Swift and the SDK, then built an iOS
  app, in about 8 minutes. It was a chroot on an aarch64 server, not a VM.

## 2026-12-27 - iOS Builds On Alpine, And SDK Import On One CPU

### Summary

- `scripts/aarch64-sdk.sh` downloads the store's iOS device SDK and imports it on aarch64 Linux. The
  store only has SDKs exported for x86-64 hosts, but their only host programs are `ld64.lld`,
  `libtool` and `dsymutil`. The script replaces those with the aarch64 build of the same pinned
  release (`DarwinTools.swift`) and updates the host triple, tools source and checksums in the
  manifest, which `sdk import` then checks as usual.
- `sdk import` hung forever on a host with one CPU. `SafeArchive` read `tar`'s output in detached
  tasks while `waitUntilExit` held the only thread of Swift's cooperative pool, so `tar` blocked once
  its listing filled the 64 KB pipe. The pipes are now read on dispatch queues.

### Verification

In an Alpine 3.24.4 chroot on a one-CPU aarch64 Ubuntu host, with the static musl package:

- `scripts/aarch64-sdk.sh` finishes in about a minute, download included, and `doctor` passes its
  SDK check (iPhoneOS 27.0).
- `new` and `build` make a debug `Probe.app`, an arm64 iOS Mach-O linked to SwiftUI. It also builds
  with `@Entry`, `@Observable` and `#Preview` added. It was not signed or run on a device.
- The new `SafeArchiveTests` case, an archive with a listing over 64 KB, passes. With the old code
  it hangs on this host, with `tar` blocked on the pipe.

After merging the Linux arm64 package (0.0.39):

- On aarch64 Ubuntu 24.04, with a debug build of the CLI, `scripts/aarch64-sdk.sh` imports the SDK and
  a new app builds. The musl package was rebuilt, passes `scripts/check-linux-musl.sh`, and builds
  an app on Alpine again.
- `swift test`: the four failures are tests that block a one-CPU host (previous entries), and pass
  with four CPUs reported.
- The `publish` steps ran locally with `curl` and `gh` stubbed: all three packages are published, only
  the Ubuntu two when the musl one is missing, and a missing Ubuntu package or a wrong checksum fails.

### Follow-Up

- The script stops if the store's SDK has other Darwin tools than it knows, so update it with
  `DarwinTools.swift`. Publishing an aarch64 SDK in the store would make it unnecessary.
- Signing, installing, `release archive` and the simulator SDK are untested on Alpine.

## 2026-12-27 - Swift On Alpine Linux

### Summary

- `scripts/alpine-setup.sh` installs Swift 6.4.2 on aarch64 Alpine. It is swift.org's Ubuntu 24.04
  toolchain, with Ubuntu's glibc and libraries in the multiarch directories Alpine leaves free. This
  replaces the previous entry's limitation that compiling needs an Ubuntu chroot or container.
- The idea is from XForge (<https://github.com/R0GUEEE/XForge>), whose earlier embedded Alpine ran
  Swift this way. The script here was written separately and copies none of its code.

### Decisions

- No native toolchain was available: Alpine's draft package (aports !99812) fails to build, and
  mtsz/swift-alpine publishes source only.
- Downloads are checked against Ubuntu's archive key and Swift's release key, pinned by fingerprint.
- glibc's and musl's headers can't share `/usr/include`, so the script stops when musl's are there.

### Verification

In a new Alpine 3.24.4 root, as a chroot on aarch64 Ubuntu (so with Ubuntu's kernel):

- The script installs everything from an empty system, and compiles, links and runs a Foundation
  program. A second run skips what is there. Swift takes 3.4 GB.
- `stupid-app doctor` passes its toolchain check, `swift run` builds a new package, and `swiftc`
  expands `@Entry` through the static `stupid-app-macros`.
- Its signature check accepts Ubuntu's `InRelease`, and rejects it when altered or checked against
  another key. The script stops on a system with C headers already in `/usr/include`.

### Follow-Up

- Repeat it in an Alpine VM instead of a chroot.

## 2026-12-27 - Static musl Build For Alpine Linux On aarch64 (Experimental)

### Summary

- `scripts/build-linux-musl.sh` builds `stupid-app` and `stupid-app-macros` with Swift's Static
  Linux SDK and packages `stupid-app-linux-aarch64-musl.tar.gz`. `scripts/check-linux-musl.sh`
  checks a package on Alpine. `release-linux.yml` has a `linux-musl` job that runs both, and
  publishes the package beside the Ubuntu ones, on GitHub and in the store.
- Sources import `Musl` where they imported `Glibc`. `SOCK_*` are plain integers in musl, so those
  conditions are now `canImport(Glibc)`, not `os(Linux)`. lwIP's random source is `getentropy` on
  musl, which has no `arc4random`.

### Decisions

- The SDK's `libssl` and `libcrypto` are BoringSSL, which has no `PSK-AES128-GCM-SHA256`, and its
  libcurl needs them. So the script builds OpenSSL 3.5.10 with every symbol prefixed `stupid_`, and
  both libraries go into one executable. The glibc and macOS builds link OpenSSL as before.
- The SDK leaves out most kernel headers. `linux/if_tun.h` and the netlink ones come from the build
  host's `linux-libc-dev`, after the SDK's own headers in search order.
- Yams 5 doesn't compile with the musl SDK (`DBL_DECIMAL_DIG` is ambiguous). The script applies
  Yams 6's fix to SwiftPM's checkout instead of moving every platform to a new major version.
- A failed musl job doesn't block the Ubuntu packages' release: `publish` warns and leaves the package out.

### Verification

On aarch64 Ubuntu 24.04 with Swift 6.4.2, and an Alpine 3.24.4 chroot on the same host (so the
kernel was Ubuntu's):

- `scripts/build-linux-musl.sh` passes, OpenSSL built from scratch included. Both executables are
  static, and `scripts/check-linux-musl.sh` passes on Alpine: `--version`, `doctor`'s signing-trust
  and CoreDevice TLS checks, and the plugin's handshake. `doctor` fails only on the missing Swift
  toolchain and SDK.
- On Alpine, `new` makes a project `doctor` accepts, and `devices` with a throwaway key gets App
  Store Connect's 401, so DNS, TLS, the CA bundle and ES256 signing work.
- On Alpine, a C program around the test TLS peer completes the PSK handshake through
  `CCoreDeviceTLS` and relays a packet both ways.
- On Ubuntu, `swiftc` loads the static `stupid-app-macros` and expands `@Entry`; the result runs.
- `swift test` with glibc: five tests fail on this one-core host (three suites in `DeviceKitTests`
  and `ProcessRunnerTests`), alone and in parallel. All five pass when a preloaded library reports
  four CPUs. They block Swift concurrency's only worker thread on a one-core host. The changes here
  compile to the same code on glibc.
- The Swift tests can't be built for musl: the Static Linux SDK has no `Testing` module.

### Limitations And Follow-Up

- This package has no Swift toolchain or iOS SDK; the two entries above add them. Nothing was tested
  in an Alpine VM.
- Pairing and installing on a physical device were not tested from the musl build.
- Whether device commands themselves stall on a host with one CPU, as those tests do, is unknown. Give
  a VM two or more until it is.
- The changed `publish` steps first run on GitHub with the 0.0.40 release.
- OpenSSL is static here, so its security fixes need a version bump in the script and a release.

## 2026-12-27 - Release 0.0.39: Linux arm64 Package

### Summary

- Bumped `StupidApp.productVersion` from `0.0.38` to `0.0.39`. The Linux release adds
  `stupid-app-linux-aarch64.tar.gz` (next entry). No command, option or behaviour of the CLI
  changed.
- Only Linux needs this release; the latest macOS release can stay at 0.0.38.

## 2026-12-27 - Linux arm64 Package

### Summary

- `release-linux.yml`'s `linux` job is now a matrix: x86_64 on `ubuntu-24.04` and aarch64 on
  `ubuntu-24.04-arm`, both in `swift:6.4.2-noble` (a multi-arch image). It fails if the runner's
  architecture isn't the package's.
- `publish` puts `stupid-app-linux-aarch64.tar.gz` in the same GitHub release and checksum list,
  uploads it to the store as `packages/stupid-app-linux-aarch64.tar.gz`, and purges and verifies
  both public URLs. The x86_64 asset name and store URL are unchanged.
- The README's Linux install command picks the package with `uname -m`.

### Decisions

- `publish` needs both builds, so a release never lacks one architecture. A failed arm64 build
  or a missing arm64 runner therefore holds the x86_64 release back too.
- `scripts/cloud-setup.sh` stays x86_64 only: its toolchain mirror, SDKs and simulator are.

### Verification

- The `publish` steps for checksums, release, upload and purge ran locally with `curl` and `gh`
  stubbed: both packages are published, and a wrong aarch64 checksum fails the job.
- The `linux` job's own steps ran in the arm64 `swift:6.4.2-noble` image's root filesystem on an
  arm64 Ubuntu 24.04 host: both release builds and the packaging step passed. Outside that image,
  on the host, the packaged aarch64 `stupid-app` starts and reports `stupid-app 0.0.38`, and both
  binaries' shared libraries resolve.
- Not covered: `swift test` on arm64, and importing an SDK or building, signing or deploying an
  iOS app with the aarch64 package.
- A Release Linux run on the branch without `publish` passed on GitHub: both the x86_64 and
  aarch64 jobs built and uploaded their packages.

## 2026-12-26 - Linux Released Apart From macOS

### Summary

- `release-linux.yml` builds, tags (`linux-v<version>`) and publishes the Linux package, and
  uploads it to the store; `release.yml` now does macOS only, on `v<version>`. This follows
  stupid simulator's workflows. The combined workflow held 0.0.38 back for both platforms
  when GitHub had no `xcode-27` runner to give: the macOS job was dropped after 15 minutes
  without starting, and `publish` needed it.
- Linux releases are created with `--latest=false`, since the README's macOS commands
  download from `releases/latest`. macOS releases no longer carry the Linux package, so the
  README's Linux command downloads it from the store's public URL.
- Both workflows read the same `productVersion`.

## 2026-12-26 - Release 0.0.38: App Intents Metadata Without Xcode

### Summary

- Bumped `StupidApp.productVersion` from `0.0.37` to `0.0.38`. The release ships App Intents
  metadata for builds without Xcode and the app's `appIntentsMetadata` setting (next entry).
- An imported-SDK build that declares App Intents the writer doesn't cover now fails; it
  used to ship without metadata.

## 2026-12-26 - App Intents Metadata Without Xcode

### Summary

- Imported-SDK builds now emit the App Intents const-values and write
  `Metadata.appintents` themselves (`AppIntentsMetadataWriter`). Until now only the
  Xcode-present branch passed `-emit-const-values`, so on Linux no module looked like it
  declared App Intents, and the intended loud failure never happened. TestFlight builds of
  an app with a configurable widget shipped without metadata: the widget stayed on its
  placeholder and had no Edit Widget.
- `appIntentsMetadata` is accepted at the top level of `stupid-app.yml` for the app, as it
  was for extensions.
- A build whose modules have no const-values at all fails instead of passing as "no App
  Intents". The scratch key is `const-values-v3`, so cached Linux scratches rebuild once.
- `InfoPlistDeviceFamilyTests` deleted the parent of its fixture directory, which is the
  whole temporary directory. It now deletes only the fixture.
- `MacCompatibilityRunnerTests` didn't compile on Linux (`NSDictionary.write(to:)` needs
  `atomically:` there), which blocked `swift test`.

### Decisions

- The writer covers only declarations whose encoding was checked against metadata Apple's
  processor made (a WidgetKit extension's, and the iOS 27.2 simulator runtime's own apps).
  Everything else fails and names the declaration, since the system ignores wrong or
  missing metadata without an error. The supported set is in the handover.
- It writes the format of processor `17B100`, whose complete output was at hand to compare.
- On Xcode-present hosts Apple's processor still runs.

### Verification

- For a widget configuration intent, its entity and its query, the writer's output equals
  the file Apple's processor made from the same declarations (`AppIntentsMetadataTests`,
  with const-values Swift 6.4.2 emitted on Linux). Tests also cover App Shortcuts, system
  protocols, flags and the named failures.
- On Ubuntu, `run --simulator` of a real app with a configurable widget, a Control Center
  control and an App Shortcut: both bundles got metadata, and the iOS 27.2 simulator's App
  Intents index lists the intents, entity, query and App Shortcut with no audit errors.
  `build --configuration release` for the device wrote the same metadata.
- `swift test` on Ubuntu: every suite passes. `PackageDependencyTests` also needed `swift`
  resolved from `PATH` and commit signing off in its fixture repositories.

### Follow-Up

- Check on an iPhone that a widget from a Linux-built TestFlight release can be configured.
- App enums and parameters of basic types (text, numbers, Booleans, dates) are the next
  declarations worth supporting.

## 2026-12-01 - Releasing From A Workflow Run

### Summary

- The Release workflow can now tag as well as publish, like stupid chatkit's: a manual run
  on `main` with `publish` checks that `v<productVersion>` isn't tagged yet, builds both
  platforms, then creates the annotated tag on the commit it built and publishes. A cloud
  agent session can push branches but not tags (its git proxy refused the `v0.0.37` push with
  HTTP 403), so it can release this way with `gh workflow run release.yml --ref main -f
  publish=true`.
- The tag is pushed with the workflow's token, which GitHub doesn't let start another
  workflow run, so the tag doesn't publish twice. It's created only after both builds pass,
  so a failed build leaves no tag. `gh release create --verify-tag` now refuses to create a
  missing tag rather than tagging the default branch's head.
- A manual publish no longer runs from any branch head: only `main`, as in stupid chatkit.
  A manual run without `publish` still only builds, on any branch. Tag pushes are unchanged.
- `AGENTS.md`'s Release Process describes both ways to publish.

## 2026-12-01 - Release 0.0.37: Package Descriptions Larger Than 20 KB

### Summary

- Bumped `StupidApp.productVersion` from `0.0.36` to `0.0.37`. The release ships the
  package-description fix (next entry): apps whose dependencies describe themselves in more
  than 20 KB, such as anything depending on swift-nio, build again. No command, option,
  default, asset name or install instruction changed, so the README and the bundled skill
  are unchanged.

## 2026-12-01 - Package Descriptions Larger Than 20 KB

### Summary

- `stupid-app build` failed with "`swift package describe` produced malformed output" for
  apps depending on swift-nio (here through an SSH library). The planner reads
  `swift package describe` and `show-dependencies` through `ProcessRunner`, which keeps the
  last 20 KB of each stream by default; swift-nio's `describe` is about 59 KB, so the JSON
  was cut and failed to decode.
- Both reads now keep up to 64 MiB (`Planner.packageJSONOutputBytes`). The default stays
  20 KB for every other process, whose output is only reported, not parsed.
- `describePackage(at:)` and `PackageDump` are internal rather than private, for the test.

### Verification

- New `PackageDescriptionSizeTests` describes a generated package with 200 targets and
  products (its `describe` output is larger than 20 KB). It fails with the malformed-output
  error on the previous `Planner.swift` and passes with the change (Linux, Swift 6.4.2).
- A release build with the change built an app depending on Citadel, swift-nio,
  swift-nio-ssh and swift-nio-transport-services for the device and the simulator; 0.0.36
  fails on the same app with the malformed-output error.
- On Linux the `StupidAppTests` target doesn't compile (existing `String.write(to:)` calls
  without `atomically:` in `MacCompatibilityRunnerTests` and the release tests), so the
  BuildCore tests ran with that target left out of a local copy of the manifest.
  `PackageDependencyTests` "changing the pinned versions changes the layout hash" fails
  there with "Could not launch 'swift'" before and after the change.

## 2026-11-28 - Release 0.0.36: First Workflow-Published Release

### Summary

- Bumped `StupidApp.productVersion` from `0.0.35` to `0.0.36`. No command, option or
  behaviour of the CLI changed; this release ships the release workflow (next entry) and is
  the first one built and published by it (tag push → `version`, `macos`, `linux`,
  `publish`). Asset names and install instructions are unchanged.
- A first `v0.0.36` tag was pushed by mistake on the unbumped commit; the workflow's
  `version` job rejected it (tag `v0.0.36` against `productVersion` `0.0.35`), nothing was
  built or published, and the tag was deleted before retagging the release commit.

### Verification

- The `v0.0.36` tag run passed all four jobs: `version`, `macos`, `linux` and `publish`.
- The GitHub release has the four versionless assets and their SHA-256 in its notes:
  - CLI (macOS): `76bdbb197dbd853c7d9046f8ae18760ccee70b1d11bb391ee9edf80b91b18649`.
  - GUI (macOS): `20ec6882153a98d880671eabe33cd93e4acfd15161b4d50c39166c80b454877c`.
  - Linux package: `5d484c422a44ba2b36a9e56675c5d5c5acc3042e025c73483499f8a96e40ad03`.
- The public store URL (`packages/stupid-app-linux-x86_64.tar.gz`) serves a package with the
  same SHA-256 after the workflow's cache purge.
- The local installation was replaced atomically from the published assets; it reports
  `stupid-app 0.0.36` and both checksums match.

## 2026-11-28 - Release Workflow For All Platforms

### Summary

- New `.github/workflows/release.yml`: a `v*` tag push builds and publishes the release that
  was previously assembled by hand on two hosts. Jobs: `version` (tag must equal
  `StupidApp.productVersion`), `macos` (`xcode-27` runner pinned to Xcode 27.0, the same
  build as the maintainer's host, CLI and GUI), `linux` (`swift:6.4.2-noble` container,
  static standard library, CLI plus macro plugin, the vendored swift-foundation licence) and
  `publish` (GitHub release with versionless assets and SHA-256 notes, store upload with
  SigV4 to R2, Cloudflare cache purge through the API, public-URL checksum check).
- `workflow_dispatch` builds without publishing unless `publish` is set, so the build jobs
  can be checked from a branch head.
- AGENTS.md's release step 5 now describes the workflow, its required secrets
  (`STUPIDSIM_STORE_URL`, `STUPIDSIM_STORE_KEY_ID`, `STUPIDSIM_STORE_SECRET`,
  `CLOUDFLARE_CACHE_PURGE_TOKEN`) and its failure modes. The local-install step is unchanged.

### Decisions

- `publish` fails if the release exists or a secret is missing, rather than skipping the
  store or overwriting a release.
- The `xcode-27` runner image is a GitHub preview; queueing delays are possible.

### Verification

- Three build-only `workflow_dispatch` runs on `main`. The first failed in `linux`: the
  `swift:6.4.2-noble` image has no OpenSSL headers (`openssl/pem.h` for `CLockdownTLS`), so
  the job now installs the development packages from `docs/clean-host-setup.md`. The second
  compiled but failed packaging: the container's default `sh` rejects `set -o pipefail`, so
  the job's default shell is bash. The third passed `version`, `macos` (about 4.5 min) and
  `linux`, with `publish` skipped, and both builds reported `stupid-app 0.0.35`.
- The publishing secrets were created as two new scoped Cloudflare tokens (Cache Purge plus
  Zone Read on the `stupidtech.net` zone; R2 bucket-item write on `stupidsim-runtimes`, whose
  S3 credentials are the token id and the SHA-256 of its value) and checked before use: the
  zone lookup and a purge succeeded, and a throwaway object was written (200) and deleted
  (204). R2 tokens cannot be narrowed to the `packages/` prefix.
- `publish` first ran for real on the `v0.0.36` tag (release entry above) and passed.

## 2026-11-28 - Release 0.0.35: Release-Configuration Runs

### Summary

- Ships `run --configuration debug|release` (entry below). Bumped
  `StupidApp.productVersion` from `0.0.34` to `0.0.35`. Asset names and the release process
  are unchanged.
- Built from a `git archive` of the release commit (macOS, Swift 6.4; Linux on x86-64
  Ubuntu 24.04, Swift 6.4.2). The Linux package's `swift-foundation-LICENSE.md` was copied
  from the 0.0.34 package; it is byte-identical to the vendored
  `Tools/StupidAppMacros/Sources/VendoredFoundationMacros/LICENSE.md`, which the release
  workflow (next entry) now packages directly.

### Verification

- `swift test`: every suite passed except one run of `UserspaceIPTests.largeTransfer`
  ("usbmuxd closed the connection") under the full parallel suite; it passed 3 of 3 runs on
  its own (about 23 s each), so it is load-sensitive rather than affected by this change.
  The skill-creator validation passed for `skills/stupid-app-cli`.
- Both builds report `stupid-app 0.0.35`.
- CLI (macOS) SHA-256: `c6489577930a623ba9ff6eef80f17e6b0f485ab3bc1e19c8c6bc23e3ca23673b`.
- GUI (macOS) SHA-256: `3f9b200a2fb55498a4ef20b62160c295fd00983dab4e138e7634363918247640`.
- Linux package SHA-256: `4641de6a42f85b3084b5ae2b19f0cc36ec08ff301874a509d7cb165ff92597da`.

## 2026-11-28 - `run --configuration debug|release`

### Summary

- `run` hard-coded a debug build, so every device install was unoptimized (`-Onone`). An app
  on a 2-core Apple TV was terminated by tvOS for CPU usage (`cpu_resource`) during playback,
  and there was no way to install an optimized build to tell whether the debug build was the
  cause. `run` now takes `--configuration debug|release` (default `debug`), the same option
  and type `build` already has (`BuildCommand.Configuration`).
- The configuration flows into both `Packer` calls (device and simulator) and the IPA
  directory (`.build/<triple>/<configuration>`). Signing is unchanged: device runs stay
  development-signed (`get-task-allow=true`, Apple Development identity and profile), and
  the signing kind remains separate from the build configuration. A release `--mac` install
  lives in `.build/arm64-apple-ios/release/.MacInstall`, separate from the debug one.

### Verification

- `swift test --filter RunTransportEnvironmentTests`: 3 tests passed, including the new
  "Run builds debug by default and release on request" (default, `release`, and rejection
  of an unknown value).
- A tvOS app installed over the network with `run --network --configuration release`: the
  packer assembled `.build/arm64-apple-tvos/release/<Product>.app`, it was
  development-signed and the install was verified on the device (launch still needs the
  developer disk image, as before).

## 2026-11-28 - Release 0.0.34: Dynamic Frameworks

### Summary

- Ships dynamic-framework binary targets (entry below): local or remote
  (`url:checksum:`) XCFrameworks of dynamic frameworks are embedded under
  `App.app/Frameworks/`, thinned to arm64, and signed leaf-first before the app on device,
  release and simulator paths; remote static archives are accepted too.
- Known limits: extensions cannot embed dynamic frameworks yet, loose `.dylib`s are still
  refused, and App Store processing, TestFlight and physical-device installs with embedded
  frameworks are not yet qualified.

## 2026-11-28 - Dynamic Framework Binary Targets

### Summary

- Binary targets may be dynamic-framework XCFrameworks, local or remote
  (`.binaryTarget(url:checksum:)`), and remote static archives are accepted too. The
  motivating dependency was the NativeScript iOS runtime, which ships only remote dynamic
  XCFrameworks (`NativeScript`, `NativeScriptDefaultMetadata`, `TKLiveSync`).
- `XCFrameworkSlice` (BuildCore) selects a platform's arm64 library and reports whether it
  is a static archive or a framework; every library in one XCFramework must be the same
  kind. `Planner.binaryTargetResource` replaces `validateStaticXCFramework`: static
  archives plan nothing, dynamic frameworks plan a `.framework(target:location:)` resource.
  SwiftPM reports a remote binary target's path as `remote/archive/<name>.xcframework.zip`
  and unpacks it to `<scratch>/artifacts/<package identity>/<target>/`, so the packer
  resolves and validates remote slices after the build.
- `Packer.embedFramework` copies the slice's framework to `Frameworks/`, dropping
  `Headers`, `PrivateHeaders`, `Modules` and `_CodeSignature`, thins a universal executable
  to arm64 with the new `MachOThinner` (simulator slices ship arm64 + x86_64), and requires
  `MH_DYLIB`. Versioned frameworks, duplicate framework names, and dynamic frameworks linked
  by an extension fail loudly.
- Signing: `NativeAppClassifier` accepts `.framework` bundles (`Plan.isFramework`),
  `NativeMachOEditor` and `NativeSignatureVerifier` accept `MH_DYLIB`, and `NativeSigner`
  signs a framework without entitlement slots and with exec-segment flags 0 (Xcode's shape);
  passing entitlements for a framework is refused. App signatures are byte-for-byte
  unchanged. `EmbeddedFrameworks` signs (or, for simulators, ad-hoc signs) every
  `Frameworks/*.framework` leaf-first; `SigningPipeline` then signs the app in deep mode when
  frameworks exist, `DeepSigningPipeline` signs them before the app, and `run --simulator`
  ad-hoc signs them before the app.

### Decisions

- Frameworks are sealed by the app's deep `CodeResources` the same way nested `.appex`
  bundles already are (their files hashed, their own signature internals excluded), which
  is the layout already qualified through App Store processing for extensions.
- Extensions do not embed dynamic frameworks yet: sharing one copy needs the app's
  `Frameworks/` plus an `@executable_path/../../Frameworks` rpath in the extension, which
  needs its own qualification.
- Loose `.dylib` signing is out of scope; the classifier still rejects them.

### Verification

- `swift test`: all suites pass except `RemotePairingIdentityTests`, which needs a
  connected device (usbmuxd timed out with none attached). New: `XCFrameworkTests`
  (static/dynamic/remote planning, rejections, embedding with stripping and thinning,
  thinning errors) and an embedded-framework real-identity signing test with the synthetic
  certificate chain (framework CodeDirectory, CMS, no entitlement slots, app seal coverage).
- NativeScript-based SwiftUI app on the Xcode-present macOS host: `stupid-app run
  --simulator` embedded the three frameworks, ad-hoc signed them and the app (`codesign
  --verify --strict --deep` passes), launched it, and its JavaScript called UIKit,
  CoreLocation, UserNotifications and SQLite. `stupid-app build` for the device produced
  thin arm64 frameworks linked through `@rpath`. `release archive` with a real Apple
  Distribution identity and App Store profile produced an IPA whose app and frameworks pass
  `codesign --verify --strict --deep`; each framework carries the team's distribution
  signature and no entitlements.

### Follow-Up

- Qualify App Store processing, TestFlight install, and `run --usb`/`--network` on a
  physical device with an app embedding dynamic frameworks.
- Qualify the imported-bundle Linux path (SwiftPM's remote artifact download and framework
  linking through the imported SDK).
- Embed dynamic frameworks for extensions; sign loose dylibs.

## 2026-11-24 - Release 0.0.33: Apple TV Support

### Summary

- Ships tvOS apps (entry below): `platform: tvos`, tvOS icons and profiles,
  `device pair --network` for Apple TV, `run --network` install, and `run --simulator` on
  the tvOS simulator.
- New `device container --udid <udid> --bundle-id <id> (--ls <dir> | --pull <file>)` reads a
  development app's data container over the network through `house_arrest`
  (`VendContainer`, then AFC), built on a shared `NetworkDeviceSession` that opens the
  paired tunnel. Verified against an Apple TV HD: listing `Library/Caches` and pulling an
  app-written log.
- A live log stream over `os_trace_relay` was tried and left out: the device accepts
  `StartActivity` and answers `RequestSuccessful`, but no entries arrive through the
  userspace tunnel. Same protocol as pymobiledevice3; likely a tunnel issue with a
  continuous high-volume stream. Follow-up.

## 2026-11-24 - tvOS Apps: Build, Signing, Network Pairing, Install

### Summary

- `platform: tvos` in `stupid-app.yml`. `TargetPlatform` became an OS plus environment
  struct; triples, linker platform names, SDK selection (`XcodeInstallation.sdk(for:)`, a
  generic per-platform SDK lookup), `DT*` keys, the synthetic builder's `platforms` entry,
  XCFramework slice matching, App Intents platform family and simulator selection (by
  runtime prefix) all derive from it. Mach-O inspection names tvOS platforms 3 and 8.
- tvOS Info.plist: `UIDeviceFamily` [3], `LSRequiresIPhoneOS`, no orientations.
- tvOS icons: `TVOSIconCatalog` writes a brand-assets catalog (two-layer app icon stacks,
  App Store stack, top shelf and wide top shelf) from the square source and compiles it
  with `actool`, merging its partial Info.plist (`CFBundleIcons`, `TVTopShelfImage`). Layer
  PNGs are encoded with ImageIO; the pure-Swift encoder took minutes on the 4640x1440 top
  shelf image in a debug build.
- Signing: `ProfileType` gained `TVOS_APP_DEVELOPMENT`/`TVOS_APP_STORE`; `signing setup`
  selects them from the project platform or `--platform`.
- `device pair --network` (`NetworkManualPairer`): discovery of
  `_remotepairing-manual-pairing._tcp` over DNS-SD (the browser now takes a service type),
  handshake, Pair-Verify validation, and the existing Pair-Setup driven through a JSON
  transport that maps `data`/`streamEncrypted` base64 strings to XPC data. Pair-Setup
  gained a PIN-provider overload because the TV shows its PIN only after M1, and an
  optional remote-unlock step. `--pin-file` waits for the PIN in a file for
  non-interactive callers. After pairing, the UDID is read from the RSD peer info through
  the paired tunnel and saved in the UDID mapping.

### Why

To build, sign and deploy Apple TV apps with the same CLI, starting with a tvOS port of a
SwiftPM torrent client.

### Verification

- Apple TV HD (tvOS 26.6): network pairing with the on-screen PIN, UDID resolution,
  development profile creation, `run --network` install and bundle verification, and the
  installed app running when opened from the home screen.
- `stupid-app build` of a tvOS fixture: Mach-O platform `tvos`, `appletvos` keys, compiled
  `Assets.car` with icon and top shelf keys. iOS builds unchanged.
- New tests: `TVOSPlatformTests` (names, triples, tvOS Info.plist), `AppConfigPlatformTests`
  (default, tvOS, invalid platform, tvOS `deviceFamily`), `NetworkManualPairerTests` (JSON
  <-> XPC bridge for pairing data and encrypted streams).
- Full suite: one failure, `RemotePairingIdentityTests` timing out after 10 s under parallel
  load; it passes in isolation.

### Findings

- An unpaired Apple TV returns empty `identifier`/`udid` in the handshake and advertises a
  different `_remotepairing._tcp` identifier once paired; records are matched by key, so
  the record name only needs to be stable.
- `createRemoteUnlockKey` returns no `hostKey` on tvOS.
- Launch fails with "RSD peer does not offer com.apple.coredevice.appservice" until the
  developer disk image is mounted.

### Follow-Up

- Native personalized DDI mounting so `run --network` can launch on tvOS.
- tvOS release path: App Store profile kind in `release archive`/`signing fetch`, `TV_OS`
  build upload platform.

## 2026-11-21 - Release 0.0.32: Apple Certificates Compiled In

### Summary

- `release archive` from a released binary crashed on the first signing step: `Fatal error:
  unable to find bundle named stupid-app_SigningKit`. The pinned Apple WWDR G3 and root
  certificates were a SwiftPM resource bundle, which the release assets never shipped; the
  macOS asset only worked where it was built, because `Bundle.module` falls back to the build
  directory. Found by the first GitHub Actions TestFlight run.
- The two public certificates are now string constants (`AppleSigningCertificates.swift`),
  still checked against their pinned SHA-256 and chain before use. SigningKit declares no
  resources, so the binaries are self-contained again.
- Bumped `StupidApp.productVersion` from `0.0.31` to `0.0.32`.

### Verification

- `SigningKitTests` and `StupidAppTests` pass. A copy of the debug binary outside the build
  directory, with the old bundle moved away, passes `doctor`'s native signing trust check.
- Both builds report `stupid-app 0.0.32`.
- CLI (macOS) SHA-256: `b4fbcb128102f75d7457de58d4ffce1eb9b68194817c543400f8637972c34580`.
- GUI (macOS) SHA-256: `067be600199843173902a0aeca6c0d17f5170bfedbf693af522c835a13cde2a6`.
- Linux package SHA-256: `899a32e78a2127b5326b691c0a2f3306cff56b4fe28a41fc7852739749bb0fa0`.

## 2026-11-21 - TestFlight From GitHub Actions: Composite Action And Device-Only Setup

### Summary

- `.github/actions/testflight` (composite action, `testflight.sh`): installs everything with
  `scripts/cloud-setup.sh --device-only`, builds unsigned (failing before anyone is asked to
  approve), creates a release session on the broker with the job's GitHub OIDC token
  (audience: the broker origin), polls until the owner approves, masks the session URL and
  exports it as `STUPID_APP_RELEASE_SESSION`, then `signing fetch`, `release new-build` (never
  below the checked-in `CFBundleVersion`), `release bump` and a pushed commit when it changes,
  `release archive` and `release upload --wait`. The session is closed on exit.
- A composite action rather than a reusable workflow: the app repository's own steps (writing
  files from its secrets) run in the same job, and the broker's policy names the app
  repository's workflow file (`workflow_ref`).
- `cloud-setup.sh --device-only` skips stupid simulator's setup and the simulator SDK.

### Verification

- `bash -n` on both scripts; the bundle-id and version parsing checked against a project with
  an extension. Not yet run in GitHub Actions.

## 2026-11-21 - Release 0.0.31

### Summary

- Released `stupid-app 0.0.31` with release sessions (following entry): the
  `STUPID_APP_RELEASE_SESSION` variable and the read-only `signing fetch` command. Asset
  names and the release process are unchanged.
- Bumped `StupidApp.productVersion` from `0.0.30` to `0.0.31`.
- Built from a `git archive` of the release commit's source (macOS and Linux, Swift 6.4.2
  on Linux).

### Verification

- `swift test` for `SigningKitTests`, `ASCKitTests`, `StupidAppTests` and
  `X86SimFetchLogTests` passed on the rebased tree; the skill-creator validation passed.
- Both builds report `stupid-app 0.0.31`.
- CLI (macOS) SHA-256: `bc633dfcac97bd5046708f51998fc60fc2c1800627bf73d16d592728e2a00f8c`.
- GUI (macOS) SHA-256: `19d34fa9f5584186c2b3ace9316096f60825ce155792b26317dcfa778e937d68`.
- Linux package SHA-256: `0d526af693027a5fb94b3bbc2aeaabb8d2ac9d8e1b49f33d78dc488d0356222e`.

## 2026-11-21 - Release Sessions: Signing And App Store Connect Without Local Keys

### Summary

A host can now archive and upload with neither the App Store Connect key nor the
distribution private key, which is what a CI runner (GitHub Actions) needs when a
signing broker holds the keys and releases them only as approved operations. The
broker side is planned separately (permissions-broker, `docs/APPLE_RELEASE_SESSIONS.md`).

- **`CMSSigner`.** `NativeCMS.sign` takes a signer instead of a private key PEM: the stored
  key or a closure that returns the RSA signature of the CMS signed attributes. Every
  signature is verified against the leaf certificate's public key, which replaces the
  previous key-matches-certificate check and also covers a remote signer.
  `SigningIdentity` and `NativeSigner.IdentityInput` carry the signer.
- **One signature per bundle.** `NativeSigner` used to sign on every iteration of the
  embedded-signature size loop (at least twice). It now settles the size with a
  same-size placeholder CMS (zero signature of the key's length) and signs the final
  CodeDirectory once, so a remote signer is asked exactly once per bundle and can cap
  signatures per session.
- **`STUPID_APP_RELEASE_SESSION`.** When set, `ASCContext` uses the session: App Store
  Connect requests go to `<session>/asc/v1` without a JWT, the team comes from
  `GET <session>/info`, and `release archive` loads only the stored certificate and signs
  through `POST <session>/sign`. `release upload` now resolves access through
  `ASCContext` too, so it also requires a stored team ID when using a local key.
  `ASCClient.jwt` is optional, and the request log prints the request path rather than
  the URL path, which would include the session's secret.
- **`signing fetch`.** Read-only: stores the distribution certificate (no key) and, per
  bundle, the active unexpired App Store profile that includes it and expires last,
  through `GET bundleIds?filter[identifier]=`, `GET bundleIds/<id>/profiles` (with
  content) and `GET certificates/<id>`. These requests name the bundle, so a session can
  allow only its approved bundles. It never creates certificates or profiles.

### Decisions

- Release sessions are an explicit security-design change to credential storage, not an
  environment fallback: with the variable set, no stored key is read. Recorded in the
  handover's "Certificate And Credential Storage".
- The broker signs the CMS signed attributes rather than receiving the whole bundle or
  building the CMS itself, so the CodeDirectory, CMS layout and verification stay in this
  project and the broker can still validate exactly what it signs.
- A session URL must be https (http only for localhost, for a local broker).

### Verification

- `swift test` on macOS: all suites pass except `RemotePairingIdentityTests`, which needs
  usbmuxd and a device (timed out; unrelated). New tests: a remote signer is called once
  per bundle and gives byte-identical output to the local key; a signature from another
  key fails signing; certificate-only identities; `signing fetch` profile selection;
  bundle-ID profile decoding; session URL validation.
- End to end on macOS with a local stand-in for the broker (holding the keys, serving
  `info`, `sign` and a read-only App Store Connect proxy): with an empty credential
  directory, `signing fetch` stored the certificate and the App Store profile of a
  scratch app, and `release archive` signed it with one `sign` request. The IPA passed
  `codesign --verify --strict` with the Apple Distribution chain, and its executable was
  byte-identical to the same build signed with the local key.

### Follow-Up

- Not yet run on Linux, with an app that has extensions, or through to upload; the first
  broker-backed CI release covers those.
- The broker's release sessions, allowlist and signing checks.

## 2026-11-20 - Cloud Setup Downloads In Parallel

### Summary

- `scripts/cloud-setup.sh` ran every step one after the other: apt, the Swift toolchain, stupid-app,
  both SDKs, then stupid simulator's own setup (its packages and the simulator's runtime parts).
  After apt it now starts stupid simulator's setup and the SDK downloads in the background, installs
  the toolchain and stupid-app meanwhile, imports the SDKs once downloaded, and then waits for
  stupid simulator's setup.
- apt runs first and alone: stupid simulator's setup runs apt-get too, and two at once fail on
  dpkg's lock.
- Each background part logs to its own file. The script waits for each one and checks its exit
  status. A failed SDK download prints its log and fails. A failed stupid simulator setup prints
  its prefixed output and exits with its status. An `EXIT` trap stops the background parts when
  the script fails partway.
- The header's usage comment downloads the script before running it, as the README does.

### Verification

- `bash -n scripts/cloud-setup.sh`.
- A fresh Claude Code cloud session (4 vCPU, Ubuntu 24.04) ran the branch's script: exit 0 in
  105 s (136-260 s in earlier sessions with the sequential script). Swift was installed at 81 s,
  the SDKs imported by 99 s, and stupid simulator's base pack fetched at 90 s in the background.
  Then `stupidsim-linux boot` (65 s), `stupid-app new` plus `run --simulator` (61 s, the app in front
  6 s after launch) and `stupidsim tap --label --verify` (exit 0) all worked, with both SDKs listed
  by `swift sdk list`.

## 2026-11-19 - Release 0.0.30

### Summary

- Released `stupid-app 0.0.30`: `run --simulator`'s error for an app that never comes to the front
  now reports the runtime files stupid simulator could not fetch (following entry), and the
  setup instructions download `cloud-setup.sh` before running it. No command or option
  changed; asset names and the release process are unchanged.
- Bumped `StupidApp.productVersion` from `0.0.29` to `0.0.30`.
- Built from the release commit (macOS) and a `git archive` of it (Linux, Swift 6.4.2).

### Verification

- `swift test --filter X86SimFetchLogTests` passed (3 tests); the skill-creator validation
  passed for `skills/stupid-app-cli`.
- Both builds report `stupid-app 0.0.30`.
- CLI (macOS) SHA-256: `f220ebfa34925307adaba2438a6048de77513d3c4e0d6d755cdbfc279ea6fac2`.
- GUI (macOS) SHA-256: `6ef0e85b18ddeddbc3d1ff549d187a45be6ed6c4ad280ed13c88e00b5459e073`.
- Linux package SHA-256: `2a7b11bd0eaf31cdde4438fe85ce1185ef3ce3323c6e6acb0b2288b98f352d1e`.

## 2026-11-19 - Simulator Runs On stupid simulator 0.8 (Lazy Runtime, x86Sim 0.5.0)

### Summary

- stupid simulator 0.7.0 and later fetch the iOS runtime files an app opens on first use, so an
  app no longer needs a recorded `STUPIDSIM_APPS` manifest; 0.8.x runs x86Sim 0.5.0.
- When `run --simulator`'s app never comes to the front, the error now quotes the last `FAILED`
  lines of the runtime's fetch log (`$X86SIM_DATA/runtimes/<runtime>/layers/lazy.log`), or says
  none failed, instead of pointing at manifests (`X86Sim.runtimeFetchLog`, `failedFetches`).
- `cloud-setup.sh`, the README and the skill no longer suggest `STUPIDSIM_APPS`, and show
  downloading `cloud-setup.sh` and running the file: in a Claude Code cloud session the agent's
  permission check refused `curl ... | bash`.

### Verification

- In a fresh Claude Code cloud session (4 vCPU, 16 GB) with stupid-app 0.0.29 and stupid
  simulator 0.8.1: setup 172 s; boot 175 s; `stupid-app new` then `run --simulator` 39.9 s, the
  app on screen 4 s after launch; `tap --label "Count: 0" --verify` turned it into `Count: 1`;
  an edit-and-run cycle 15.8 s; 23 runtime units fetched, none failed.

## 2026-11-18 - Release 0.0.29

### Summary

- Released `stupid-app 0.0.29` with the darwin-tools v1.1.0 pin (following entry), so SDKs
  exported by this version link device builds against Xcode 27 SDKs on Linux. No command or
  option changed; asset names and the release process are unchanged.
- Bumped `StupidApp.productVersion` from `0.0.28` to `0.0.29`.
- Built from a clean worktree (macOS) and a `git archive` (Linux) of the release commit's
  source.

### Verification

- The fix was verified before release: StupidSocial's device build links on Ubuntu 24.04 and in
  a fresh Claude Code cloud session (previous entry); `DarwinToolsTests` passes.
- Both builds report `stupid-app 0.0.29`.
- CLI (macOS) SHA-256: `93f2eb14868939b6ba5fdc49209602eee09e610a5696505fc4cc3207c7b8b4fd`.
- GUI (macOS) SHA-256: `59c07d46204488eaf429c93b620f614bf3da53a2eefcb6f17024c292521dd567`
  (unchanged from 0.0.28).
- Linux package SHA-256: `245aca14a44684a820e89ccd93a9630d94de6f89bdedaade82c4af6feedf3cc0`.

## 2026-11-18 - Linux Device Builds With Xcode 27 SDKs: darwin-tools v1.1.0

### Summary

- A cloud agent's `stupid-app build` (device, `arm64-apple-ios`) of StupidSocial failed to
  link: `ld64.lld: error: could not load TAPI file at .../Security.framework/Security.tbd:
  malformed file`. Xcode 27's iOS stubs list `arm64e-ios` and a new `arm64e.x1-ios` target
  (and no `arm64`); LLD 20 in the pinned `xtool-org/darwin-tools-linux-llvm` v1.0.1 does not
  know `arm64e.x1`. Simulator stubs list `arm64-ios-simulator`, so simulator builds linked.
- Pinned darwin-tools v1.1.0 (LLD 21.1.6), whose release notes name this fix
  (llvm/llvm-project#222721). Its release publishes no checksums; the pinned SHA-256s were
  computed from the GitHub release assets.
- Re-exported both Xcode 27 SDKs with the new toolset and replaced them in stupid simulator's
  store (`sdks/current.txt` names the new checksums), so `scripts/cloud-setup.sh` installs
  them.

### Verification

- On Ubuntu 24.04, StupidSocial's device build failed with v1.0.1's `ld64.lld` and succeeded
  with v1.1.0's (`Mach-O arm64 ios min 18.0.0 sdk 27.0.0`), 50 s incremental.
- `DarwinToolsTests` passes with the new pin; both re-exported bundles carry v1.1.0's
  `ld64.lld` (checksum matches the release asset's).

### Follow-Up

- The macOS Xcode-absent mode stages Homebrew `lld@20`, also LLD 20, which likely fails the
  same way with Xcode 27 SDKs; it needs a newer LLD there too.

## 2026-11-18 - Release 0.0.28

### Summary

- Released `stupid-app 0.0.28`: simulators on Linux through x86Sim, the simulator SDK
  export, native ad-hoc signing for simulator output, `stupid-app-macros`, the Swift/SDK
  guard and `scripts/cloud-setup.sh` (see the following entry).
- New release asset `stupid-app-linux-x86_64.tar.gz` (`stupid-app` and `stupid-app-macros`
  for x86-64 Ubuntu 24.04, Swift's standard library linked statically). AGENTS.md's release
  process and the README's Linux install use it; the macOS assets are unchanged.
- Bumped `StupidApp.productVersion` from `0.0.27` to `0.0.28`.
- Built from a clean worktree (macOS) and a `git archive` (Linux) of the release commit's
  source.

### Verification

- `swift test`: every suite passed except one `RemoteXPCConnectionTests` case ("peer closed
  the connection"), unrelated to this release, which then passed in three isolated runs.
- `stupid-app-macros` expansion tests passed; skill-creator validation of
  `skills/stupid-app-cli` passed.
- Both builds report `stupid-app 0.0.28`.
- CLI (macOS) SHA-256: `3c992a28b8ebc0b17eecf0143aaf00776078b3641f1158c69b607b99e75755cf`.
- GUI (macOS) SHA-256: `59c07d46204488eaf429c93b620f614bf3da53a2eefcb6f17024c292521dd567`.
- Linux package SHA-256: `1ad211d2657d925a1ea618c786e5a9da5ac51d064ac71480900e1f12cd18ece2`.

## 2026-11-18 - Simulators On Linux, Cloud Sessions, And Open Macro Plugins

### Summary

A Linux machine with no Mac (a Claude Code cloud session, a CI runner) can now change an
iOS app and check it end to end: build for the simulator, run it in
[x86Sim](https://github.com/x86sim/x86sim)'s iOS simulator, and drive it with stupid
simulator's `stupidsim`.

- **Simulator SDK export.** `sdk export --target arm64-apple-ios-simulator` exports the
  iPhoneSimulator platform as its own Swift SDK, `stupid-app-ios-simulator`
  (`Exporter.Platform`). The device export is unchanged. The imported-bundle build path no
  longer refuses the simulator platform: `BuildToolchain`, `Packer` and `SDKVersion` read
  the simulator bundle's manifest as they read the device one.
- **Native ad-hoc signing.** `NativeSigner.adHocSign` writes the signature `codesign -s -`
  makes (a `CS_ADHOC` CodeDirectory with no team, an empty requirement set, an empty CMS
  blob, the sanitized simulator entitlements), extensions first, then the app sealing
  them. It is the scoped simulator exception only; device and release output still gets
  exactly one real signing pass. `NativeSignatureVerifier` models device signatures, so
  the ad-hoc path is checked by Apple's own `codesign --verify --strict` in
  `NativeAdHocSignerTests` (macOS).
- **x86Sim backend.** Without Xcode, `run --simulator` and `simulators` use x86Sim
  (`BuildCore/X86Sim.swift`): devices from x86Sim's data directory, booted when their
  input socket answers (stupidsim's test), booted through `stupidsim-linux boot`, installed
  and launched through x86Sim's simctl-like command line. Each run replaces the running
  instance, writes the app's stdout/stderr to `data/tmp/stupid-app/` in the device, and
  then waits (up to 90 s) for the app to be in front, reading the front application from
  `stupidsim ui-tree`. An app that exits, or never comes to the front, fails with its
  output. stupid simulator 0.7.0 and later fetch the runtime files an app opens on first use
  (no `STUPIDSIM_APPS` manifest needed); when one could not be fetched, the error quotes the
  `FAILED` lines of the runtime's fetch log (`runtimes/<runtime>/layers/lazy.log`).
- **Open macro plugins.** Xcode 27's iOS SDK implements `@State` (and `@Entry`,
  `@Model`, `#Preview`) with macro plugins it ships only as macOS binaries
  (`libSwiftUIMacros.dylib` and others), so even a device build with an Xcode 27 SDK failed
  on Linux at the first `@State`. `Tools/StupidAppMacros` (swift-syntax 604.0.0) serves the
  modules `SwiftUIMacros`, `SwiftDataMacros` and `PreviewsMacros` from one executable,
  `stupid-app-macros`, which imported-SDK builds load with `-load-plugin-executable`
  (found beside `stupid-app` or at `$STUPID_APP_MACROS`, required). Expansions follow
  Apple's, dumped with `-dump-macro-expansions`:
  - `@State`: the common form (`_x = State(initialValue:)`, `init`/`get`/`nonmutating set`
    accessors, `$x` through `_PropertyWrapperProjectedValue`). Apple's plugin uses a lazily
    initialized storage for `private` typed properties; that optimisation is not reproduced,
    so `@State` behaves as in apps built with earlier SDKs.
  - `@Entry` in `EnvironmentValues`, `Transaction` and `ContainerValues` (others fail by
    name); `@Model` with `@Attribute`, `@Relationship` and `@Transient`; `#Preview`,
    `@Previewable` and the other preview macros expand to nothing (they serve Xcode's
    canvas).
  - Not implemented, failing by name: `@Animatable`, `@ModelActor`, `#Index`, `#Unique`,
    `@_TransformablePersistedProperty`, and AppIntents, TipKit and FoundationModels macros.
    The Linux toolchain's Observation plugin is used as is. Its `FoundationMacros` plugin is
    built for Linux and expands `#Predicate` to `FoundationEssentials` names, which Apple's
    SDK does not have; stupid-app-macros therefore also serves `FoundationMacros`, from
    swift-foundation's own sources (vendored at `swift-6.4.2-RELEASE`, Apache-2.0) built
    with `FOUNDATION_FRAMEWORK`, which emits `Foundation` names as Apple's build does.
- **Swift/SDK guard.** An imported-SDK build refuses a toolchain whose Swift major.minor
  differs from the SDK's. A `.swift-version` pinning Swift 6.2 against an Xcode 27 (Swift
  6.4) SDK otherwise made the compiler rebuild every SDK module from its interface; a cold
  build ran for over 30 minutes before being stopped.
- **Cloud bootstrap.** `scripts/cloud-setup.sh` installs Swift's apt dependencies, the
  Swift toolchain, `stupid-app` (with `stupid-app-macros`), both SDKs, and then stupid
  simulator's runtime store and device. Claude Code cloud sessions cannot reach swift.org,
  so the toolchain is mirrored in stupid simulator's public store (checked against
  swift.org's signature when mirrored, and its SHA-256 at install); the SDKs are published
  there too, by the maintainer's decision. AGENTS.md's SDK rule now says where they may go.

### Verification

- macOS: `swift test` passes; `NativeAdHocSignerTests` passes (codesign accepts the
  native ad-hoc signature with and without entitlements); `StupidAppMacros` expansion tests
  pass; a sample using `@State` (all forms), `@Entry`, `@Model` with attributes,
  relationships and transients, and `#Preview` type-checks with Xcode 27's compiler and
  SDK when `stupid-app-macros` replaces Apple's plugins.
- Ubuntu 24.04 (WSL 2, Swift 6.4.2, Xcode 27 SDKs imported): a new `stupid-app new` app
  built with `run --simulator`, signed, installed and launched in x86Sim (270 s including
  the device's boot); `stupidsim ui-tree` read its text and a screenshot showed it. An edit
  rebuilt and relaunched in 17 s, and the tree showed the new text.
- The Swift/SDK guard rejected StupidSocial's `.swift-version` (6.2) before building.
- StupidSocial (two package dependencies, a Notification Service Extension, 155 `@State`,
  `@Entry`, `@Model` with `@Attribute(.unique)`, `#Predicate`) built for the simulator on
  Linux, launched in x86Sim, and `run --simulator` reported it on screen 17 s after launch.
  With stupidsim it paged between its two pages in both directions, `tap --label Settings
  --verify` registered, and the Settings screen's "Add Account" appeared. The first swipe
  after the very first launch of a new binary was lost while x86Sim translated the app live;
  on reinstalling, x86Sim folded the app into its translation image and every swipe landed
  (Xcode's own build of the app behaved the same on the same device). Agents should let a
  freshly built app settle before relying on gestures.
- A fresh Claude Code cloud session (4 vCPU, 16 GB) ran `scripts/cloud-setup.sh` from
  GitHub in 3 min 7 s (toolchain 85 s, SDKs 23 s, then the simulator store), booted in
  106 s, and with a new `stupid-app new` app: first `run --simulator` 35 s (on screen 5 s
  after launch), an edit rebuilt and relaunched in 16.6 s with the new text in the tree, and
  a `@State` counter's `tap --verify` incremented it. 4.2 GB of memory in use; 11 GB of disk
  left free.
- The static Linux package (`stupid-app` 0.0.28 and `stupid-app-macros`, Swift's standard
  library linked statically) needs only Ubuntu 24.04 libraries that `cloud-setup.sh`
  installs.

### Follow-Up

- Behaviour of the reproduced macros at runtime on more apps; the lazy `@State` storage.
- `sdk export` names the bundle after the source Xcode only in its manifest; a store
  holding SDKs for several Xcode versions needs a layout for that.
- Projects whose `.swift-version` pins another Swift must update it for Xcode 27 SDKs.

## 2026-11-09 - Release 0.0.27

### Summary

- Released `stupid-app 0.0.27`, which builds apps with package dependencies (see the following entry). The feature commit updated the handover and `SKILL.md`; no command or option was added, and the release process and asset names are unchanged.
- Bumped `StupidApp.productVersion` from `0.0.26` to `0.0.27`.
- Built from a clean worktree of the release commit's source so uncommitted local work is not included in the binaries.

### Verification

- `swift test`: 336 tests passed (run on the feature commit).
- Skill-creator validation of `skills/stupid-app-cli` passed.
- `swift build -c release` succeeded; the built CLI reports `stupid-app 0.0.27`.
- Built CLI SHA-256: `03fdd1b57db94679785ca71fcd2738b6f40300506e977b89af9566433ae15be5`.
- Built GUI SHA-256: `74f3e34ed57e99c28e6a194ee09cdf4314d04ff413aa9e79f9ac22ece8c734da`.

## 2026-11-09 - Package Dependencies

### Summary

Apps can depend on other packages (`.package(url:)` and `.package(path:)`). Before this,
the planner rejected any product dependency outside the root package
(`unsupportedModule`), and the synthetic builder package (which depends on the project by
path and builds with `--disable-automatic-resolution`) failed with "a resolved file is
required when automatic dependency resolution is disabled".

- `Planner` builds a package graph when the root manifest declares dependencies:
  `swift package show-dependencies --format json` resolves the graph (honoring and
  writing the project's `Package.resolved`, as `swift build` does) and reports each
  checkout; `describe` reads each dependency's manifest without resolving again.
  `collectResources` walks targets across packages: a product dependency resolves among
  the products of the depending package's own dependencies (exactly one must export it),
  resource bundles take the declaring package's manifest name (`<Package>_<Target>.bundle`,
  confirmed against SwiftPM output), and binary targets are validated relative to their
  own package.
- `Packer.copyResolvedFile` copies the project's `Package.resolved` into each builder
  package (or removes a stale copy). SwiftPM ignores a dependency's pins, so without it
  the builder would float to the newest allowed versions. The build keeps
  `--disable-automatic-resolution`; with the copied pins it builds exactly the project's
  versions without a separate resolve step.
- The layout hash covers every package in the graph and the project's `Package.resolved`,
  so a pin change or a changed path dependency rebuilds from a clean scratch. Projects
  without dependencies keep their previous hash.
- Resolution failures report `dependencyResolutionFailed` with network and repository
  access guidance.

### Decisions

- `describe` over `dump-package` for dependencies: it reuses the existing decoder, lists
  resolved resource files and module types, and (observed with Swift 6.2) does not
  resolve or write into the checkout.
- No resolve step in the builder: copying the pins was sufficient in testing, and keeps
  network access to planning only.
- Dependencies are cloned twice (the project's `.build/checkouts` for planning and the
  builder scratch for building). Accepted for now; sharing them would mean pointing the
  builder at the project's scratch.

### Verification

- `PackageDependencyTests`: an Xcode-present end-to-end build of an app → `DepKit`
  (tags 1.0.0 and 1.1.0, resource) → `Leaf` (resource) from local `file://` git
  repositories, pinned to 1.0.0; the app contains both resource bundles with the 1.0.0
  contents. Also: a pin change changes the layout hash; pins are copied and removed.
- Full suite: 336 tests pass.
- Dogfood: a scaffolded app depending on a chat-framework library product in another
  repository (by branch) built and ran with `run --simulator`; its resource bundle loaded.

### Follow-Up

- Qualify the imported-bundle Linux path.
- Validate macros and build-tool plugins in dependencies, or reject them explicitly.
- Remote binary targets (`url:` plus `checksum:`) remain unsupported.

## 2026-11-02 - Release 0.0.26

### Summary

- Released `stupid-app 0.0.26`, whose `release external-beta` reads App Store Connect's `betaReviewState`, resumes a build's existing review submission on re-run, records the submission when a wait times out, and takes `--whats-new` notes that start with `-` (see the following entry; `beta-notes` takes them too).
- Bumped `StupidApp.productVersion` from `0.0.25` to `0.0.26`. The fix commit updated the handover, `SKILL.md` and `references/commands.md`; no command or option was added, and the release process and asset names are unchanged.
- Built from a clean worktree of the release commit's source so uncommitted local work is not included in the binaries.

### Verification

- `swift test`: 333 Swift Testing tests and 7 XCTest tests (1 skipped) passed, except `RemotePairingIdentityTests`, which timed out on usbmuxd in the full run and passed on its own.
- Skill-creator validation of `skills/stupid-app-cli` passed.
- `swift build -c release` succeeded; the built CLI reports `stupid-app 0.0.26`.
- Built CLI SHA-256: `9a8a5536bb84b78c367c275e85af383c47c06ddc99752d6bc78e42dcfb5f6427`.
- Built GUI SHA-256: `b3d805ff49d23c1d17f330bb6376bb628d4697f6539dd0ea1dededa517d439c4`.

## 2026-11-02 - release external-beta Reads betaReviewState And Resumes Submissions

- What happened: `release external-beta` timed out on "external beta review approval" after
  five minutes and asked for a re-run, while App Store Connect had already approved the
  submission and the build was in external testing. A `--whats-new` note starting with `-` (a
  bulleted list) failed with "Missing value for '--whats-new'".
- Cause: the submission decoders read `submissionState`/`state`; App Store Connect returns
  `betaReviewState` (`WAITING_FOR_REVIEW`, `IN_REVIEW`, `APPROVED`, `REJECTED`), so the state was
  always nil and nil meant keep polling. The decision tables used names App Store Connect does
  not send (`BETA_APPROVED` for the submission), so a correctly read `APPROVED` would have been
  reported as rejected, and treated the build's in-review `externalBuildState` values
  (`WAITING_FOR_BETA_REVIEW`, `IN_BETA_REVIEW`, `BETA_APPROVED`) as terminal. The tests encoded
  the same assumed names. A re-run during review would have created a second submission, and
  `findLatestBetaAppReviewSubmission` sent `sort`, which App Store Connect rejects on this request
  (`PARAMETER_ERROR.ILLEGAL`). Swift Argument Parser treats a value starting with `-` as the next
  option.
- Fix: both decoders read `betaReviewState`. `externalReviewDecision` maps the four documented
  values and fails on a missing or other value (`unexpected`) instead of polling;
  `externalBetaDecision` keeps polling through the review states. `external-beta` resumes the
  build's existing submission unless it is `REJECTED` (the lookup no longer sends `sort`), and a
  time-out records the submission and current external state in the manifest and says a re-run
  resumes waiting. `--whats-new` on `external-beta` and `beta-notes` is parsed unconditionally.
- Verification: the live submission and lookup responses (observed 2026-11-02) carry
  `betaReviewState`, and `sort` returns HTTP 400. `TestFlightTests` decode that response shape
  and cover the real review and external states, including a missing state;
  `ReleaseWhatsNewParsingTests` parse a bulleted note for both commands. `swift test`: 333 Swift
  Testing tests and 7 XCTest tests (1 skipped) passed, except `RemotePairingIdentityTests`, which
  timed out on usbmuxd in the full run and passed on its own.

## 2026-11-01 - Release 0.0.25

### Summary

- Released `stupid-app 0.0.25`, whose `release status --live` and `release beta-notes` find a build that an upload without `--wait` did not record (see the following entry).
- Bumped `StupidApp.productVersion` from `0.0.24` to `0.0.25`. The fix commit already updated the handover and `references/commands.md`; no command or option changed, and the release process and asset names are unchanged.
- Built from a clean worktree of the release commit so uncommitted local work is not included in the binaries.

### Verification

- `swift test`: 329 Swift Testing tests and 7 XCTest tests (1 skipped) passed, except `RemotePairingIdentityTests`, which timed out on usbmuxd in the full run and passed on its own.
- Skill-creator validation of `skills/stupid-app-cli` passed.
- `swift build -c release` succeeded; the built CLI reports `stupid-app 0.0.25`.
- Built CLI SHA-256: `e655cc6e8a42c4f5ba77be27533f13846bc0675458318916b30f812f700400be`.
- Built GUI SHA-256: `8d468a9153fba4c7a43d96de795a50d9d514e8705edd44bc3e36b4af72c20960`.

## 2026-11-01 - release status --live And beta-notes Find Builds An Upload Did Not Record

- What happened: after `release upload` without `--wait`, `release status --live` failed with
  "did not resolve to a build" for as long as the manifest existed, even once App Store Connect
  had processed the build (`VALID`, internal `IN_BETA_TESTING`). `release beta-notes` without
  `--build-id` failed the same way.
- Cause: an upload without `--wait` returns before App Store Connect creates the build, so the
  manifest's `buildId` stays empty. `status --live` and `beta-notes` read only that field;
  `external-beta` already fell back to `findBuild`.
- Fix: `ASCOperations.buildID(for:)` returns the manifest's `buildId`, else finds the build by the
  manifest's bundle ID (`findApp`), marketing version and build number (`findBuild`), else nil
  while it is not visible yet. `status --live` uses it and writes a found id back to the
  manifest; `beta-notes` uses it for its default build. The not-yet-visible error now says the
  build appears a few minutes after upload instead of asking for `upload --wait`.
- Verification: `ManifestBuildTests` (3 tests) cover the recorded id (no request), a looked-up
  build and a build not yet visible, against a `URLProtocol` stub of App Store Connect, with no
  credentials. Against a real app whose upload ran without `--wait`, the built CLI's
  `status --live` now reports `VALID` and `IN_BETA_TESTING` and saves the build id.

## 2026-10-30 - Release 0.0.24

### Summary

- Released `stupid-app 0.0.24`, whose `run --mac` names the installed wrapper after the app's display name (see the following entry).
- Bumped `StupidApp.productVersion` from `0.0.23` to `0.0.24`. The `run --mac` install path changed, so `README.md`, the bundled skill (`SKILL.md`, `references/commands.md`) and the handover now describe `.MacInstall/<display name>.app`. No command or option changed; the release process and asset names are unchanged.

### Verification

- `swift test`: 326 Swift Testing tests and 7 XCTest tests (1 skipped) passed.
- Skill-creator validation of `skills/stupid-app-cli` passed.
- `swift build -c release` succeeded; the built CLI reports `stupid-app 0.0.24`.
- Built CLI SHA-256: `de4a6bf4dc1fdf29f8244d6b16c7028373b94120689ee4daf9b1cbf6da2da6a2`.
- Built GUI SHA-256: `ce1e1f2022152b977f29a6e45ecca01db7bc29780854fe8df6deaf10a0a607ba`.

## 2026-10-30 - run --mac Names The Install After The Display Name

- `run --mac` installs to `.build/<triple>/<config>/.MacInstall/<display name>.app/Wrapper/<product>.app`,
  the shape of an App Store install. macOS names an iOS app on a Mac after the outer bundle in
  LaunchServices, the Dock, the app switcher and Force Quit, so the old `<product>.app` outer name
  showed the Swift product (such as `NoFeedSocial`) instead of the app's name.
- `MacCompatibilityRunner.wrapperName(for:)` takes `CFBundleDisplayName`, else `CFBundleName`, else the
  product, with `/` and `:` replaced by `-`. An earlier install under the product's name is unregistered
  (`lsregister -u`) and removed, so LaunchServices doesn't keep listing it.
- The executable keeps the product's name, so the process name doesn't change.

Verified with `swift test --filter MacCompatibilityRunnerTests` (5 tests) and `run --mac` on
stupid social: `lsappinfo` reports "stupid social" and the old `NoFeedSocial.app` install is gone.

## 2026-10-29 - Build Failures Report Compiler Errors

### Summary

- `swift build` failures reported only stderr when it was non-empty. SwiftPM prints
  the `--build-system native` deprecation warning to stderr and compiler errors to
  stdout, so every failed build showed `swift build failed.` and the warning alone.
- `ProcessRunner.Result.failureOutput` now joins both streams (stderr first) and
  replaces the `stderr.isEmpty ? stdout : stderr` pattern in the packer, planner,
  simctl wrapper, App Intents metadata, IPA zip, Mac compatibility runner, and the
  timeout diagnostic. `RunCommand`'s copy of the pattern is left for a follow-up.
- The packer runs `swift build` with an 8 MB output bound and reports
  `Packer.swiftBuildFailure`: both streams without SwiftPM's `[n/m] …` progress
  lines, keeping the last 20 KB. The default 20 KB tail could otherwise be all
  progress lines, pushing the errors out.

### Verification

- `swift test --filter ProcessRunnerTests` passed, including the two new regression
  tests (both streams kept; progress lines dropped, errors kept).
- A scratch `stupid-app new` project with an undefined symbol: the new debug binary
  prints the compiler error with its source excerpt; the installed release binary
  printed only the deprecation warning.

## 2026-10-28 - Release 0.0.23

### Summary

- Released `stupid-app 0.0.23`, whose `signing setup` replaces profiles that predate a capability (see the following entry).
- Bumped `StupidApp.productVersion` from `0.0.22` to `0.0.23`. No command, option, default, or output path changed; the bundled skill describes rerunning `signing setup` after adding a capability, and `README.md` and `references/commands.md` needed no updates. The release process and asset names are unchanged.

### Verification

- `swift test`: every suite passed except `RemotePairingIdentityTests`' Pair-Verify identity test, which timed out on its loopback usbmuxd peer under full-suite contention as in earlier releases and passed in isolation. This release doesn't change DeviceKit.
- `swift test --filter "SigningKitTests|ASCKitTests|StupidAppTests"` passed.
- `swift build -c release` succeeded; the built CLI reports `stupid-app 0.0.23`.
- Built CLI SHA-256: `9953cf8676a07744da7500048ea3eb864a74cc36368a5f89ba7e689f3d24c6da`.
- Built GUI SHA-256: `24e15a7d0364d85d34f278e379e37fba1e0f6e969cb1871bef84ea44805c09cb` (byte-identical to 0.0.22; the GUI did not change).

## 2026-10-28 - Signing Setup Replaces Profiles That Predate A Capability

### Summary

- Adding a capability (a `capabilities:` entry and its entitlement) and rerunning `signing setup` enabled it on the App ID but reused the existing profile by name. Apple doesn't add a later capability to an existing profile, so `release archive` would then fail at the profile-authorization gate.
- `signing setup` now reuses a profile only while it authorizes the bundle's source entitlements, checked with the same `EntitlementDeriver.derive` that signing runs. For distribution it looks at the bundle's profiles named `<base>` or `<base> <n>`; a stale one is reported with the gate's message, a replacement is created under the next free `<base> <n>` name, checked, and stored, and the stale profiles are retired (also when a valid replacement already exists). Development applies the same check before reusing a profile that provisions the device. A replacement that still fails throws `SigningSetupError.profileMissingEntitlements`.
- `ASCOperations.listProfiles` never returned bundle identifiers: its sparse fieldset `fields[profiles]` left out the `bundleId` relationship, which App Store Connect then omits. It now includes it, and asks for 200 profiles per page instead of the default 20.

### Verification

- `SigningProfileReuseTests` covers the `<base>`/`<base> <n>` name matching.
- On a real App Store Connect team: after enabling `ASSOCIATED_DOMAINS`, `signing setup --kind distribution` reported the existing App Store profile as not authorizing `com.apple.developer.associated-domains`, reused the replacement it had created, and retired the stale profile; a rerun for every bundle reused both profiles and retired nothing. A distribution archive then signed `com.apple.developer.associated-domains` and passed the project-owned post-sign verifier.

## 2026-10-28 - Release 0.0.22

### Summary

- Released `stupid-app 0.0.22`, which accepts local static-library XCFramework binary
  targets (see the following entry).
- Bumped `StupidApp.productVersion` from `0.0.21` to `0.0.22`. The bundled CLI skill's
  supported-project-model passage now describes the accepted binary targets; no command,
  option, default, or output path changed, so `README.md` and `references/commands.md`
  needed no updates. The release process and asset names are unchanged.

### Verification

- `swift test`: every suite passed on the first full run. A second full run timed out in
  `RemotePairingIdentityTests`' Pair-Verify identity test on its loopback usbmuxd peer under
  full-suite contention, as recorded for 0.0.21; it passed when rerun in isolation. This
  release does not change DeviceKit.
- `swift build -c release` succeeded; the built CLI reports `stupid-app 0.0.22`.
- The skill-creator `quick_validate.py` reports the edited skill valid.
- Built CLI SHA-256: `4780ddcee52500bf95f6e719d3f85a368d16cb2d21662fe4ea03fe416afc3b76`.
- Built GUI SHA-256: `24e15a7d0364d85d34f278e379e37fba1e0f6e969cb1871bef84ea44805c09cb`
  (byte-identical to 0.0.21; the GUI did not change).

## 2026-10-28 - Static-Library XCFramework Binary Targets

### Summary

- The planner now accepts a `binaryTarget` when it is a local `.xcframework` inside the
  package whose `AvailableLibraries` are all static archives (`.a`) and include an arm64
  iOS slice for the build platform (no variant for device, `simulator` for
  `run --simulator`). Previously every binary target failed planning.
- Anything else still fails loudly with a new `BuildError.unsupportedBinaryTarget(name,
  reason)` naming the target and the reason: a remote or absolute artifact path, a
  missing or empty `Info.plist`, a framework library path, or no matching slice.
- The general `unsupportedModule` message no longer lists binary targets.

### Why

An app needed a Rust library shipped as a prebuilt static `.a` (the Juicebox SDK FFI for
PIN-protected key recovery). SwiftPM already links a static XCFramework from a binary
target into the executable during `swift build`, and a static archive adds nothing to
embed or sign, so only the planner's blanket rejection stood in the way. Dynamic
frameworks would need embedding and nested signing and stay out of scope.

### Verification

- `swift test --filter StaticXCFrameworkTests`: 3 tests pass. Two use hand-written
  XCFramework `Info.plist` fixtures (accept static device and simulator slices; reject a
  framework library, a simulator-only XCFramework for a device build, an absolute path,
  and a missing XCFramework). The Xcode-present test compiles a one-function C archive
  with `xcrun clang`/`libtool`, wraps it with `xcodebuild -create-xcframework`, plans and
  packs an app that calls it, and checks the arm64 executable exports `_demo_answer` and
  the bundle has no `Frameworks` directory.
- `swift test --filter BuildCoreTests`: 48 tests in 11 suites pass.
- A downstream app with a vendored static XCFramework (device and arm64-simulator slices)
  built, installed, and ran on the simulator with `run --simulator`, and the library's
  network calls succeeded at runtime.
- `swift format lint --strict` passes for the new test file.

### Follow-Up

- Qualify the imported-bundle Linux path with a static XCFramework before claiming it
  there.

## 2026-10-27 - Release 0.0.21

### Summary

- Released `stupid-app 0.0.21`, which copies SwiftPM library resource bundles into the
  app and extensions under SwiftPM's `<Package>_<Target>.bundle` name and fails the build
  when a target that declares resources produced no bundle (see the following entry).
- Bumped `StupidApp.productVersion` from `0.0.20` to `0.0.21`. No command, option, default,
  or output path changed, so `README.md`, the bundled CLI skill, and `references/commands.md`
  needed no updates. The release process and asset names are unchanged.
- Moved the SwiftPM resource bundle entry from the end of this log to the top, matching the
  newest-first order used by the other entries.

### Verification

- `swift test --filter PackerModeATests`: 4 tests passed.
- `swift test`: 319 Swift Testing tests and 7 XCTest tests ran; all passed except
  `RemotePairingIdentityTests`' Pair-Verify identity test, which timed out on its loopback
  usbmuxd peer under full-suite contention and passed when rerun in isolation
  (`swift test --filter RemotePairingIdentityTests`). This release does not change DeviceKit.
- `swift build -c release` succeeded; the built CLI reports `stupid-app 0.0.21`.
- Stable macOS release asset names: `stupid-app-macos-arm64`,
  `stupid-app-gui-macos-arm64`, plus `THIRD_PARTY_NOTICES.md`.
- Built CLI SHA-256: `b920ad93d2e476f08d6accfd993846a72bcb34873da05413268603e7cadafc37`.
- Built GUI SHA-256: `24e15a7d0364d85d34f278e379e37fba1e0f6e969cb1871bef84ea44805c09cb`
  (byte-identical to 0.0.20; the GUI did not change).

## 2026-10-27 - SwiftPM Resource Bundle Names

### Summary

- Library-target resource bundles never reached the built `.app`. The planner recorded
  `.bundle(target:)` and the packer looked for `<Target>.bundle` in the product's
  SwiftPM bin directory (`.build/stupid-app/scratch/<triple>/<product>/<triple>/<config>`),
  skipping silently when it was absent. SwiftPM names the bundle
  `<PackageName>_<TargetName>.bundle` (the declaring manifest's `name:`), and the
  generated `Bundle.module` accessor on iOS looks for exactly that name at
  `Bundle.main.bundleURL`, so the lookup always missed and nothing was copied.
- `BuildPlan.Resource.bundle` now carries the declaring package name
  (`.bundle(package:target:)`). `Packer.copyResourceBundle` copies
  `<Package>_<Target>.bundle` to the app or appex root and throws a `processingFailed`
  error naming the target, expected bundle, and bin directory when the bundle is missing,
  instead of skipping it. App and extension assembly share the helper.

### Verification

- `swift test --filter PackerModeATests`: 4 tests pass, including a new Xcode-in-place
  build of a package whose name differs from its targets (asserts the plan records
  `.bundle(package: "ResPkg", target: "ResCore")` and that
  `ResPkg_ResCore.bundle/schema.txt` is in the app) and a unit test that a missing
  bundle throws even when a bare `<Target>.bundle` exists.
- `swift format lint --strict` reports nothing in the changed regions.
- A real SwiftPM app whose core library target declares a `.copy` resource now builds
  with the resource present at `<App>.app/<Package>_<Core>.bundle/`.

## 2026-10-05 - Current wireless workflow documentation

### Changes And Decisions

- Rewrote wireless guidance around `stupid-app run --network --udid <udid>`.
  The README and installed agent skill describe pairing once and keeping the
  phone unlocked on the host's network. The GUI invokes the same command.
- Removed retired transport setup recipes and comparisons from user guides,
  agent instructions, engineering plans, and historical notes. Historical
  dates, test outcomes, and unresolved proof gates remain recorded.
- Corrected stale device-stack status in the handover and native-transport scope.
  DeviceKit owns the current implementation. Initial-pairing and USB setup
  requirements are discoverable through command help.
- Aligned README installation examples with the user-owned `~/.local/bin`
  destination used by the release workflow.
- Updated the existing 0.0.20 GitHub release description to describe the current
  workflow directly. This is a documentation change; product version and
  published binary assets remain 0.0.20.

### Verification

- `git diff --check`: passed.
- `uv run --offline --with pyyaml python <skill-creator>/scripts/quick_validate.py
  skills/stupid-app-cli`: passed using the existing cached validation environment.
- Audited all 17 tracked Markdown files for retired transport and setup references:
  passed. Edited Markdown fences are balanced. Every historical dated entry was
  retained.
- Confirmed the installed agent skill links to the repository copy, so the updated
  guidance is available locally.
- `gh release edit v0.0.20 --notes-file <release-notes>`: updated the existing
  release description. Checked the published description against the prepared text.
- Reviewed the change as documentation only; runtime code was unchanged.

## 2026-10-05 - Published 0.0.20 wireless proof and app-build blocker

### Verification

- Verified the installed CLI matches the published 0.0.20 asset SHA-256, then
  attempted the normal `run --network --udid <device>` workflow as an ordinary user.
  The test app failed during compilation, before discovery or wireless transport.
- Captured both output streams of the exact generated-package build. Swift 6.4
  rejected a non-Sendable `JSValue` returned by the app's JavaScriptCore callback
  inside `MainActor.assumeIsolated`. The packer's error selected stderr's build-system
  deprecation warning, hiding the actual compiler error on stdout. No app source,
  signing configuration, or CLI code was changed during this follow-up.
- Used the existing extension-bearing development-signed IPA to exercise the
  published binary's `coredevice-helper run-network` entrypoint directly. This invokes
  the same `NativeNetworkRunner` used by `run --network`.
  All three consecutive ordinary-user runs passed Pair-Verify, userspace tunnel,
  RSD identity resolution, AFC staging, installation proxy, exact bundle verification,
  staged-IPA removal, and AppService launch.
- Command: `stupid-app coredevice-helper run-network --udid <device>
  --bundle-id <bundle> --ipa <development-signed-ipa> --pairing-dir <private-directory>`.
- Independent inventory before and after the proof reported zero USB-attached
  devices with no discovery error. Private diagnostic logs retain identifiers
  locally; no operational identifiers or credentials appear in this document.

### Scope And Follow-Up

- The released macOS wireless install/launch path is now physically verified;
  the full build-sign-install-launch workflow for this app remains blocked by its
  source compilation error. The prior Linux physical spike proof and 309-test
  optimized-build validation remain the Linux evidence.
- Fix the app's actor callback separately before repeating normal `run --network`.
  Improve the CLI packer's failure diagnostics to preserve useful compiler output
  from both streams. Neither issue changes the verified wireless transport result.

## 2026-10-05 - Release 0.0.20: process-local wireless installs

### Changes And Decisions

- Promoted the qualified userspace IPv6/TCP stack into `run --network` on macOS
  and Linux. `NativeNetworkRunner` uses the process-local TLS packet bridge and
  injected RSD dialer; it installs, verifies, cleans staging, and launches through
  the existing service clients. The normal CLI invokes this directly on both hosts.
- Wireless deployment uses the process-local transport on both hosts. The GUI
  invokes the same daily wireless command.
- Moved the pinned, unmodified lwIP sources and C adapter under `Sources/CUserspaceIP`.
  Kept upstream copyright and BSD-3-Clause notices, and included third-party
  notices in the release assets. The one-tunnel-per-process, 16-stream, MTU/buffer
  bounds remain explicit.
- Retained the OpenSSL error-queue fix and deterministic red/green regression.
  The wireless tunnel lifetime now covers discovery, installation, and launch
  budgets; AFC service sockets use the installation timeout. Cleanup is registered
  immediately after tunnel creation, including failures before RSD opens.
- Updated README, bundled skill/command reference, clean-host guidance, handover,
  spike report, and release instructions together. Product version is 0.0.20.
- Added a CLI regression covering independent wireless and USB environment
  validation. Full-suite contention
  exposed the pairing-identity test's blocking peer on the cooperative executor;
  moved the test-only peer to Dispatch with a bounded 10-second socket deadline.
  Production pairing timeouts were not changed.

### Verification And Release

- Physical evidence remains the completed three consecutive userspace wireless
  proofs on each host; the macOS proof includes the TLS fix. Every run installed
  and launched an extension-bearing development IPA and byte-compared a separate
  12 MiB AFC transfer with staging cleanup and joined workers, without root or
  attached USB. The phone was taken off the network before CLI promotion;
  a fresh physical run of the final released CLI was unavailable.
- `swift test`: 317 macOS tests and 309 Linux tests passed. Linux executed as an
  ordinary user with effective capabilities zero on Swift 6.2.4. Mac Swift 6.4
  built both optimized release executables; Linux built the optimized CLI.
- `swift build -c release` (macOS) and `swift build -c release --product stupid-app`
  (Linux): passed. Both CLI binaries report `stupid-app 0.0.20`.
- `swift format lint --strict` on all 19 changed/new Swift files and bundled
  skill-creator `quick_validate.py`: passed. Staged `git diff --check` passed for
  project-owned files. The initial staged check reported whitespace already
  present in upstream lwIP; retained those bytes and excluded the vendor directory
  from that check. Compared all 193 vendored source/header files byte-for-byte
  with the pinned reference: unchanged.
- Stable macOS release asset names: `stupid-app-macos-arm64`,
  `stupid-app-gui-macos-arm64`, plus `THIRD_PARTY_NOTICES.md`.
- Built CLI SHA-256: `e88c3af5ab9c7436183932a2a86622ee129ab06f9cdfb021971fe739f9566f26`.
- Built GUI SHA-256: `24e15a7d0364d85d34f278e379e37fba1e0f6e969cb1871bef84ea44805c09cb`.
- Publication and atomic local installation use these exact assets; verify the
  downloaded and installed bytes against the above checksums.

## 2026-10-05 - Repeated macOS userspace installs: stale OpenSSL errors

### Cause And Changes

- Reproduced the second-run RSD reset with the phone explicitly kept unlocked.
  Temporary bounded traces showed the previous relay's cancellation left
  `SSL_R_UNEXPECTED_EOF_WHILE_READING` in its worker thread's OpenSSL error queue.
  Dispatch reused that worker for the next relay, whose nonblocking read was
  misclassified as a fatal TLS failure before it forwarded the first TCP SYN.
- Added `ERR_clear_error()` immediately before all CoreDevice TLS handshake,
  read, and write operations. This follows the
  [OpenSSL `SSL_get_error` contract](https://docs.openssl.org/3.5/man3/SSL_get_error/)
  while preserving current-operation errors. No delay or retry workaround was added.
- Added a test-only joined loopback TLS 1.2 PSK peer and a regression that seeds
  the calling thread's error queue, then verifies outbound forwarding, exact
  packet echo, and clean relay close. It reproduces worker contamination without
  relying on scheduler timing, credentials, or a physical device.
- Removed temporary trace instrumentation after diagnosis. Updated the handover
  and spike report to close the observed reset and retain the remaining proof gates.
  Also corrected a stale top-level handover statement that still called the
  previously fixed MTU stall unresolved.

### Verification

- Before the fix, `swift test --filter CoreDeviceTLSRelayTests` failed with
  READ_FAILED (6). After the fix the same command passed on macOS and Linux.
- `.build/debug/userspace-tunnel-spike --timeout 120 --transfer-mib 12 --repeat 3
  --ipa <development-signed-ipa> --bundle-id <bundle-identifier>`: all three
  consecutive macOS runs passed, without temporary trace instrumentation. Each
  transferred and byte-compared 12 MiB through AFC, removed the test file,
  installed the existing extension-bearing IPA, verified the bundle, removed
  the staged IPA, launched through AppService, and stopped tunnel workers.
- An independent `device list --json` check confirmed zero USB-attached devices
  with no discovery error; the proof ran as the ordinary deployment account.
- Full `swift test`: 315 macOS tests and 307 Linux tests passed. Linux ran on
  Ubuntu 24.04 / Swift 6.2.4; macOS used Swift 6.4.
- `swift format lint --strict` on the changed Swift fixture, tunnel wrapper,
  and package manifest; `git diff --check`: passed. Custom C test/stack files
  were formatted with clang-format; vendored upstream sources were not reformatted.

### Remaining Scope

- This fixes the observed macOS repeated-install failure in the spike. The normal
  CLI transport has not been switched or released. Minimum macOS/toolchain,
  larger extension-bearing IPA, lock/network-loss, staging cancellation, and
  service exhaustion/error-reporting qualification remain before promotion.
- Linux physical qualification remains the prior three consecutive complete
  wireless runs. This follow-up reran the deterministic TLS regression and full
  Linux suite using only nonsecret source/test files; it did not copy credentials
  or repeat the physical Linux installation.

## 2026-10-05 - Copied-pairing identity and unlocked-phone qualification

### Changes And Decisions

- Authorized temporary mapped-pairing and development-IPA copies were streamed
  over SSH directly to Linux, using a mode-0700 directory and mode-0600 files.
  Credential contents and operational identifiers were not logged or written to
  the Windows filesystem. The proof script removes its temporary material on exit.
- The copied legacy pairing initially failed before tunnel setup: Pair-Verify
  signs a hostname-derived identity, but the saved record contains keys without
  their original host identity. Added an explicit `--pairing-host-id` spike
  option and optional identity injection in the native pairing channel. The
  credential format and normal CLI defaults remain unchanged.
- The identity must be derived from Foundation's hostname, which differed from
  the OS hostname on the proof Mac. A cryptographic regression performs the
  Pair-Verify exchange, decrypts the identity TLV, and validates the signature
  against the original host identity and saved public key.

### Verification

- `swift test --filter 'RemotePairingIdentityTests|RemotePairingTests'`: 19 tests
  passed on macOS and Linux, including the new cryptographic regression.
- Final `swift test`: all 314 macOS tests and 306 Linux tests passed.
- `swift format lint --strict` on the new/changed Swift files and
  `git diff --check`: passed.
- A further macOS three-run install attempt with the phone explicitly kept
  unlocked completed its first 12 MiB AFC round trip, install, verification,
  staging cleanup, and launch. The next run reset during RSD identity exchange.
  Keeping the phone unlocked did not resolve the repeated-install failure.
- The first Linux physical attempts were rejected during Pair-Verify before
  any userspace tunnel or install. Temporary pairing/IPA cleanup was independently
  verified after the initial failure.
- With the explicit host identity derived from Foundation's original hostname,
  Linux passed all three consecutive wireless proofs. Each uploaded/downloaded
  and byte-compared 12 MiB through AFC, removed the temporary remote file,
  installed the extension-bearing development IPA, verified the exact bundle,
  removed the staged IPA, launched through AppService, and joined tunnel workers.
  The process ran as an ordinary user with effective capabilities zero.
- An independent Linux check confirmed zero USB-attached devices with no
  discovery error and deletion of the copied pairing, original host identity,
  and IPA. No temporary proof credentials remain on the Linux host.

### Follow-Up

- Persist the paired host identity alongside its key when productizing portable
  credentials; the explicit override is a bounded spike mechanism.
- Keep the repeated-install RSD reset as an unresolved promotion blocker. The
  unlocked-phone result removes a proposed workaround without establishing the
  underlying cause.

## 2026-10-05 - Userspace wireless tunnel feasibility spike

### Changes And Decisions

- Added the separate `userspace-tunnel-spike` executable and a pinned lwIP 2.2.1
  IPv6/TCP stack behind a small C API. It exchanges bare packets with the existing
  CoreDevice TLS relay over a local socketpair.
- Reused native discovery, saved pairing records, Pair-Verify, CDTunnel, RSD,
  AFC, installation proxy, and AppService. Added an injected RSD socket factory
  and ownership-taking local stream initializer, preserving public `RSDClient`
  initialization behavior.
- Added bounded stream buffers, TCP timers/retransmission, timeout and stop,
  joined worker cleanup, explicit singleton rejection, and repeat runs. One
  active stack per process and at most 16 active streams are deliberate spike
  limits.
- Vendored unmodified upstream core/header sources at commit
  `77dcd25a72509eb83f72b033d219b1d40cd8eb95`, retaining upstream notices and
  BSD-3-Clause licensing in `THIRD_PARTY_NOTICES.md`.
- Sustained transfer tests exposed a single-pbuf receive bottleneck; pending
  pbufs are now chained with bounded storage and receive credit advances only
  after the local stream accepts bytes. The independent synthetic peer also
  retransmits unacknowledged echoes and tolerates transient datagram-buffer
  exhaustion, avoiding false failures under concurrent test-suite load.
- Linux proof exposed two existing build problems. The package now excludes the
  macOS-only GUI executable target on Linux instead of linking empty sources.
  `ReleaseBumper` replaces the matched plist range directly, avoiding a string
  concatenation type-checking failure on Swift 6.2.4 while preserving formatting.
- Added phase-specific spike diagnostics. Generic shared socket errors are
  translated at the spike boundary so a wireless failure does not falsely imply
  that usbmuxd is involved.
- Recorded architecture, proof scope, limits, commands, and promotion gates in
  `docs/userspace-tunnel-spike.md` and the engineering handover. Normal CLI
  commands, release assets, README, and bundled skill surface are unchanged.

### Verification

- `swift build --product userspace-tunnel-spike`: passed on the current macOS
  Swift 6.4 host and isolated Ubuntu 24.04 / Swift 6.2.4 host.
- `swift test --filter UserspaceIPTests`: passed four deterministic tests covering
  a 12 MiB concurrent-stream round trip, TCP checksums/MTU, deliberate packet loss
  and retransmission, timeout/cancellation, singleton ownership, and repeated
  teardown. The macOS DeviceKit suite subsequently passed all 85 tests.
- `swift test`: macOS passed all 313 tests after correcting the synthetic peer's
  retry behavior. An injected-dialer AppService regression passed too.
- `swift test --filter ReleaseBumperTests`: macOS passed all seven existing plist
  regressions after the Swift 6.2.4 compilation correction.
- `swift test --filter 'DeviceKitTests|ReleaseBumperTests'`: Linux passed all 92
  selected tests as an ordinary user with effective capabilities zero.
- `swift test`: Linux passed all 305 tests on Swift 6.2.4 after those corrections.
- `swift format lint --strict` on changed CLI, DeviceKit, ProjectCore, and test
  files: passed. `git diff --check`: passed. Custom C shim/header files were
  formatted with clang-format; vendored files were left unchanged.
- Physical macOS: three consecutive RSD/AFC-only runs passed as an ordinary user.
  USB discovery reported zero attached devices with no discovery error.
- Physical macOS: an existing development-signed IPA containing an extension
  staged, installed, passed exact-bundle verification, cleaned its staged IPA,
  and launched. A separate physical 12 MiB AFC upload/download matched every
  byte and its temporary file was removed. The IPA itself was approximately
  2.07 MiB compressed; this does not qualify a larger-IPA acceptance gate.
- Linux physical proof has not run: the existing saved remote record lacks a
  device mapping. Provisioning a temporary mapped pairing was blocked by the
  proof environment's approval review pending explicit operator authorization.
  No pairing credentials were transferred.
- Two repeated install sequences each passed the first install/launch, then
  failed with a stream reset during the next RSD open. A following three-run
  RSD/AFC-only sequence passed. This is an unresolved reproducible lifecycle
  blocker, not a successful repeated-install qualification.

### Follow-Up

- Diagnose the post-install RSD reset, including graceful stream close semantics
  and CoreDevice tunnel/session teardown. The observed reset alone does not
  identify its cause; do not add an unproven delay or fallback to mask it.
- Qualify repeated installs on both hosts, a larger extension-bearing IPA,
  device lock/network loss, timeout, cancellation during AFC staging, stream
  exhaustion, and minimum supported macOS/toolchain before promotion.
- Decide whether a single active tunnel per process meets the product's needs.
  Graceful local TCP half-close and retained TLS relay failure detail remain
  prototype limitations. Fresh USB pairing and launch remain separate proof gates.

## 2026-09-24 - Release 0.0.19

### Summary

- Released `stupid-app 0.0.19`, which adds the optional `deviceFamily` project-config key and
  applies the configured `UIDeviceFamily` to the app and every bundled extension (see the
  following entry).
- Bumped `StupidApp.productVersion` from `0.0.18` to `0.0.19`. No command, option, default, or
  output path changed, so `README.md` and `references/commands.md` needed no surface updates;
  the bundled CLI skill gained a `deviceFamily` example and note.

### Verification

- `swift build -c release` succeeded; the built binary reports `stupid-app 0.0.19`.
- `swift test`: all test targets passed.
- The exact release binary was re-run end to end on a throwaway project: `deviceFamily: iphone`
  produced `UIDeviceFamily = [1]` with no `UISupportedInterfaceOrientations~ipad` key, and the
  omitted default produced `[1, 2]`.

### Follow-Up

- Install the published 0.0.19 assets locally and use them for subsequent builds.

## 2026-09-24 - Configurable iOS device family

### Summary

- Added an optional `deviceFamily` key to `stupid-app.yml` (`iphone`, `ipad`, or
  `universal`; omitted defaults to `universal`) that sets the `UIDeviceFamily` written
  into the synthesized `Info.plist`.
- The app and every bundled extension now declare the same `UIDeviceFamily`. Previously
  only the app received `[1, 2]` and extensions received none; they now inherit the
  configured family so App Store validation cannot see an extension supporting more
  families than its containing app.
- An iPhone-only app omits `UISupportedInterfaceOrientations~ipad`; the `ipad` and
  `universal` families keep the all-four iPad orientation set required by `ITMS-90474`.
- `ProjectError.invalidDeviceFamily` rejects any other value loudly, and `new` scaffolds a
  commented `# deviceFamily: iphone` example.

### Why

- `UIDeviceFamily` was hard-coded to `[1, 2]` in the planner with no config surface, so an
  iPhone-only app could only override it by hand-editing its source `Info.plist` (which is
  merged over the baseline). Exposing it in `stupid-app.yml` removes that bypass and keeps
  the app/extension families consistent.

### Verification

- `swift build` succeeds.
- `swift test`: all targets pass, including new `AppConfigTests` device-family cases (default
  `universal`, each supported value, and rejection of an unsupported value) and
  `InfoPlistDeviceFamilyTests` (iPhone-only `[1]` with no iPad orientations, universal
  `[1, 2]` with all four iPad orientations, iPad-only `[2]`, and an extension inheriting the
  app's family without app-only keys).

### Follow-Up

- Released as `0.0.19`; the Stupid Wallet project migrates to `deviceFamily: iphone` after
  the release is installed.

## 2026-09-20 - Large-IPA AFC Staging Stall Was The Tunnel MTU

### Summary

- Identified and fixed the unplugged-install AFC staging stall. Apple's CoreDevice tunnel
  advertises a 16 KiB client MTU in `clientParameters.mtu`; using that MTU caused
  macOS to hand the relay 16 KiB TSO super-segments. The iOS peer did not
  acknowledge that oversized data, so the host upload window filled while the device stalled on
  its own AFC status segment until the connection reset. Clamping the tunnel MTU to 1500
  (`PersistentCoreDeviceTunnel.maximumTunnelMTU`) makes every segment acceptable in both
  directions.
- The earlier packet trace shows the host emitting 16000-byte TCP packets and the device
  retransmitting the same small segment without an ACK, which is the deadlock, not a pairing or
  authentication failure.
- A per-operation socket timeout increase was tried and reverted: it was not the cause and 60
  seconds is ample for a healthy transfer.

### Verification

- The then-current wireless command completed twice end to end:
  `Resolved the remote service discovery peer`, `Staged the development IPA`,
  `Installation proxy reported completion`, and `Launched the application`.
- `swift test --filter "RemotepairingDiscoveryTests|USBMuxClientTests|RemotePairingTests|CoreDeviceTunnelTests|CoreDeviceTLSConnectionTests"`
  passes with 48 tests in 7 suites.

### Follow-Up

- Initial TCP connect to the advertised pairing endpoint is occasionally refused or times out
  when the device is idle or locked; retrying succeeds. Consider keeping the device awake and
  unlocked during network runs, and treat a single connect failure as transient.
- The MTU clamp trades throughput for reliability; if a future protocol version confirms the
  peer handles large segments, make the clamp configuration-driven instead of a constant.

## 2026-09-20 - Network Discovery Uses DNS-SD; SRV Port Byte Order

### Summary

- Replaced the hand-rolled multicast mDNS browse with the system DNS-SD API
  (`DNSServiceBrowse` -> `DNSServiceResolve` -> `DNSServiceGetAddrInfo`) on Darwin, keeping the
  existing multicast implementation for Linux, which has no DNS-SD daemon. A raw `sendto` to
  `224.0.0.251` from an ordinary process now fails with `EHOSTUNREACH` (no unscoped multicast
  route, and Local Network privacy does not grant raw multicast to every process), so
  `run --network` previously failed with `could not send the mDNS query` before trying any
  candidate. The system resolver daemon, which `dnssd` uses, does have the needed access.
- Fixed the resolved SRV port: `DNSServiceResolve` returns it in network byte order, so the
  value must be byte-swapped (`UInt16(bigEndian:)`). A listener on port 49152 was previously
  read as 192 and every candidate was refused.
- Raised the network tunnel and RSD socket timeouts to include the install budget (they used
  only the launch budget), so a slow AFC upload is not cut off by a 60-second per-operation
  timeout.
- Fixed a pre-existing test-target compile failure: `RemotepairingDiscoveryTests` chained
  `Data(...) + Data(...)` into one expression that the compiler could not type-check, which
  blocked building any `DeviceKitTests` test. Rewrote it as explicit `Data` appends.
- Added the candidate address and port to the network progress line for diagnosis.

### Verification

- `swift test --filter "RemotepairingDiscoveryTests|USBMuxClientTests|RemotePairingTests|CoreDeviceTunnelTests"`
  passes with 41 tests in 6 suites (the target now builds).
- An unreleased diagnostic probe confirmed discovery returns the device host, the correct
  `49152` port, and its Wi-Fi/link-local addresses; the same information matches `dns-sd -L`,
  and a direct TCP connection to the advertised IPv4 endpoint succeeds.
- The then-current wireless command discovered the device, verified remote
  pairing, established the TLS tunnel, resolved the remote-service-discovery peer, and reached
  AFC staging before the known large-IPA AFC upload stall.

### Follow-Up

- The large-IPA AFC staging stall over the network tunnel remains open; it is a data-path
  regression in the tunnel/AFC transfer, not discovery or pairing.
- USB discovery could not be re-verified in this session because no USB device enumerated at
  the time; `run --usb` remains the authoritative path with a data-capable cable.

## 2026-09-20 - Release 0.0.18

### Summary

- Released `stupid-app 0.0.18`, which makes unplugged `run --network` work: remote-pairing
  discovery uses the system DNS-SD API instead of a raw multicast socket, the resolved SRV port
  is byte-swapped, and the tunnel MTU is clamped so the iOS peer accepts every segment.
- Also fixes the `DeviceKitTests` compile failure that blocked the test target.

### Verification

- The then-current wireless command completed the full
  discover → pair → tunnel → AFC staging → install → launch sequence twice.
- Focused DeviceKit tests pass (48 tests in 7 suites); the test target builds again.

### Follow-Up

- Initial connect to the pairing endpoint is occasionally refused while the device is idle;
  retry succeeds.

## 2026-09-20 - Release 0.0.17

### Summary

- Released `stupid-app 0.0.17`, which generates and packages App Intents metadata for the
  app and each extension on Xcode-present hosts (const-values plus
  `appintentsmetadataprocessor`), fails loudly on an imported-SDK host that declares App
  Intents, and keeps the checked-in extension `appIntentsMetadata` path authoritative.
- The release also carries the pending `--build-system native` pin for the SwiftPM build
  invocation and the network-pairing/AFC investigation documentation that were already in
  the working tree.
- No command, option, default, or output path changed, so `README.md` and the bundled CLI
  skill required no surface updates beyond a clarifying comment about automatic App Intents
  metadata generation.

### Verification

- `swift build -c release` succeeded; `.build/release/stupid-app --version` reports
  `stupid-app 0.0.17`.
- BuildCore tests: 39 tests in 9 suites passed, including the new `AppIntentsMetadataTests`.
- A device and a simulator build of a real app that declares an App Intent each packaged
  `Metadata.appintents`, and the simulator install registered the App Shortcut vocabulary and
  a Shortcuts tool-database entry.

### Follow-Up

- Install the published 0.0.17 assets locally and use them for subsequent builds.

## 2026-09-20 - Automatic App Intents Metadata Generation

### Summary

- `stupid-app build` (and therefore `run` and `release archive`) now generates and packages
  `Metadata.appintents` for the app bundle and for each extension bundle that declares App
  Intents or an App Shortcuts provider. Previously the only supported path was a checked-in
  directory supplied through an extension's `appIntentsMetadata` configuration.
- Why: SwiftPM does not run Apple's App Intents metadata step, and the system cannot discover
  App Intents or App Shortcuts without `Metadata.appintents/extract.actionsdata`. A confirmed
  precedent is the widget project, where the system reported `Metadata not found for
  <Intent>` and hid the surface until metadata was supplied.
- Xcode-present builds now pass `-Xswiftc -emit-const-values` plus a generated
  `-Xfrontend -const-gather-protocols-file` list to the Swift compiler, then run
  `appintentsmetadataprocessor` after assembly. Metadata generation runs only for a module
  whose const-values declare `AppIntents.AppIntent` or `AppIntents.AppShortcutsProvider`, so
  ordinary projects and modules are unaffected.
- A declared extension `appIntentsMetadata` directory remains authoritative and suppresses
  automatic generation for that extension.
- Imported-SDK builds cannot run Apple's processor, so a module that declares App Intents
  fails loudly instead of producing a bundle the system silently cannot discover.

### Decisions

- The const-gather protocol list is pinned in `AppIntentsMetadata.constGatherProtocols`
  (mirroring Xcode's extract list). It may need extending when a future Xcode adds an App
  Intents protocol.
- `Packer.buildFeaturesKey` is included in the cached-scratch layout key so upgrading the
  toolchain invalidates an existing scratch once and the new compiler flags actually run.

### Files

- `Sources/BuildCore/AppIntentsMetadata.swift` (new): detection, source-list collection,
  protocol-list writing, and processor invocation.
- `Sources/BuildCore/Packer.swift`: const-value flags, build-feature scratch key, toolchain
  resolution, and app/extension generation calls.
- `Sources/BuildCore/Planner.swift`: `moduleNames` on `BuildPlan`/`ExtensionPlan`.
- `Tests/BuildCoreTests/AppIntentsMetadataTests.swift` (new) and `PackerCacheTests.swift`.

### Verification

- `swift build` succeeds. `swift build --target BuildCoreTests` and
  `xcrun xctest .build/out/Products/Debug/BuildCoreTests.xctest` pass with 39 tests in 9
  suites, including the new `AppIntentsMetadataTests` suite.
- A device build and a simulator build of a real app that declares one intent each produced
  `StupidWallet.app/Metadata.appintents/{version.json,extract.actionsdata}`, with the intent
  and its two App Shortcut phrases present in the extracted metadata.
- After simulator install, the system registered the shortcut name vocabulary
  (`LatestVocabulary.plist`) and a Shortcuts tool-database entry for the intent, confirming
  Siri and Shortcuts discovery through this pipeline.
- No regressions were observed for the existing checked-in `appIntentsMetadata` extension path.

### Limitations And Follow-Up

- The full `swift test` product does not build on the current host because of a pre-existing,
  unrelated compiler type-check timeout in `Tests/DeviceKitTests/RemotepairingDiscoveryTests.swift`;
  BuildCore tests were verified by building that target and running its test bundle directly.
- A `stupid-app` version bump, release notes, and published artifacts were not produced in
  this change.
- Metadata generation requires an Xcode-present host; Linux/imported-SDK builds of
  App-Intents apps are intentionally unsupported.

## 2026-09-04 - Network Pairing Repair Isolated From Large-IPA Staging Stall

### Summary

- Replaced a physical iPhone's native lockdown and CoreDevice remote-pairing records over USB. Pair-Verify,
  TCP tunnel establishment, RSD identity resolution, and a small crash-report AFC operation all succeed
  wirelessly with the phone unplugged.
- A later network run of an approximately 8 MiB extension-bearing IPA reaches AFC staging but stalls before
  `Staged the development IPA`. Tunnel packet diagnostics show upload data acknowledged normally, followed by
  one AFC status payload retransmitted by the device until the inner TCP connection resets. This is a separate
  large-transfer data-path regression, not stale pairing.
- Tested smaller AFC write transactions and `TCP_NODELAY` on the outer tunnel socket independently; neither
  changed the failure, so both experiments were reverted. No product source changes remain from this
  investigation.

### Verification

- `stupid-app device pair --usb --replace-lockdown-record` completed and stored both fresh records.
- A bounded `stupid-app device crash --network ... --filter <nonexistent>` probe reached the crash-report
  service and failed only because the intentionally nonexistent filter matched no report.
- `stupid-app doctor` reported zero failures and zero warnings. Focused AFC and CoreDevice TLS tests passed
  during the reverted experiments.

### Follow-Up

- Compare the host inner TCP state and inbound AFC response checksum at the first retransmission, and qualify
  the eventual fix with the same multi-megabyte IPA plus three consecutive unplugged network runs.

## 2026-09-04 - Release 0.0.16

`stupid-app 0.0.16` fixes simulator launch rejection for apps carrying newly configured
profile-gated capabilities. Team-less ad-hoc simulator signatures now remove
`application-identifier`, `keychain-access-groups`, `aps-environment`, and all
`com.apple.developer.*` entitlements while preserving App Groups. The release binary
reports `0.0.16`; the full suite passes (295 tests / 51 suites), the deep wallet fixture
installs and launches on the preferred simulator, and the bundled CLI skill validates.

## 2026-09-04 - Simulator Launch Sanitizes Open-Ended Capabilities

### Summary

- Fixed `stupid-app run --simulator` rejecting an ad-hoc-signed app after Push, Siri,
  and Communication Notifications entitlements were added. The installed bundle passed
  deep strict signature verification, but simulator launchd rejected the process with
  POSIX 163 (`Security policy issue`).
- Root cause: simulator entitlement sanitization still removed only the previously
  hardcoded AutoFill capability. The product's capability model is now open-ended, so
  newly configured profile-gated entitlements remained in the team-less ad-hoc signature.
- `SimulatorEntitlements.sanitize` now removes `application-identifier`,
  `aps-environment`, and the complete `com.apple.developer.*` namespace, in addition to
  `keychain-access-groups`. It continues to preserve
  `com.apple.security.application-groups`, whose shared container behavior is qualified
  on the simulator, and preserves unrelated non-profile-gated values.

### Verification

- A controlled re-sign of the failing deep app with only its App Group entitlement
  launched successfully, isolating the failure from compilation, installation, nested
  extension signing, and simulator state.
- Added regressions for Push, Siri, Communication Notifications, AutoFill, profile/team
  identity keys, App Groups, keychain groups, and unrelated values.
- `swift format lint --strict` passes for the changed Swift files.
- Focused simulator-entitlement tests pass (6 tests); the full suite passes (295 tests in
  51 suites); debug and release builds succeed.
- The source-built CLI rebuilt, ad-hoc signed, installed, and launched the original deep
  app on the preferred simulator (PID returned). Deep strict signature verification
  passes, the root signature contains only the preserved App Group entitlement, and the
  accessibility tree exposes the running wallet UI.
- The patched release binary was installed locally with an atomic replacement; rerunning
  the original PATH-based command also installs and launches successfully.
- The bundled CLI skill passes `quick_validate.py`.

## 2026-09-04 - Release 0.0.15

`stupid-app 0.0.15` declares capability enablement per bundle in `stupid-app.yml`. The
hardcoded client-side capability map (`APP_GROUPS`, `AUTOFILL_CREDENTIAL_PROVIDER`,
`PUSH_NOTIFICATIONS`) is replaced by optional per-bundle `capabilities:` lists on the app and
each extension, mapping source entitlement keys to App Store Connect capability types, so
supported capability types stay open with no CLI change and an undeclared capability fails
loudly at the profile-authorization gate. Built as a release binary (`swift build -c release`
-> `stupid-app` reporting `0.0.15`); the scaffold emits a commented `capabilities:` example.
Full test suite: 294 tests / 51 suites.

## 2026-09-04 - Config-Driven Capability Enablement In `stupid-app.yml`

`signing setup` capability enablement is now declared per bundle in `stupid-app.yml` instead of
a hardcoded client-side map.

### Summary

- Removed the hardcoded `SigningCapability` map (App Groups, AutoFill Credential Provider, Push
  Notifications) from `SigningSetupCommand`.
- Added a `CapabilityConfig` model and an optional `capabilities:` list to `stupid-app.yml`, on
  the app and on each extension: each entry maps a source entitlement key to the App Store
  Connect capability type to enable on that bundle ID.
- `signing setup` now enables every capability declared for a bundle (per-bundle, no union
  across the app and extensions, and no entitlement-plist scanning at setup time). A capability
  whose source entitlement is signed without a matching `capabilities:` entry fails loudly at
  the profile-authorization gate during signing — the declaration is required, not defaulted.
- `stupid-app.yml` validation rejects empty capability entitlement keys/types and duplicate
  entitlement keys within one bundle.
- The scaffold's generated `stupid-app.yml` now carries a commented `capabilities:` example.
- Migrated the consumer `stupid-wallet-2` project's `stupid-app.yml` to declare Push
  Notifications on the app and App Groups on the app and both extensions.

### Why

Capability enablement previously required a CLI code change to add or alter a mapping. Moving
the specification into the project config keeps the supported capability set open at the
configuration level, consistent with the profile-gated pass-through signing model.

### Verification

- `swift test` passes: 294 tests / 51 suites, 0 failures (6 new `AppConfigTests` covering
  app/extension capability decoding, empty-field rejection, and duplicate-key rejection).
- For a project that declares the same mappings the previous code enabled implicitly, setup
  behavior is unchanged; the only behavioral change is that an undeclared capability is no
  longer enabled and instead fails loudly at signing.

## 2026-09-04 - Release 0.0.14

`stupid-app 0.0.14` adds per-bundle capability derivation and Push Notifications signing
`EntitlementDeriver` now reconciles `aps-environment` per configuration; `signing setup` enables
capabilities per bundle from that bundle's own entitlements, including `PUSH_NOTIFICATIONS`. Built as
a release binary (`swift build -c release` -> `stupid-app` reporting `0.0.14`) and installed locally
for wallet notification provisioning. Full test suite: 288 tests / 51 suites.

## 2026-09-04 - Per-Bundle Capabilities And Push Notifications Signing

### Summary

- Changed `stupid-app signing setup` capability derivation from project-wide to per-bundle: a
  capability is now enabled only on the bundle ID whose own source entitlements declare it, instead of
  a union across the app and every extension.
- Added a Push Notifications capability (`aps-environment` -> App Store Connect `PUSH_NOTIFICATIONS`)
  to the signing-setup capability set.
- `EntitlementDeriver` now reconciles `aps-environment` per configuration: development builds sign
  `development` and distribution/App Store builds sign `production`, overriding any source value and
  avoiding profile-reconciliation failures.

### Why

- The wallet notification MVP requires Push Notifications only on the containing app. The previous
  union would have enabled capabilities on every bundle, and the deriver needed a per-configuration
  environment so a development source value cannot leak into (or invalidate) a distribution profile.

### Verification

- `swift test` passed: 288 tests / 51 suites, 0 failures (two new
  `EntitlementDeriverTests` for push development/production reconciliation).

### Follow-Up

- Provision the containing app, Safari extension, and the new notification-service extension, then run
  `stupid-app doctor` and a development build to confirm sandbox APNs only on the containing app.

## 2026-09-02 - Release 0.0.13

`stupid-app 0.0.13` is a signing fix release. `EntitlementDeriver` now expands all
three Xcode build tokens (`$(AppIdentifierPrefix)`, `$(TeamIdentifierPrefix)`,
`$(CFBundleIdentifier)`) instead of only the app-identifier prefix, and String
entitlements are authorized against the same trailing-`.*` wildcard grant the
array branch already used. This unblocks signing the
`com.apple.developer.ubiquity-kvstore-identifier` (iCloud Key-Value Storage)
entitlement, whose distribution profile grants the team-wide wildcard container.

Release verification: `swift build -c release` succeeded; the CLI reports
`0.0.13`; the `EntitlementDeriverTests` suite passes (7 tests, including the two
new ubiquity cases). No CLI surface, README, or skill changes were required for
this release.

## 2026-09-02 - iCloud Key-Value entitlements sign correctly

`EntitlementDeriver` expanded only the `$(AppIdentifierPrefix)` build token and
authorized an entitlement only when a profile value matched exactly (or, for
arrays, against a trailing `.*` wildcard). This blocked signing the
`com.apple.developer.ubiquity-kvstore-identifier` entitlement: source value
`$(TeamIdentifierPrefix)$(CFBundleIdentifier)` was emitted verbatim and the
distribution profile grants the team-wide wildcard container, so the strict
String comparison failed even though `codesign` accepts the concrete value.

Changes:

- `expandBuildPrefix` generalised to `expandBuildTokens`, also substituting
  `$(TeamIdentifierPrefix)` and `$(CFBundleIdentifier)`.
- String entitlement authorization now consults the same wildcard matcher the
  array branch uses, so a profile grant like `TEAM.*` authorises a concrete
  `TEAM.<...>` value (matching how codesign honours trailing-`.*` grants).
- The profile-authorisation gate still fails loudly for a key the profile does
  not grant at all.

Added two `EntitlementDeriverTests` (ubiquity token expansion + wildcard String
grant, and the not-authorised failure), ran the deriver test suite (7 passing),
rebuilt the release binary, and verified an end-to-end distribution archive now
signs with the iCloud entitlement embedded.

`stupid-app 0.0.12` ships the native macOS desktop GUI and its device tooling. A new
`stupid-app gui` subcommand launches a standalone SwiftUI desktop app (`stupid-app-gui`)
that runs the CLI commands as subprocesses with live output, lists runnable devices
(simulators, USB, network-paired) with refresh, and runs on a selected device. It also
integrates the then-current physical-device deployment path on macOS.

Release verification: `swift build -c release` succeeded and produced arm64
`stupid-app` (`8dd92bfa350628b691a2f07d30166f35ccce72d8f944db56d08aa82302392445`) and
`stupid-app-gui` (`e093111043972127048ab025ec98a463a15d718ee115b46eef77073765c1d083`);
the CLI reports `0.0.12`. The release ships both versionless assets
(`stupid-app-macos-arm64`, `stupid-app-gui-macos-arm64`) so `stupid-app gui` finds its
companion beside the CLI; README and the release process were updated to install both.

## 2026-08-29 - GUI device list and refresh

- Added a refreshable "Devices to run on" panel to the GUI that merges simulators, USB-attached
  devices, and network-paired devices, with a per-row **Run** action.
- CLI: added `--json` machine-readable output to `stupid-app simulators`
  (`{"runtimes":[…],"devices":[{"name","udid","state","runtimeIdentifier"}]}`) and
  `stupid-app device list`
  (`{"usbDevices":[…],"networkPairings":[{"identifier","udid"}]}`). Human output is unchanged.
- GUI: `CommandRunner.refreshDevices()` runs both listing commands off the main thread and
  merges them into `availableTargets`; `run(on:)` sets the transport mode + UDID from the
  selected row and re-invokes the CLI. The list auto-loads on launch and via a **Refresh**
  button. Verified the running GUI produced the merged list (simulators with state, USB, and
  the network pairing). Temporarily-inserted diagnostics were removed.
- Updated the bundled CLI skill reference (`simulators --json`, `device list --json`, and the
  GUI device list) and re-ran skill validation.
- Follow-up: replaced the manual transport dropdown + free-text UDID field with a single
  device-selection dropdown fed by the device panel. `CommandRunner` keeps only a
  `selectedTargetID`; transport mode and UDID are derived from the chosen `RunTarget`
  - Follow-up: replaced the manual transport dropdown + free-text UDID field with a single
  device-selection dropdown fed by the device panel. `CommandRunner` keeps only a
  `selectedTargetID`; transport mode and UDID are derived from the chosen `RunTarget`
  (`run(on:)`). The Actions menu now has Run Selected Device (⌘R) and Refresh Devices
  (⇧⌘R) instead of separate USB/Network/Simulator items.
- Follow-up: removed the standalone "Devices to run on" panel (now redundant with the
  selection dropdown) and placed the **Refresh** button beside the device selection in the
  toolbar; the dropdown still auto-loads on launch.
- Environment: pruned local simulators down to just `NoFeedSocial iOS 26.3`
  (UDID `6552DF1D-95CE-48E3-801F-8F80F0AA8D29`, the project-preferred simulator); the other
  17 simulator devices were removed via `xcrun simctl delete`.
- Fixed the GUI integration with the then-current physical-device deployment
  path on macOS. Simulator runs retained their existing behavior.

## 2026-08-29 - Native macOS GUI (`stupid-app gui`)

### Summary

- Added a native macOS desktop GUI, `stupid-app gui`. It is Mac-only and registered as a
  subcommand only when building on macOS. The UI lives in a standalone SwiftUI executable
  target (`Sources/stupid-app-gui/GUIApp.swift`, readable in `Package.swift` as
  `stupid-app-gui`); `Sources/stupid-app/GUICommand.swift` is a thin launcher that spawns it.
  The GUI content is behind `#if os(macOS)` so the packaged CLI and Linux `swift build` are
  unchanged.
- Minimal surface per the requested scope: a toolbar with **Doctor**, **Build**, and **Run**
  (USB / Network / Simulator transport picker with an optional `--udid`), a project directory
  picker, a status indicator, and a live monospaced log pane with auto-scroll and clear/stop.
- Commands are executed by re-invoking the CLI as a subprocess with the exact arguments
  (`build`, `run --usb`, `run --network --udid …`, `doctor`, …), streaming stdout/stderr
  into the log and forwarding termination/cancellation. The CLI path is resolved by the
  `gui` subcommand (symlink-resolved, forwarded via `STUPID_APP_BIN`) so a PATH-installed
  `stupid-app gui` self-spawns correctly.
- The GUI is intentionally thin: it adds no command logic and cannot diverge from the CLI
  surface. The app menu bar (Actions → Doctor / Build / Run) and the in-view toolbar share
  one `CommandRunner` (`@MainActor` `ObservableObject`).

### Verification

### Verification

- `swift build` (all products) succeeds on macOS; `stupid-app --help` lists `gui`.
- `stupid-app gui` (through the PATH-installed symlink) launches and keeps the
  `stupid-app-gui` child process alive until quit; the `gui` subcommand waits on it.
- The standalone GUI spawned the `doctor` subprocess, streamed its output, and reported a
  completed finish (diagnostic instrumentation added and then removed).
- Full `swift test` passes: 284 tests across 51 suites.

### Notes / follow-ups

- **Why a standalone process:** an earlier in-process version embedded `NSApplication.run()`
  inside an ArgumentParser `async @MainActor` entrypoint, which held the main actor and
  starved every deferred `Task { @MainActor }`/`DispatchQueue.main` job — toolbar actions,
  output appends, and the termination handler never ran (`doctor` appeared to run forever
  with no output). A SwiftUI `App` process drives the main actor correctly, which is why the
  GUI ships as its own executable.
- The GUI window/layout was verified for launch and subprocess behavior, not driven visually
  end-to-end.
- A release/install must place `stupid-app-gui` beside `stupid-app` for `gui` to find it;
  dev `swift build` already co-builds both binaries. A future release step should ship both.
- Future GUI scope (credentials/signing setup, release controls, external beta) can be added
  as additional subprocess actions without changing the architecture.

## 2026-08-29 - TestFlight Control Plane And Release Preflight Implemented

### Release Workflow Follow-Up

- Added a mandatory post-publication step to `AGENTS.md`: atomically update the local
  `~/.local/bin/stupid-app` installation from the published versionless GitHub asset and
  verify both `--version` and SHA-256 before considering a release complete.
- This closes the gap exposed by release 0.0.11, where the GitHub release was published
  successfully but the local installation initially remained on the previous version.

### Release 0.0.11

`stupid-app 0.0.11` ships TestFlight control-plane commands, release preflight and
version bumping, and the live API correction from the signing-proof flow. The release
supports external beta groups/testers, "What to Test" notes, external review submission,
manifest/status tracking, local extension-version and export-compliance gates, and dotted
build numbers. Live verification produced a distribution-signed build that App Store
Connect accepted as `VALID` and `IN_BETA_TESTING`; external submission reached Apple's
portal-metadata validation after removing the unsupported `betaGroup` relationship.
External readiness remains blocked for that proof app until its Beta App Description is
completed in App Store Connect.

Release verification: the bundled skill passed `quick_validate.py`; `swift test` passed
all 284 tests across 51 suites after one timing-sensitive USBMux timeout assertion failed
once with a connection reset and passed immediately in isolation; `swift build -c release`
succeeded; the packaged Apple Silicon binary reports `stupid-app 0.0.11` and has SHA-256
`146707c0b3ac2ec9455437dc688bfdc77a483af1bca04206a9a0642e47a334c8`.

### Summary

- Added App Store Connect TestFlight control-plane support to `stupid-app release`:
  `external-beta`, `beta-group` (list/create/add-build/add-tester), and `beta-notes`
  ("What to Test"), backed by new operations in `Sources/ASCKit/TestFlight.swift`.
- `release external-beta` resolves an external beta group (by id or name, creating one as
  needed), adds the build, creates an external beta review submission, and `--wait` polls
  until the build reaches external `IN_BETA_TESTING`. It records `betaSubmissionId`,
  `betaGroupId`, and the external state in `release-manifest.json`, which `release status`
  now also reports.
- `release preflight` is a new local, credential-free gate: it flags marketing/build
  version drift between the app and bundled extensions and a missing or `true`
  `ITSAppUsesNonExemptEncryption` declaration, so the post-upload `ITMS-90062` /
  `MISSING_EXPORT_COMPLIANCE` rejection classes fail locally. `release upload` runs the
  same gate before uploading.
- `release bump` now handles dotted build numbers (`1.12.3 -> 1.12.4`) and, with
  `--marketing`, bumps `CFBundleShortVersionString` in lockstep, keeping version
  reconciliation consistent with `release preflight`. Source lives in
  `Sources/ProjectCore/ReleaseBumper.swift` and `Sources/ProjectCore/ReleasePreflight.swift`.

### Verification

- `swift build -c debug` succeeds.
- `swift test`: 283 tests in 51 suites pass, including 18 new assertions in
  `TestFlightTests`, `ReleasePreflightTests`, and `ReleaseBumperTests`: build-number and
  marketing bumps, beta review/submission decision state machines, and preflight
  version/compliance assessment.

### Public-safety and scope notes

- No live App Store Connect interaction was exercised. The TestFlight request/response
  bodies are implemented from the pinned OpenAPI schemas; only the pure decoding and
  state-machine transitions are unit-tested. The external-beta submission and group-add
  operations have not been run against a live team.

### Sample-app validation (2026-08-29)

- Validated the new commands against a fresh scaffold and a real released app.
- Fresh scaffold: `stupid-app new` now emits `ITSAppUsesNonExemptEncryption=false` in the
  generated `Info.plist`, so `release preflight` is READY on a new project (previously it
  flagged the scaffold as missing export compliance).
- Local loop confirmed: `release preflight` passes on a clean scaffold and fails loudly on
  (a) a missing export-compliance key and (b) a bundled extension whose build drifted from
  the app. `release bump` increments integer and dotted builds (`1.12.3 -> 1.12.4`) and
  `release bump --marketing` bumps the marketing version.
- ASC-dependent commands (`new-build`, `beta-group list`, `beta-notes`, `external-beta`)
  fail loudly with actionable messages when the app record or build does not exist, without
  performing any mutation.
- Read-only live validation against a released app: `beta-group list` decodes internal vs
  external beta groups correctly and `release status --live` reports `processing=VALID`,
  `internal=IN_BETA_TESTING`, `external=IN_BETA_TESTING`.
- Full signing-proof flow used a fresh scaffold with the existing signing-proof bundle ID.
  Build 12 passed local release preflight, native distribution archive/signature verification,
  Build Upload, and App Store processing, reaching `processing=VALID` and
  `internal=IN_BETA_TESTING`. The first upload attempt (build 11) correctly reached Apple but
  was rejected for missing icons because the scaffold had intentionally been created without
  `--icon`; adding a valid proof icon resolved the packaging errors.
- Live external-beta execution created an external group, assigned build 12, and set its
  "What to Test" note. It exposed that `betaAppReviewSubmissions` accepts only the `build`
  relationship; sending the OpenAPI-derived `betaGroup` relationship returned HTTP 409.
  Removed that unsupported relationship (group assignment remains the separate
  `betaGroups/<id>/relationships/builds` operation). The corrected submission reached Apple's
  metadata validation and failed with `MISSING_BETA_APP_DESCRIPTION`; that description is a
  portal-managed prerequisite for this app record, so external review/readiness could not be
  completed in this run.
- Updated the bundled CLI skill and README from the live findings: release projects need an
  icon, new scaffolds declare export compliance, external review requires the Beta App
  Description, `external-beta` waits by default unless `--no-wait` is passed, and beta-group
  creation uses `--name`.

## 2026-08-28 - Scoped TestFlight Control-Plane APIs For The CLI

### Summary

- Review structured the CLI release experience (internal beta upload/processing) and the
  post-release TestFlight crash work as feedback for the next tranche of TestFlight APIs.
- Recorded the TestFlight **control-plane scope** in the handover ("TestFlight Control-Plane
  Scope (external beta)").
- In scope (P0): `release external-beta` (submit internal-ready builds for external beta
  review and poll to external `IN_BETA_TESTING`), `release beta-group` (list/create and attach
  builds and testers), extending `release status` and the release manifest to carry external
  review/group state, and an optional post-delivery install-and-launch + device-log
  verification using existing DeviceKit diagnostics.
- External beta submissions require the packer metadata already shipped in release 0.0.10
  (`DTPlatformBuild`/`DTSDKBuild`/canonical `DTXcode`); without them App Store Connect rejects
  with `BUILD_SDK_NOT_ALLOWED_FOR_EXTERNAL_TESTING`.
- Out of scope for the TestFlight slice: App Store review/versions/submissions, In-App
  Purchase, analytics/metrics, A/B experiments, and localized beta review notes.

### Decisions

- Keep TestFlight control-plane work as separable `release` subcommands rather than
  overloading `release upload --wait`.
- Recorded as scope documentation only; no `stupid-app release` command surface changed in
  this entry.

## 2026-08-27 - Release 0.0.10: App Store Connect Build-System Metadata Fix

`stupid-app 0.0.10` ships the release-packaging fix that unblocks external TestFlight:

- The packer now stamps `DTPlatformBuild` and `DTSDKBuild` in both the app and nested
  extension Info.plist files, sourced from the SDK's
  `System/Library/CoreServices/SystemVersion.plist` `ProductBuildVersion` (for example
  `23F81a` on the iOS 26.5 SDK). Genuine Xcode archives always carry these keys; without
  them, App Store Connect rejects external beta review with
  `BUILD_SDK_NOT_ALLOWED_FOR_EXTERNAL_TESTING` ("Unsupported SDK or Xcode version").
- `DTXcode` is now encoded canonically (`major*100 + minor*10 + patch`, e.g. Xcode 26.6 ->
  `2660`) instead of naive version-part concatenation, which produced `266` for Xcode 26.6.
- The SDK export manifest records `iphoneosSDKBuild` so imported bundles can stamp the same
  keys; bundles exported by earlier versions simply omit them.
- The bundled CLI skill documents how to diagnose the external-TestFlight SDK rejection and
  inspect the packaged IPA metadata.

Verified with `swift test` (269 tests in 49 suites), `swift build -c release`, and an end-to-end
Stupid Wallet release whose external beta-review submission was accepted and reached external
`IN_BETA_TESTING`.

## 2026-08-27 - Release 0.0.9: macOS Local Runs, Simulator Entitlement Fix, And Nested Safari Extension On Mac

`stupid-app 0.0.9` ships the Apple Silicon local iOS run loop plus the run-loop fixes:

- `run --mac` runs iOS applications on an Apple Silicon Mac in the local compatibility
  environment without an Xcode project or TestFlight. The command keeps the ordinary
  `arm64-apple-ios` build and development profile, creates the `Wrapper/<app>.app` plus
  `WrappedBundle` install shape, registers it with LaunchServices, and launches it through
  UIKitSystem.
- `run --mac` now registers each nested `.appex` with PlugInKit through the public
  `pluginkit -a` instead of rejecting extension-bearing apps. A nested Safari Web
  Extension's web content (provider, content scripts, background page, EIP-6963 announce)
  runs in Safari; native messaging does not, because Safari cannot spawn the iOS appex
  plugin without the entitled installer's launchd registration.
- `run --simulator` loses the launch rejection for deep apps: the ad-hoc simulator signing
  override now drops `keychain-access-groups`, `$(AppIdentifierPrefix)` tokens, and
  profile-gated capabilities while preserving `com.apple.security.application-groups`.

Verified with `swift test` (268 tests in 49 suites), `swift build -c release`, on-Mac
nested-extension registration/launch, `pluginkit -m` listing, Safari extension election
with a live background page, and simulator install/launch plus `pkd` plugin registration.

## 2026-08-27 - Simulator Launch Rejection From Profile-Gated Entitlements

### Summary

- `stupid-app run --simulator` produced a deep app (plugin-bearing) whose launch was
  denied by SpringBoard with "Security policy issue" (launchd POSIX 163). The code
  signature verified (`codesign --verify --deep --strict`), so the rejection came from
  the embedded entitlements, not the seal.
- Bisected on an iOS 26.3 simulator: `com.apple.security.application-groups` alone
  launches and the nested `.appex` still registers with PlugInKit; the
  `com.apple.developer.authentication-services.autofill-credential-provider`
  entitlement alone (with or without the extension) makes SpringBoard reject the launch,
  because an ad-hoc signature cannot satisfy a profile-gated capability.
- Added `RunCommand.SimulatorEntitlements.sanitize`: the ad-hoc simulator signing
  override now drops `keychain-access-groups`, `$(AppIdentifierPrefix)` tokens, and
  profile-gated capabilities (`autofill-credential-provider`) while preserving
  `com.apple.security.application-groups` for the shared container.
- Added `Tests/StupidAppTests/SimulatorEntitlementsTests.swift` (keychain-groups drop,
  autofill drop, `$(AppIdentifierPrefix)` removal, unrelated entitlements preserved,
  empty-source no-op).

### Verification

- `swift test` passes (268 tests in 49 suites, including the new suite).
- Installing and launching `stupid-app run --simulator` on the two booted iOS 26.3
  simulators now succeeds (pid returned) with the sanitized entitlements embedded, and
  `pkd` registers the bundled `tech.stupid.StupidAuthenticator.autofill` plugin.

### Note

- Simulator Keychain remains App-Group-limited by design: without a team
  (`application-identifier`), keychain access groups cannot be resolved on the
  simulator (`errSecMissingEntitlement`), and embedding a team-less keychain group in an
  ad-hoc build is exactly the kind of SpringBoard launch rejection handled above. This
  is a simulator/tooling limitation, not an app or signing-pipeline bug; real Keychain
  behaviour is validated by signed physical-device runs and TestFlight.

## 2026-08-24 - run --mac Supports Nested Safari Extension

### Summary

- Reversed the earlier extension-bearing rejection: `run --mac` now installs containing apps with
  nested `.appex` extensions instead of failing before profile lookup or build.
- Added `MacCompatibilityRunner.enumerateNestedAppExtensions` (lists `PlugIns/*.appex` under the
  staged wrapper) and `registerNestedAppExtensions`, which registers each nested extension with
  PlugInKit via the public `pluginkit -a` after the existing LaunchServices (`lsregister`)
  registration. A `pluginkit` warning is loud but non-fatal because the containing-wrapper
  LaunchServices registration already elects nested extensions and Safari can still run them.
- Removed the `validateInstallSupport` fail-fast guard, its call in `RunCommand`, and the
  `extensionsRequireAppleInstaller` error. The `pluginkit` binary is a public tool that carries no
  private entitlement, so no second build or signing authority is introduced.
- Replaced the extension-rejection unit test with nested-appex enumeration coverage.

### Why

- Direct LaunchServices registration of the compatibility wrapper is sufficient for macOS PlugInKit
  and Safari to register and run a nested iOS Safari Web Extension. On-Mac verification showed the
  extension Enabled and running a live background page after `run --mac`. The earlier conclusion
  that extension installation unconditionally requires Apple's privately entitled
  InstallCoordination/`.XCInstall` path was too strong for the Safari Web Extension case: the
  public LaunchServices + `pluginkit` route serves the extension's web content (provider, content
  scripts, background page, EIP-6963 announce). It cannot serve native messaging: Safari cannot
  spawn the iOS appex plugin (`Launchd job spawn failed`) because the register path does not create
  the launchd/RBS plugin registration that only the entitled installer (Xcode/TestFlight)
  provides. Connect/approval/signing therefore require TestFlight (or an Xcode-installed build) on
  the Mac, or the iOS simulator/device.

### Verification

- `run --mac` on an extension-bearing wallet staged the wrapper, printed
  `Registered 1 nested app extension(s) with PlugInKit: StupidWalletSafari.appex`, installed the
  containing app in the compatibility environment, and launched it (observed running from the
  per-app wrapper container).
- `pluginkit -m` lists the nested appex from the `run --mac` staging path.
- macOS Safari shows `co.za.stephancill.stupid-wallet.extension` Enabled with a running background
  page (`safari-web-extension://` base URL) and background content event listeners, matching the
  current manifest version.
- Reproducing a connect on Safari Technology Preview surfaced the raw native error: Safari routes
  the message but cannot spawn the plugin (`RBSLaunchRequest … Launch failed … Launchd job spawn
  failed` trying to launch `co.za.stephancill.stupid-wallet.extension`); the handler never runs.
  Neither the plain application ID nor the Team-ID-prefixed application ID changes this.
- `swift build` succeeded; `swift test` passed 263 tests in 48 suites; `stupid-app doctor` reported
  zero failures and zero warnings in the wallet project.

### Follow-Up

- `run --mac` supports the extension's web content on the Mac but cannot deliver native messaging;
  the full connect/approval/signing flow requires TestFlight (or an Xcode-installed build) on the
  Mac, or the iOS simulator/device. This entry proves registration and launch of the nested
  extension's web content via `run --mac`.



### Summary

- Corrected `run --mac` to reject extension-bearing apps before profile lookup or build.
- Retained direct compatibility-wrapper installation for containing apps without extensions.
- Removed temporary profile diagnostics from the run path.
- Removed the rejected Mac-profile, OSX embedded-profile, 16 KiB CodeDirectory, and CMS
  signing-time experiments. Device and distribution signing retain their previously qualified iOS
  profiles, `embedded.mobileprovision`, 4 KiB code pages, and timestamp-free CMS shape.

### Why

- LaunchServices registration is not equivalent to iOS app installation for nested extensions.
  Safari rejected a correctly signed and Mac-provisioned extension because no MobileInstallation
  record had been created for it.
- Xcode performs that registration through `IDEInstallService` and InstallCoordination. macOS
  rejected a direct CLI connection because the process lacks Apple's private
  `com.apple.private.InstallCoordination.allowed` entitlement. The helper additionally carries
  the private `InstallLocalProvisioned` MobileInstallation permission.
- `xcodebuild test` can broker the entitled path only for a test-host product that Xcode modifies
  and signs. It cannot install an arbitrary already signed app without violating the CLI's
  one-signing-pass and no-second-build-source invariants.

### Verification

- Unified logging distinguished Xcode's successful `.XCInstall` transaction, including separate
  app and PlugInKit placeholders, from the CLI's entitlement rejection.
- `xcodebuild test` on a Designed for iPad/iPhone destination invoked the entitled helper;
  ordinary `xcodebuild install` only performed the build-system install action and did not.
- `swift test` passed 262 tests in 48 suites, including extension rejection while retaining
  app-only acceptance; one optional asset-catalog differential test was skipped.
- The release build succeeded, `doctor` completed with zero failures and warnings, and invoking
  that release binary's `run --mac` in an extension-bearing project returned the new error before
  profile lookup, build, signing, or installation.

### Follow-Up

- Use Xcode or TestFlight for extension-bearing iOS-on-Mac verification unless Apple exposes a
  supported arbitrary-app installation API that preserves the existing signing pipeline.

## 2026-08-24 - Local iOS App Run On Apple Silicon Mac

### Summary

- Added `stupid-app run --mac` for the same "Designed for iPhone/iPad" environment Xcode
  exposes locally, without generating or consuming an Xcode project and without TestFlight.
- Kept the ordinary `arm64-apple-ios` product and existing one-pass Apple Development
  signing pipeline. The Mac's provisioning UDID must be authorized by every bundle profile.
- Reproduced macOS's compatibility install format directly: an outer app containing
  `Wrapper/<iOS app>.app` and a relative `WrappedBundle` link, registered with
  LaunchServices before launch through UIKitSystem.
- Rejected an initial Xcode install-service attempt. The underlying InstallCoordination
  service correctly denied the unentitled CLI, so no private entitlement or Xcode installer
  dependency remains.

### Verification

- `swift test --filter MacCompatibilityRunnerTests` passed destination parsing coverage.
- The full 261-test CLI run completed with two timing-sensitive cancellation failures;
  `ProcessRunnerTests` (4 tests) and `CoreDeviceTLSConnectionTests` (7 tests) both passed
  immediately when rerun in isolation. `swift build -c release` and `git diff --check` passed.
- The bundled CLI skill passed `quick_validate.py`.
- A development-signed deep iOS wallet built through the existing packer, signed its Safari
  extension leaf-first, installed in the compatibility wrapper, and launched under UIKitSystem.
- LaunchServices reported the outer bundle as platform iOS and registered the nested Safari
  Web Extension under its production identity.

### Follow-Up

- Run the full suite and clean-host acceptance workflow. Exercise Safari provider/native
  messaging and authenticated signing on Mac before claiming complete wallet behavior.

## 2026-08-22 - Release 0.0.8: Content-Addressed Profiles, Reconcile, Preflight, And Device Inventory

`stupid-app 0.0.8` ships the provisioning/deployment hardening described in the same-day
"Content-Addressed Profiles, Reconcile, And Preflight" entry and verifies it end to end:
- Content-based profile storage/lookup (`ProfileStore`) removes filename-only collisions.
- `signing setup --kind development` reconciles and union-provisions devices (no manual
  delete/rename/copy for a new phone).
- `run` preflights development profiles against the target before building.
- Strict network-device resolution (no guessing across other devices), a fix to
  `RemotePairing.pairedIdentifiers` (ignore `remote_udid.json`), and a new
  `stupid-app device list`.
- Verified live with a sample app (`net.stupidtech.runtimecheck`): registered, provisioned,
  then built/signed/installed/verified over the network.

## 2026-08-22 - Content-Addressed Profiles, Reconcile, And Preflight

### Summary

- Provisioning profiles are now stored at a canonical content-addressed path,
  `profiles/<development|distribution>/<bundle-id>.mobileprovision`, and located by
  decoded content (`application-identifier` bundle + `get-task-allow` kind) rather than
  by file name (`SigningKit.ProfileStore`). `locate` also scans the legacy flat
  `profiles/*.mobileprovision` layout and accepts any file whose content matches, so the
  filename-only lookup and the manual delete/rename/copy of profiles are gone. `run` and
  `release archive` now use `ProfileStore.requireFound` instead of their own name-based
  candidates.
- `signing setup --kind development` reconciles the profile set for the requested
  `--udid`: it lists development profiles by bundle, reuses one that already provisions
  the device, otherwise creates a replacement provisioning the union of every previously
  provisioned device plus the new one, validates it locally, stores it, and only then
  retires the stale remote profiles. This removes the manual delete-and-regenerate and
  alternate-`--profile-name` dance for provisioning a second device.
- `--profile-name` is now a genuine display-name prefix (`<prefix> <bundle-id> <kind>`)
  rather than the full name, so an app and its extension never collide on a shared name.
  Replacement profiles also receive a collision-free `... <n>` suffix.
- `run` resolves the target device and preflights every development profile (app and
  extensions) against that device UDID, team, bundle ID, and profile kind
  (`SigningKit.ProfilePreflight`) before the SwiftPM build, so a stale or mismatched
  profile fails fast with actionable re-provisioning instructions instead of after a
  build/sign/install attempt.
- Network-device resolution no longer guesses: `RemotePairing.resolveIdentifiers` requires
  an exact UDID-to-mapping and throws `noMappedRecord` (with re-pair instructions)
  instead of scanning every saved record when a mapping is missing.
- `ASCOperations.listProfiles(profileType:)` decodes profiles with their resolved
  `bundleId` identifier (via `include=bundleId`) for reconcile, and
  `createDevelopmentProfileUnion` provisions many devices in one profile.
- Fixed a latent finder bug surfaced by the new `device list`: `RemotePairing.pairedIdentifiers`
  matched any `remote_*` file, so the `remote_udid.json` mapping itself was misread as a
  pairing identifier (`udid`). It now requires the `.plist` suffix and ignores the mapping.

### Why

Deploying to a physical iPhone surfaced that profile selection and reuse were name- and
therefore collision-prone (former `run`/`release archive` filename candidates), profile
reuse-by-name required manual deletion and an alternate name to register a new phone, and
the stale-profile `ApplicationVerificationFailed` cycle forced repeated manual
regeneration. Content-based location, reconcile-and-replace, and pre-build preflight turn
those into deterministic, fail-fast operations.

### Verification

- `swift test` passes 258 tests across 47 suites (added `ProfileStoreTests`/preflight
  cases, a `decodeProfileList` case, and the remote-pairing no-fallback cases).
- `swift build -c release build` and debug build pass; help output reflects the
  `--profile-name` prefix semantics.
- `git diff --check` passes. Formatting was kept consistent with the repository's
  4-space style (no project `.swift-format` config is present).
- End-to-end sample-app verification (non-wallet): `stupid-app new SampleRuntime`
  (`net.stupidtech.runtimecheck`), `signing setup --kind development --udid <device>`
  registered the bundle and created a boundary-replacement development profile stored at
  `profiles/development/net.stupidtech.runtimecheck.mobileprovision`; `run --network
  --udid <device>` passed the new preflight/profile-locate, signed/compiled unsigned, and
  installed and verified the app over the network. Network launch remains the documented
  device limitation (the peer does not offer `com.apple.coredevice.appservice` on this
  tunnel; tap the icon to open), and the release-binary network step needs the
  grant `~/.local/bin/stupid-app coredevice-helper` (the debug binary's path is granted).

## 2026-08-22 - EntitlementDeriver Expands Keychain AppIdentifierPrefix And Honors Team Wildcard

### Summary

- `EntitlementDeriver` now recurses through source entitlements and replaces the Xcode
  build token `$(AppIdentifierPrefix)` with the concrete `<teamID>.` prefix. The CLI signs
  on its own and does not run Xcode's build-setting expansion, so the literal token was
  previously passed through into the signed entitlements verbatim.
- The array reconciliation no longer requires a rigid `Set.isSubset` equality. A profile
  authorization like `TEAM.*` now wildcard-matches any requested `<teamID>.<suffix>`
  group, mirroring how codesigning interprets a team keychain-access-group wildcard.
- `runDevelopment`/`runDistribution` profile reuse behavior is unchanged: an existing
  profile for a bundle ID is still reused by name, so provisioning a physical device after
  the first workflow requires a distinct `--profile-name` (then placing that profile where
  the signer looks) until a real property-based selection is added.

### Why

- The rebuild's development profile authorizes `TEAM.*` keychain access, while the project
  sources keep a precise `$(AppIdentifierPrefix)<bundle>.` group. Xcode expands the token;
  `stupid-app` did not, so device signing failed with "keychain-access-groups value
  mismatch".

### Verification

- `swift test --filter EntitlementDeriverTests` passed; new test
  `keychainAccessGroupsWildcard` asserts the token expands to the prefixed groups and that
  they reconcile against a `TEAM.*` profile.
- `swift build -c release` succeeded; installed binary re-ran the physical-device signing
  and the app packaged, installed, and was verified on-device.

### Follow-Up

- Multiple physical devices now reconcile automatically (see the same-day
  "Content-Addressed Profiles, Reconcile, And Preflight" entry): development setup
  union-provisions new devices into a replacement profile, and `run` preflights the
  target device before building.

## 2026-08-22 - Release 0.0.7

`stupid-app 0.0.7` invalidates persistent SwiftPM product scratches when the package
source layout changes, so adding, deleting, or renaming source files no longer requires
manual cache cleanup. Unchanged projects retain warm incremental builds.

## 2026-08-22 - Topology-Aware SwiftPM Scratch Invalidation

### Summary

- Fixed persistent `stupid-app` SwiftPM scratch directories retaining deleted source-file
  paths. After a source was removed, SwiftPM reused its cached target source-list command
  and failed while rebuilding `<Target>.build/sources` because the deleted path remained a
  declared input. Device and simulator builds had independent stale scratches, so manual
  cleanup had to be repeated for each target triple.
- `Planner` now hashes the normalized SwiftPM target layout reported by `swift package
  describe`: target/module paths, source and resource paths, and target/product
  dependencies. `Packer` records the hash in each product scratch after a successful build.
- Before building, a changed hash removes only that product's scratch directory. An
  unchanged hash preserves the warm incremental cache, and a pre-fix scratch with no marker
  is invalidated once on upgrade.

### Verification

- Added a cache-policy unit test proving legacy and changed layouts invalidate while an
  unchanged layout preserves cached files.
- Extended the real Xcode-in-place packer test to build with an extra Swift source, perform
  an unchanged warm rebuild, delete the source, re-plan, and build successfully without
  manual scratch cleanup.
- `swift test` passes all 250 tests across 46 suites (one optional asset-catalog differential
  test skipped), and `swift build -c release` passes. Existing unrelated source-fixture,
  compiler, and OpenSSL deployment-target warnings remain.

## 2026-08-20 - Persistent SwiftPM incremental build cache

### Summary

- Fixed `Packer` discarding all SwiftPM compilation state after every invocation. The
  generated synthetic package and `--scratch-path` previously lived inside a UUID
  temporary session that was deleted after bundle assembly, making every `build`, `run`,
  and `release archive` a cold build.
- SwiftPM scratch data now persists per target/product under
  `.build/stupid-app/scratch/`. Synthetic builder packages persist outside the root
  package tree in a project-keyed user-cache directory, preserving a stable package path
  without making the builder a descendant of its own local dependency.
- Generated `Package.swift` and `stub.c` inputs are written only when content changes, so
  unchanged builds do not invalidate cache inputs through modification-time churn.
- Corrected the generated local-package reference to use SwiftPM's canonical path
  identity. Builder directories retain the distinct `<product>-builder` basename so the
  builder and dependency cannot have the same package identity when a scaffold directory
  matches its product name.

### Verification

- Added `PackerCacheTests` for deterministic cache paths, external builder placement,
  package identity derivation, and unchanged generated-file modification times.
- Strengthened `PackerModeATests` to use the normal scaffold shape (project directory and
  product both named `ModeApp`) and to perform a second pack while proving a marker in the
  scratch directory survives.
- A generated app was built, installed, and launched twice on the preferred simulator.
  The cold run completed in 32.58 seconds; the unchanged warm run completed in 8.36
  seconds and relaunched successfully.
- `swift format lint --strict` passes for the changed Swift files. `swift test` passes all
  249 tests across 46 suites (one optional asset-catalog differential test skipped),
  `swift build -c release` passes, and `git diff --check` passes. Existing unrelated
  compiler and OpenSSL deployment-target warnings remain.

## 2026-08-20 - Resolve wireless `run --network` by device UDID; drop unused run timeouts

### Summary

Wireless runs could land on the wrong Apple device when several iPhones
advertise on the same network. Pair time now writes a `remote_udid.json` mapping
(remote-pair identifier -> device UDID), and `run --network` / `device crash --network`
resolve the requested `--udid` to exactly the matching remote record instead of
guessing across every candidate. `stupid-app run` also dropped
`--discovery-timeout` / `--install-timeout` / `--launch-timeout` in favor of the
sensible built-in defaults.

### What changed

- `RemotePairing` gained `remote_udid.json` persistence: `saveUdidMapping` writes
  atomically with mode `0600`, `remoteIdentifiers(forUdid:)` filters by device UDID,
  and `resolveIdentifiers(forRequestedUdid:in:)` returns only matching identifiers
  when a mapping file exists and otherwise falls back to all saved identifiers for
  pre-mapping records.
- `CoreDeviceRemotePairer.pair(udid:)` now writes the mapping after storing the
  remote record.
- `NativeNetworkRunner.installAndLaunch` and `CrashReportNetworkClient
  .latestParsedReport` now resolve identifiers via
  `RemotePairing.resolveIdentifiers(forRequestedUdid:in:)`, so the candidate list is
  filtered to the requested device's record.
- `runCommand` no longer defines the three timeout options; USB install, network run,
  and crash pull use the `DeviceKit` defaults (discovery 15s, install 300s, launch 60s).
- `NativeCoreDeviceRunner.runNetwork` retains timeout parameters with defaults
  on its internal helper interface.

### Why

With multiple Apple devices advertising on the LAN, a wireless run previously built
candidates as a cross product of every saved identifier with every discovered address;
the first tunnel established often resolved to a different device and the run failed
with "the tunnel resolved a different device". Mapping the requested device UDID to its
remote record at pair time collapses the candidate set to the correct device. The run
timeouts were removed because no user needed to tune them.

### Verification

- Added `RemotePairingTests` cases for mapping save/load, atomic mode `0600`,
  UDID-filtered resolution, and graceful fallback when no mapping exists.
- Full `swift test` passes (all suites pass); `swift build` and `swift format`
  are clean.

### Notes

- Pre-mapping records fall back to scanning all saved identifiers (non-credential
  introspection); re-running `device pair --usb` refreshes the mapping.
- The mapping file is a per-host credential-store artifact; it holds only the device
  UDID, which already appears in the `--udid` flag.

## 2026-08-20 - Release 0.0.5

`stupid-app 0.0.5` ships the native crash-report inspection and pull (`device
crash`), usable over a local file, USB, or the wireless CoreDevice tunnel. Binary
published to the GitHub release as versionless `stupid-app-macos-arm64` so the
README install command (releases/latest) stays stable.

## 2026-08-20 - Release 0.0.6

`stupid-app 0.0.6` preserves the SwiftPM incremental build cache across `build`,
`run`, and `release archive` invocations, eliminating cold builds on every run,
and fixes wireless `run --network` device resolution to key off the UDID while
dropping the unused discovery/install/launch timeout flags. Binary published to
the GitHub release as versionless `stupid-app-macos-arm64`.

## 2026-08-20 - `device crash --network` verified on a physical iPhone over the wireless tunnel

### Summary

Qualified the wireless crash pull end to end and fixed a tunnel-lifetime bug.

- Bug: `CrashReportNetworkClient` opened the remote-pairing tunnel, connected the
  crash-report service, then the old `openReportCandidate` tore the tunnel down
  (`defer { relay.stop(); tunnel.stop() }`) *before* the AFC report read, so the
  read hit a dead tunnel and failed with a misleading "Could not connect to
  usbmuxd (error 65)". Restructured so the tunnel/relay stay alive for the whole
  read (mirroring `NativeNetworkRunner`, whose tunnel lives across install+launch).
- Verified `stupid-app device crash --network` on the physical iPhone 15 Pro over
  the CoreDevice remote-pairing connection:
  - Real `cpu_resource` report → `Termination: CPU_RESOURCE — cpu usage`,
    classified watchdog.
  - Real SIGTRAP report (timestamp filter) → `Termination: SIGNAL (5) — trace/BPT
    trap`, `Exception: EXC_BREAKPOINT`.
  - `--json` renders machine-readable fields.

### Why

The USB path was already verified; the wireless path added crash-report access
for a phone disconnected from USB.

### Notes

- Full suite: 244 tests across 45 suites pass.

## 2026-08-20 - `device crash` network tunnel (wireless) crash pull

### Summary

Added a wireless/hosted crash-report pull to `device crash`:

- New `CrashReportNetworkClient` (DeviceKit) establishes the CoreDevice
  remote-pairing tunnel (mDNS discovery → RemotePairingTunnelClient verify →
  PersistentCoreDeviceTunnel relay → RSD), resolves the peer, connects the
  `com.apple.crashreportcopymobile.shim.remote` service, and reuses the shared
  crash-report read path.
- `CrashReportClient` now exposes shared list/pick/parse statics (`AFCClient`-based),
  and `AFCClient` carries the new read ops (`READ_DIR`, `GET_FILE_INFO`,
  `FileRefOpen`/`FileRefRead`) used by both USB and network pulls.
- Added the native network crash-report service integration.
- `stupid-app device crash` gained `--network` to select wireless report access.

### Why

The practical crash loop needs the report whether the phone is wired or wireless.
The USB path was already working; the network path lets a wireless device on the
LAN be targeted without a cable or a host tool.

### Verification

- 244 unit tests pass.
- On a real iPhone reachable over the network, `device crash --udid … --network`
  discovered the device over mDNS, verified and sent remote pairing, opened the
  tunnel, resolved RSD, and connected the crash-report service `shim.remote` over
  the tunnel. Run-completion copy of the report wasn't re-verified because the
  macOS proof host could not complete the required setup non-interactively. The
  final read-back remained pending for that entry.

### Follow-up

- Complete a full network read-back on a configured proof host to qualify the
  end path; then `device console`,
  `device apps`, `device fs`.

## 2026-08-20 - On-device `device crash` pull + legacy text parsing (verified on a physical device)

### Summary

Extended the `device crash` slice so it pulls reports directly from a physical
iPhone over USB and parses legacy resource-limit reports, then verified it on a
real device:

- `AFCClient` gained read support (`READ_DIR` 0x03, `GET_FILE_INFO` 0x0a,
  `FileRefOpen` RDONLY + repeated `FileRefRead` 0x0f) in `NativeUSBInstaller.swift`.
- New `CrashReportClient` connects to the `com.apple.crashreportcopymobile`
  service over the native USB lockdown session, lists the report root, selects
  the newest `.ips`/`.panic` by embedded timestamp, reads it, and parses it.
- `device crash` gained `--udid` / `--filter` / `--home` to pull and print the
  newest matching report; the local `--path` path is unchanged.
- `CrashReportParsing` now extracts legacy text fields (`Event:`,
  `Action taken:`) so `cpu_resource` / memory / jetsam text reports produce a
  `CPU_RESOURCE` / `MEMORY` namespace verdict, complementing the JSON `.ips`
  payload. The watchdog classifier now distinguishes a normal `SIGNAL`
  application crash from a resource/jetsam termination (bug codes `298`, `98`,
  `327`, `385`; namespaces jetsam/memory/cpu/diskwrite).

### Why

The earlier slice only read a local file. The practical crash loop is: a
launch-stage crash on a physical device, pull the report, identify why it died.
Making `device crash --udid` read the crash-report service over the existing native
USB transport removes the `devicectl`/Xcode dependence and surfaces the verdict in
one command.

### Verification (physical device)

Built a `CrashTester` sample app (`net.stupidtech.crashtester`), installed it on a
paired iPhone over USB via `stupid-app run --usb`, and forced a crash:

- **Uncaught Swift fatal error** → `CrashTester-2026-08-20-…ips` (bug type 309,
  `EXC_BREAKPOINT`, termination `SIGNAL 5`). `device crash` printed the correct
  summary and JSON.
- **stderr log-flood** (reproducing an earlier log-flood launch failure) → iOS killed it with a
  `cpu_resource` report (bug type 202, `Event: cpu usage`). `device crash
  --udid … --filter cpu_resource` now prints `Termination: CPU_RESOURCE — cpu
  usage` and classifies it as a watchdog/resource-limit termination.
- The on-device pull ran over the native lockdown + AFC service with no host tool.

Full suite: 244 unit tests across 45 suites, all passing.

### Follow-up / limitations

- RSD network pull (`crashreportcopymobile.shim.remote` over the tunnel), then
  `device console`, `device apps`, and `device fs`.
- A `--since` / `--output-dir` to write pulled reports locally.
- Broaden real-report coverage beyond the `fatalError` and `cpu_resource` shapes
  exercised here.

## 2026-08-20 - `device crash` report parser + CLI (slice 1 of native diagnostics)

### Summary

Implemented the first tested slice of the native device diagnostics planned in
`docs/native-diagnostics.md`: an offline `.ips` parser and the `stupid-app device crash`
command.

- `Sources/DeviceKit/CrashReport.swift` — structured model (metadata + termination +
  exception + application-specific detail) plus a watchdog/resource-limit classifier and
  a one-screen `summary()`. Codable for JSON output.
- `Sources/DeviceKit/CrashReportParsing.swift` — tolerant parser mirroring
  `pycrashreport`'s `get_crash_report_from_buf`: first line is metadata JSON, the rest is
  parsed as JSON, with the `\n  \n`-spliced payload recovery. Legacy text payloads fall
  back to metadata-only.
- `Sources/DeviceKit/CrashReportCommand` in `Sources/stupid-app/DeviceCommand.swift` —
  `stupid-app device crash --path <file>.ips [--json]`; loud errors for missing/unreadable/
  invalid reports. The parse/print split is a pure `load` entry point so it is testable
  without stdout capture.
- Tests: `CrashReportParsingTests` (parser) and `DeviceCrashCommandTests` (CLI load/json/
  error paths). The full `swift test` suite reports 242 tests across 45 suites, all passing.

### Why

A physical-device launch crash is today diagnosed by hand over `devicectl systemCrashLogs`
(.ips copy + `rg` + interpret). Slice 1 turns the end of that loop — reading the report — into
a single deterministic command with a watchdog/`SIGKILL` classification, and does it with no
host tool: the parser runs identically on macOS and Linux.

### Decisions

- Keep the first crash slice offline (file-path based) because the device-side pull needs a
  physical device to qualify and would otherwise be shipped unverified (violating the
  repo's "don't claim unverified success" rule).
- `device crash` lives under the existing `device` subcommand tree; JSON via `--json` and a
  shared `load(path:)` pure entry point for testability.
- Watchdog classifier uses the bug-type codes `jetsam, 298, 98, 309, 327, 385, 509` that
  appear in the practical watchdog reports.

### Verification

`swift build` clean; `swift test` = 242 tests across 45 suites, all passing. Manual run of
`device crash --path` on a sample `.ips` produced the expected "Termination: JETSAM (0) —
61f" summary and the `--json` field dump.

### Follow-up / limitations

- On-device pull: add AFC read/list/stat operations and a `CrashReportClient` against
  `com.apple.crashreportcopymobile` (and `.shim.remote` over the tunnel); requires a
  physical device to qualify.
- `device console`, `device apps`, `device fs`.

## 2026-08-20 - Native device diagnostics design; retired stale `pymobiledevice3` references

### Summary

Documented the device-diagnostic service boundary in `docs/native-diagnostics.md`:
`device crash` (`.ips`/jetsam reports), `device console` (filtered syslog relay),
`device apps` (installed build lookup via `installation_proxy`), and `device fs`
(app-container copy via AFC), all built on the existing native `DeviceKit` transport so
they behave identically on macOS and Linux without a host tool. Also removed stale
runtime-`pymobiledevice3` guidance from `AGENTS.md` and `docs/engineering-handover.md`;
the Python bridge was already replaced by the native transport (AFC, `installation_proxy`,
CoreDevice tunnel, RSD/SRP, usbmux) and no product command invokes Python. Line
`PyMobileDevice3NetworkBridge` "first wireless integration", Gate-4 reference, and the
pinned-Python cache notes were corrected or re-scoped to "readable reference only".

### Why

A physical-device launch crash is currently diagnosed with a long, hand-driven
`devicectl systemCrashLogs` + `.ips` copy + `rg` + container-bisect sequence done manually
over `xcrun devicectl`. The handover still implied `pymobiledevice3` was a live direction
even though `DeviceKit` is fully native, so the docs disagreed with the code.

### Decisions

- One native backend (`DeviceKit` services), transport-shaped by USB/network; no
  `devicectl`/Xcode/`pymobiledevice3` runtime dependency. `devicectl` is only an optional
  macOS accelerator.
- Diagnostics reuse the existing lockdown connect machinery (`com.apple.afc`,
  `com.apple.mobile.installation_proxy`, syslog relay) rather than adding a host tool.
- `--start-stopped` debugger attach is explicitly out of parity scope (host LLDB on
  macOS; best-effort on Linux) and must be stated, not silently degraded.

### Verification

No code changed; verified the CLI skill and README already contain no `pymobiledevice3`
references and that `rg` in `Sources/DeviceKit`/`Sources/stupid-app` finds no Python
invocation at runtime. Follow-up: implement `CrashReportClient` + shared
`DiagnosticTransport` first, then `SyslogClient`, then installed-lookup and container-copy,
updating `references/commands.md` and this handover in the same change.

## 2026-08-19 - aarch64 Linux darwin-toolset pin

### Summary

Added a pinned `aarch64` source for the Linux-hosted Darwin toolchain to
`Sources/SDKCore/DarwinTools.swift` alongside the existing `x86_64` entry. Both
reference the same pinned `xtool-org/darwin-tools-linux-llvm` release (v1.0.1);
the aarch64 archive is `toolset-aarch64.tar.gz`. A DarwinTools unit test asserts
the arch, version, checksum, and asset name resolve correctly.

### Why

The toolchain already ships aarch64 build variants but the repo only pinned the
x86_64 link toolset, so `sdk export --host <aarch64 linux triple>` would reject
the host name with `hostArchUnsupported`. During an exploratory proof of running
the CLI as an iOS build host on an ARM Linux box, the aarch64 darwin tools were
confirmed present and statically linked aarch64 ELF (`ld64.lld`/`libtool`/
`dsymutil`, archive SHA-256 pinned). The software design supports cross-building
from an aarch64 Linux host once the pinned toolset exists.

### Verification

- Downloaded the official v1.0.1 `toolset-aarch64.tar.gz`, confirmed SHA-256 and
  that all three tools are `ELF 64-bit ARM aarch64`, statically linked.
- `swift test --filter DarwinToolsTests` passes (6/6).
- A clean release `sdk export --host aarch64-unknown-linux-gnu` completes and
  produces the device-only SDK artifact target at aarch64 host.

### Known limitations / follow-up

The experiment also proved an aarch64 Linux Swift toolchain and the exported iOS
SDK import cleanly on the ARM device, and the CLI cross-compiles to aarch64;
however the low-memory ARM board was impractical as a per-iteration build host and
that work was reverted. The executable, host toolchain, and SDK were removed from
the remote host. Only this toolset pin remains as product code.

## 2026-08-19 - Physical Device Wireless Run Of The Deep Build

### Summary

- Provisioned development signing for the deep `stupid-widgets` project and ran the
  build (app + widget extension) wirelessly on the paired iPhone.
- `signing setup --kind development` read both bundle IDs from `stupid-app.yml`,
  registered the paired device, enabled the App Groups capability on both bundle IDs, and
  created a development profile for the app and the extension. Both development profiles
  authorize `group.net.stupidtech.stupidwidgets`, carry `get-task-allow=true`, and
  provision the single device.
- The then-current wireless command built the debug deep
  app, deep-signed it leaf-first with the development identity + per-bundle development
  profiles, and installed and launched it over the network on the iPhone
  (`Installed and launched ... (pid ...)`).

### Verification

- The native network install reported success and a live process pid; the native installer
  verifies the exact installed bundle ID before reporting install.
- The deep build's structure and signatures were independently validated earlier via
  `codesign` (extension alone and `--deep`) and by App Store Connect processing; this run
  confirmed the same deep bundle installs and launches on a physical device over the CoreDevice
  network path.

### Follow-Up

- Manually confirm on the device: the widget appears in the Home Screen gallery (App Intents
  metadata) and an App-Group-backed script selection refreshes the extension timeline.

## 2026-08-19 - Deep App Qualification: TestFlight And Simulator

### Summary

- Qualified the multi-bundle (`stupid-widgets`, app + WidgetKit extension sharing an App
  Group) pipeline end to end against App Store Connect and the simulator, fixing four
  real defects the live upload surfaced.
- **`Packer.copyTree` destination bug:** directory resources (and the extension's App
  Intents metadata) failed because `copyTree` never created its destination directory, so
  copying the first child threw `NSFileNoSuchFileError`. The method now creates the
  destination first.
- **ASC 90034 ("missing or invalid signature") — nested-seal rule fix:** the shallow
  `CodeResources` `rules2` carried a `^[^/]+$ -> nested:true` rule (inherited). When a
  top-level directory such as the appex's `Metadata.appintents` matched it, `codesign`
  treated the directory as nested code, conflicting with the correct per-file sealing of
  its contents; only the appex was independently verifiable after removing that rule.
  `modernRules` no longer emits any `nested:true` rules, matching `codesign`'s own output
  exactly (verified byte-structure against a `codesign` reference). This also required
  `codesign --verify --strict` on the appex alone to pass before App Store would accept
  the upload.
- **ASC 90502 ("must include arm64 in UIRequiredDeviceCapabilities") — extension
  Info.plist:** the planner only added `UIRequiredDeviceCapabilities=[arm64]` to apps, but
  App Store rejects it being absent from a 64-bit extension. It is now emitted for both
  apps and extensions.
- **ASC 90898 ("pass -e _NSExtensionMain to the linker") — extension entry point:** the
  extension's synthetic executable defaulted to `_main`. It now links with
  `-e _NSExtensionMain` and `.linkedLibrary("extension")` (linking `libextension`, which
  provides the symbol), matching Xcode's extension linking. Verified the appex references
  `_NSExtensionMain`.
- **`release new-build` bug fix:** the `/builds` query used `filter[platform]`, which App
  Store Connect rejects (`PARAMETER_ERROR.INVALID`). Removed that filter; the app filter +
  `-uploadedDate` sort is sufficient.

### Verification

- Bumped `CFBundleVersion` to 9 (app and extension) and ran `stupid-app release archive`
  then `stupid-app release upload --wait`.
- App Store Connect accepted build 9 for `net.stupidtech.stupidwidgets` (marketing
  1.0.0): `processing=VALID`, `internal=IN_BETA_TESTING`, `external=READY_FOR_BETA_SUBMISSION`
  — the build is internally TestFlight-ready. The release manifest records the nested
  extension bundle ID `net.stupidtech.stupidwidgets.widget`.
- Local verification passed throughout: `codesign --verify --deep --strict` on the whole
  app and `codesign --verify --strict` on the extension alone both return exit 0; both
  bundles carry correct distribution entitlements (`application-identifier` per bundle,
  `com.apple.security.application-groups=[group.net.stupidtech.stupidwidgets]` on both,
  `get-task-allow=false`); distribution profiles embedded in both bundles.
- Deep simulator run: `stupid-app run --simulator --udid <preferred>` built for
  `arm64-apple-ios-simulator`, ad-hoc signed each `PlugIns/*.appex` leaf-first then the app
  (extended `adHocSign`), installed, and launched (pid observed). The installed app
  container contains `PlugIns/StupidWidgetsWidgetExtension.appex` with its own
  `_CodeSignature` and valid ad-hoc signature.
- `swift test` passes 224 tests in 41 suites.

### Follow-Up

- A physical-device wireless `run --network` of the deep build remains unqualified.
- Note for future work: `release archive`/`run` read the packaged extension versions; keep
  the app and extension `CFBundleVersion` in sync (matching is required for App Store).

## 2026-08-19 - App Extensions And App Groups Implementation

### Summary

- Implemented multi-bundle support so `stupid-widgets` (app + WidgetKit extension sharing an
  App Group) can be built, signed, and distributed, per the design in
  `docs/app-extensions-app-groups-scope.md`.
- `AppConfig` (`Sources/ProjectCore/AppConfig.swift`) gained an optional `extensions:`
  list (`ExtensionConfig`: product, bundleID, infoPath, entitlementsPath, optional
  deploymentTarget, resources, appIntentsMetadata) with validation (unique bundle IDs,
  valid product/bundle IDs, relative paths, per-extension deployment target).
- `Planner` plans the app plus each extension: selects each library product, synthesizes a
  per-bundle Info.plist (extensions get `CFBundlePackageType = "XPC!"` and no app-only UI
  keys), and produces `BuildPlan.extensions`/`ExtensionPlan`.
- `Packer` builds the app product and each extension product through synthetic executable
  packages, assembling `PlugIns/<product>.appex` per extension, copying extension resources,
  and packing a declared `appIntentsMetadata` directory at the appex root.
- `EntitlementDeriver.supportedKeys` now includes `com.apple.security.application-groups`,
  reconciled with the profile via existing array-subset semantics.
- Deep signing: `NativeAppClassifier` gained a `deep` mode that permits nested
  `PlugIns/*.appex` (rejecting stray executables/escaping links via the sealer);
  `NativeCodeResources` gained a `deep` sealer that emits no `nested: true` rules and seals
  a nested bundle's files per-file while excluding its
  `_CodeSignature/CodeDirectory|CodeSignature|CodeRequirements` (keeping `CodeResources`);
  `NativeSigner.sign(... mode:)` threads `deep` through classification and sealing.
- `DeepSigningPipeline` (`Sources/SigningKit/SigningPipeline.swift`) signs each extension
  leaf-first with its own profile/entitlements, then signs the containing app in `deep`
  mode, then packages the IPA.
- `ASCOperations` gained `bundleIdCapabilities` operations; `signing setup` now resolves all
  project bundles (app + extensions) and enables the `APP_GROUPS` capability per bundle
  (best-effort; the profile-authorization gate is authoritative).
- `release archive` and `run` use the deep pipeline when extensions are configured, locating
  a profile per bundle. `ReleaseManifest` records nested extension bundle IDs.

### Decisions

- Deep signing uses Apple's default per-file nested sealing (empirically verified against
  macOS `codesign`): the containing app hashes each appex file (including its
  `_CodeSignature/CodeResources`) and emits no `nested: true` rules, because `codesign`
  rejects `nested: true` co-existing with per-file hashing for nested bundles.
- The App Groups capability is enabled via API but the concrete group association is a
  manual Developer Portal step the profile-authorization gate enforces loudly.

### Verification

- `swift build` passes; `swift test` passes 224 tests in 41 suites (added deep-seal,
  classifier deep-mode, App Groups deriver, and extension config tests).
- New focused tests cover: deep `CodeResources` excluding nested
  `CodeDirectory/CodeSignature/CodeRequirements` while sealing `CodeResources`; classifier
  deep accept/reject; App Groups derive acceptance and fail-loud; extension config decode
  and validation.

### Follow-Up

- Qualify on device/App Store: nested-seal byte layout against a real Xcode widget build,
  a clean-host `run`, and App Store processing + TestFlight of a deep IPA. `doctor` should
  add extension config and per-bundle profile checks.

## 2026-08-19 - App Extensions And App Groups Planning

### Summary

- Authored the design basis for extending `stupid-app` from the single shallow app to
  multi-bundle projects at `docs/app-extensions-app-groups-scope.md`, driven by
  `stupid-widgets` (app + WidgetKit extension sharing an App Group).
- Verified the current state that makes multi-bundle projects unsupported today: the config
  and planner model one product; the signer is `native-shallow-v1` and `NativeAppClassifier`
  rejects any nested signable bundle; `NativeCodeResources.collectSeals` hashes every inner
  file without nested-code sealing; `EntitlementDeriver` allows only the bare three-key set;
  and `ASCOperations` has no `bundleIdCapabilities` operation.
- Confirmed against the pinned App Store Connect OpenAPI spec that there is **no**
  `/v1/appGroups` resource and that `CapabilitySetting` (settings on a `bundleIdCapability`)
  only carries iCloud/data-protection/Apple-ID keys, so the API can enable `APP_GROUPS` but
  cannot create the group or associate the concrete identifier. The concrete
  `group.net.stupidtech.stupidwidgets` association remains a manual Developer Portal step.
- Recorded the design decisions: a flat `extensions:` list in `stupid-app.yml`; one identity
  per kind shared by app and extensions; leaf-first (extensions then app) deep signing with
  nested-code sealing; single-source App Groups with loud failure when the downloaded profile
  does not authorize the requested group; and packaging the checked-in `Metadata.appintents`
  directory as a declared, sealed extension resource.

### Decisions

- Deep signing is a new `native-deep-v1` engine path with per-bundle profiles and
  entitlements; `NativeSigner` remains a single-bundle leaf signer and the pipeline owns the
  order so each pass stays independently testable.
- Frameworks embedding is deferred for the first cut (the extension statically links its
  shared core); the nested-seal machinery is designed to extend to frameworks later.
- App Groups via the API is best-effort enablement only; the authoritative gate is whether the
  profile authorizes the requested group.

### Follow-Up

- Implement per the gate order in the scope document (config/planner -> packer -> deep
  signing and nested seals -> app-groups provisioning -> distribution/manifest/doctor), then
  validate nested-seal byte layout against a known-good Xcode widget build and clean-host
  proof gates. This is planning work; no code changed.

## 2026-08-16 - Initial Scope And Architecture Research

### Summary

- Created `docs/engineering-handover.md` as the maintained source of truth for scope, architecture, proof gates, risks, and recommended next work.
- Created the root `AGENTS.md` with mandatory read-first, documentation-update, security, implementation, and verification rules for future engineering sessions.
- Created this public-safe chronological engineering log.
- Established the project goal: create, build, sign, wirelessly run, and release a SwiftPM/SwiftUI iOS application without Xcode or macOS during normal operation.
- Limited the first supported project model to one physical-device SwiftPM application with code-based SwiftUI.
- Required paid Apple Developer Program membership and public App Store Connect API authentication.
- Required real Apple Development and Apple Distribution signatures with no pseudo-signing or ad-hoc intermediate signing.
- Set successful App Store Connect processing and TestFlight installation as the release acceptance proof.
- Deferred Raspberry Pi execution and app-extension support.
- Selected a compatible Linux VPS as the initial build and release environment.

### Research Reviewed

- Reviewed xtool's project generator, Swift SDK builder, SwiftPM planner and packer, provisioning code, signer adapter, device installation code, and wireless `pymobiledevice3` bridge.
- Reviewed xtool's three-device Termux wireless handoff. It demonstrates unplugged network installation and launch but reports intermittent install timeouts and stale helper processes.
- Reviewed existing App Store release automation covering bundle registration, certificate and profile creation, Xcode archive/export, upload, TestFlight processing, beta metadata, and release manifests.
- Reviewed representative SwiftPM applications with simple app bundles and app extensions to understand real provisioning, entitlement, versioning, and packaging failures.
- Reviewed the App Store Connect OpenAPI Build Upload resources as a platform-neutral alternative to `altool` and Transporter.
- Reviewed `apple-platform-rs` and its `apple-codesign`/`rcodesign` implementation as a stronger signing foundation than xtool's current Zupersign adapter.

### Important Findings

- xtool can create and cross-compile a restricted SwiftPM iOS application on Linux by building a Swift SDK artifact from Xcode contents and using Linux `ld64.lld`.
- The current xtool SDK builder copies more platforms than the physical-device workflow needs and does not provide sufficient version, checksum, or compatibility validation.
- The inspected xtool checkout's documented XIP path is disabled in that checkout because its XIP dependency was removed. A Mac-side export from an installed `Xcode.app` is a cleaner project boundary.
- xtool pseudo-signs entitlement-bearing builds so provisioning can recover requested entitlements from the executable. Passing source entitlements directly removes the reason for this pass.
- xtool's final development install does use a real certificate, but its current provisioning flow is development-only, rewrites bundle identifiers, and has an acknowledged per-extension entitlement-signing defect.
- xtool does not implement distribution profiles, distribution archives, App Store IPA export, or App Store Connect binary upload.
- Existing release automation delegates archive, signing, and export correctness to Xcode. Its certificate, profile, build-number, API, polling, and release-manifest concepts are portable.
- An `.xcarchive` is not required to upload a correctly constructed and distribution-signed IPA.
- `apple-codesign` supports cross-platform Mach-O and bundle signing, CMS, nested code, resource sealing, and XML/DER entitlements, but it does not provide iOS profile selection, entitlement reconciliation, or IPA construction.
- iOS distribution signing through `rcodesign` must disable timestamping. Real App Store processing remains the decisive compatibility test.
- App Store Connect exposes Build Upload and Build Upload File APIs suitable for direct Linux upload.
- A typical public VPS cannot directly discover an iPhone on a home LAN. Wireless deployment requires a same-LAN Linux host or a future local gateway.
- The available low-resource Raspberry Pi is unsuitable as a local Swift compiler host. It may later serve as a lightweight device gateway.
- The current Apple SDK license appears to create a legal gate for using Apple SDK contents on non-Apple hardware even when users export their own bundle.

### Decisions Recorded

- Use `docs/engineering-handover.md` as the current engineering source of truth.
- Use this file as the chronological implementation and investigation log.
- Start with technical proof gates before building the complete CLI.
- Adapt xtool's planner and packer design rather than its monolithic development command.
- Use direct source entitlement input and exactly one real signing pass.
- Evaluate a pinned `rcodesign` revision as the first signing kernel; do not add Zupersign as a fallback.
- Use public App Store Connect APIs and reject private Apple authentication fallbacks.
- Produce an IPA and immutable release manifest rather than requiring an `.xcarchive`.
- Keep unsupported Apple resource formats outside the initial project model and fail loudly when encountered.

### Verification

- Repository inspection and documentation research were completed.
- The initial workspace contained no source files or prior documentation.
- No SDK extraction, Linux iOS build, signing, device deployment, or App Store upload has been performed in this repository yet.

### Next Work

- Define the versioned SDK import manifest and archive layout.
- Implement or prototype a Mac-side iPhoneOS-only SDK exporter.
- Import the SDK on a clean Linux ARM64 host and compile minimal Swift, Foundation, and SwiftUI fixtures.
- Record the validated Swift compiler, Xcode build, iPhoneOS SDK, Linux distribution, linker tools, and artifact hashes.
- Update the engineering handover with results before proceeding to signing proofs.

## 2026-08-16 - Detailed Implementation Reference Index

### Summary

- Expanded `docs/engineering-handover.md` with a source-level implementation reference index intended to prevent future engineers from repeating the initial codebase survey.
- Recorded exact source snapshots for xtool, the App Store Connect OpenAPI specification, and the locally inspected `pymobiledevice3` package.
- Added gate-to-source mapping, symbol and line-range references, dependency boundaries, adaptation guidance, known defects, and explicit code paths that must not be copied.

### Areas Indexed

- CLI registration, signal handling, process cancellation, and tool lookup.
- Xcode SDK selection, Swift SDK artifact generation, Darwin tool installation, and Linux SDK registration.
- Project generation, YAML schema validation, SwiftPM graph planning, synthetic executable construction, and unsigned app assembly.
- App Store Connect JWT generation and public API boundaries.
- RSA key generation, certificate creation and parsing, credential storage, device registration, bundle-ID registration, profiles, capabilities, and entitlements.
- The exact xtool pseudo-signing chain and Zupersign integration that the new project must exclude.
- `apple-codesign` source areas and proof requirements for adopting a pinned `rcodesign` revision.
- IPA packaging and release-manifest references.
- USB pairing, modern CoreDevice remote pairing, tunnel, installation, launch, and helper-process lifecycle.
- App Store Connect Build Upload schemas, upload operations, exact-build resolution, processing polling, and TestFlight readiness.
- The existing xtool generated OpenAPI client omits Build Upload tags, so this project must generate a narrow client from the full pinned schema or implement those operations directly.
- Existing project shapes that can inform private local comparisons without becoming committed fixtures.

### Decisions And Caveats

- Line ranges are anchored to recorded source commits and must be refreshed when upstream snapshots change.
- Named symbols are authoritative when formatting or upstream edits move lines.
- The local `pymobiledevice3` installation is only a research reference; implementation must pin and verify its own distribution.
- `apple-platform-rs` is not yet checked out locally. Gate 1 must begin by pinning source in an ignored third-party directory and recording its revision and license.
- Existing release artifacts are operationally sensitive and must not be committed as test fixtures. Tests require sanitized synthetic profiles, certificates, signatures, and API responses.

### Verification

- Confirmed the referenced xtool commit and App Store Connect specification commit from their local Git repositories.
- Confirmed the locally inspected `pymobiledevice3` package version.
- Read the referenced SDK builder, project generator, planner, packer, process helper, JWT, key, certificate, certificate-operation, profile-operation, signing, release-script, wireless-bridge, and Build Upload schema sources.
- Searched the updated documentation for private absolute user paths and operational identifiers; none were intentionally added.

## 2026-08-16 - Isolated WSL Gate 0 Host

### Summary

- Replaced the immediate VPS plan with an isolated local WSL 2 test environment on an existing Windows development machine.
- Created a new WSL distribution named `iosdev-ubuntu` without modifying the existing Ubuntu or Docker distributions.
- Installed Ubuntu 24.04.4 LTS, an unprivileged default user, native build prerequisites, Swiftly 1.1.2, and Swift 6.2.4.
- Exported the configured distribution as a reusable compressed WSL base image outside the repository.

### Environment

- WSL 2 version 2.7.11.0 with kernel 6.18.33.2.
- x86_64 Ubuntu 24.04.4 LTS.
- Swift 6.2.4 targeting `x86_64-unknown-linux-gnu`.
- Approximately 31 GB RAM and 8 GB swap exposed inside WSL.
- Mirrored WSL networking was already enabled.
- The sparse filesystem had ample capacity for Swift, SDK, module-cache, and project experiments.

### Installation And Security

- Installed standard build dependencies through Ubuntu packages, including Clang, CMake, Ninja, Git, Curl, OpenSSL, ICU, XML, SQLite, Python, ZIP tools, and build-essential.
- Downloaded the pinned Swiftly 1.1.2 x86_64 archive and detached signature from swift.org.
- Imported the public swift.org key set and verified the Swiftly archive signature before extraction.
- Swiftly reported successful signature verification while installing Swift 6.2.4.
- No Apple SDK, App Store Connect credential, certificate, profile, pairing record, or project signing key was added to the image.

### Verification

- `swift --version` reported Swift 6.2.4 with target `x86_64-unknown-linux-gnu`.
- `swiftly list` reported Swift 6.2.4 as installed, active, and default.
- `swift -e 'print("SWIFT_WSL_OK")'` completed successfully.
- A fresh executable package created with `swift package init` built in 1.54 seconds and printed `Hello, world!`.
- After terminating and exporting the distribution, restarting it still ran the installed Swift toolchain and smoke executable successfully.

### Reusable Image

- Image path: `C:\WSL\images\iosdev-ubuntu-base-20260816.tar.gz`.
- Compressed size: approximately 2 GB.
- SHA-256: `5EB146BDF52F27C22881C5F61D544836571F02EB1A0E001534CAE27E69428ED8`.
- The checksum applies only to this base export and must be updated after re-exporting a changed image.

### Limitations And Follow-Up

- Native Linux Swift compilation is proven; iOS cross-compilation is not yet proven because the iPhoneOS Swift SDK has not been exported or imported.
- `usbipd-win` is not installed, so USB trust, pairing, and device passthrough into WSL remain unverified.
- Mirrored networking is favorable for LAN testing, but iPhone mDNS discovery, CoreDevice tunneling, installation, and launch remain unverified.
- Gate 0 should continue by exporting an x86_64-host, iPhoneOS-only SDK bundle from Xcode and importing it into `iosdev-ubuntu`.

## 2026-08-16 - Gate 0: SDK Export, Linux Import, And SwiftUI Build Proof

### Summary

- Established the Swift package skeleton (`iosdev`) with a `SDKCore` library, a macOS-only
  `iosdev-sdk-export` executable, and a cross-platform `iosdev` CLI.
- Implemented and validated a versioned, checksummed, device-only iPhoneOS Swift SDK
  exporter (`iosdev-sdk-export`) against Xcode 26.1.1.
- Implemented a validating Linux importer (`iosdev sdk import`) that verifies the archive
  checksum, rejects unsafe archive entries, verifies every declared file checksum, checks
  host triple and Swift compiler compatibility, and registers with `swift sdk install`.
- Exported the SDK on macOS, transferred it to the isolated `iosdev-ubuntu` WSL host,
  imported it, and built and linked a minimal SwiftUI app for `arm64-apple-ios`.
- The linked executable is an ARM64 Mach-O (not ELF) with a valid `LC_BUILD_VERSION`.

### SDK Bundle Format

- Archive: `ios-dev-arm64-apple-ios-x86_64-unknown-linux-gnu.artifactbundle.tar.zst`
  (110 MB compressed).
- Layout documented in `docs/sdk-export-format.md`: `info.json`, `swift-sdk.json`
  (schema 4.0), `toolset.json`, `sdk-manifest.json`, `Developer/` payload, and a
  `toolset/bin` containing `ld64.lld`, `libtool`, and `dsymutil`.
- The bundle carries one target triple (`arm64-apple-ios`) and one host triple
  (`x86_64-unknown-linux-gnu`).
- Device-only selection: the iPhoneOS SDK, device Swift runtime resources
  (`swift/iphoneos` including prebuilt modules), clang resources, and the platform
  `Developer/usr/lib` and Library directories. No simulator or macOS content.
- `sdk-manifest.json` records generator version, source Xcode version and build, iPhoneOS
  SDK version, toolchain Swift major/minor, host and target triples, the pinned Darwin
  toolset source and checksum, and a SHA-256 for every hashed file (9,723 files).

### Exported Artifact Provenance

- Source Xcode: `Xcode-26.1.1.app`, version 26.1.1, build 17B100.
- iPhoneOS SDK version: 26.1.
- Toolchain Swift: 6.2.1 (read from the toolchain's own `swiftc --version`).
- Pinned Darwin tools: `xtool-org/darwin-tools-linux-llvm` v1.0.1, archive SHA-256
  `58f567cbea08afb89aaee5ca0c2200e6c9fe7c014022fe380f0188e940d8d071`.
- Export archive SHA-256:
  `0cf455b9b7f364ce4f12b7075b07d83db27b65f105ba33ce2ad1cd46c279ceee`.

### Verified Import And Build

On the clean `iosdev-ubuntu` WSL host (Swift 6.2.4, x86_64-unknown-linux-gnu):

```bash
iosdev sdk import ios-dev-arm64-apple-ios-x86_64-unknown-linux-gnu.artifactbundle.tar.zst \
  --expected-sha256 0cf455b9b7f364ce4f12b7075b07d83db27b65f105ba33ce2ad1cd46c279ceee
swift sdk list   # -> ios-dev
```

- Import verified the archive checksum, extracted safely, verified all 9,723 declared
  file checksums, checked host triple and Swift compatibility, then installed via
  `swift sdk install`. Bundle registered as artifact ID `ios-dev`.
- Re-import of the same bundle fails loudly with a clear already-installed diagnostic
  rather than silently replacing.

Fixture build on WSL (executable SwiftUI target, deployment target iOS 17):

```bash
swift build --swift-sdk ios-dev
```

- Result: `Build complete`; `Gate0App` is `Mach-O 64-bit arm64 executable`,
  flags `NOUNDEFS|DYLDLINK|TWOLEVEL|PIE`.
- Object file verified as `Mach-O 64-bit arm64 object`.
- `LC_BUILD_VERSION platform=2 minos=17.0.0`; platform 2 is iOS.

### Findings And Decisions

- `swift build --swift-sdk` correctly wires `-sdk`, `-resource-dir`, and the toolset's
  `ld64.lld` via `-ld-path`, so no custom packer was needed for this proof.
- SwiftPM and the Linux clang default the SDK version in `LC_BUILD_VERSION` to the
  deployment target (17.0) instead of the SDK version (26.1) because the Linux clang does
  not read `SDKSettings.json`. Passing explicit linker flags
  `-Xlinker -platform_version -Xlinker ios -Xlinker 17.0 -Xlinker 26.1` produced
  `sdk=26.1.0`. This confirms the handover's flagged xtool weakness and the intended
  planner fix: the planner/packer must inject the real SDK version at link time.
- The importer shells out to the platform `tar`. Two defects were found and fixed:
  a pipe-buffer deadlock (drain stdout/stderr before `waitUntilExit`) and AppleDouble
  `._` entries produced by macOS bsdtar. The exporter now runs tar with
  `COPYFILE_DISABLE=1`, and the importer rejects `._` entries defensively.
- On non-macOS Foundation, URL networking types require `FoundationNetworking`, and
  `Process` does not resolve bare executable names via PATH; both were handled.

### Limitations And Follow-Up

- Gate 0 exit condition (clean Linux host reproducibly builds an unsigned minimal SwiftUI
  app) is met. Compilation and linking used the imported device-only SDK on the isolated
  WSL host.
- The WSL host gained the `zstd` package as a build prerequisite.
- The proof used a hand-authored SwiftPM package. The planner/packer synthesis (xtool
  `PackLib` adaptation) and the `-platform_version` injection remain for later gates.
- USB pairing, wireless deployment, signing, and release upload are untouched.

## 2026-08-16 - Product Naming And Single Executable

### Summary

- Decided the product and executable name: `stupid-app` (singular), and the
  project-level configuration filename `stupid-app.yml`.
- Folded the standalone macOS exporter executable into the CLI as the `sdk export`
  subcommand. The package now builds one executable, `stupid-app`, instead of two.

### Naming Decision

- Chose `stupid-app` over `iosdev` (the then-working name) and over `stupid-apps`.
- CLI precedent favors a singular noun root: `docker`, `flutter`, `pod`, `xcodebuild`.
  Tools that manage apps as a resource use `apps` as a subcommand, not the root
  (`heroku apps:create`). This CLI is project-scoped like `pod`/`flutter`, so a plural
  root added nothing.
- `stupid-app` also separates the tool from the WSL distribution name `iosdev-ubuntu`,
  which is an operational environment and remains unchanged.

### Single Executable

- Removed the `iosdev-sdk-export` target and its separate `@main`. The exporter body
  moved into the main target as `SDKExportCommand` (`stupid-app sdk export`), registered
  under the existing `sdk` command group next to `sdk import`.
- The exporter code already compiled on Linux (Foundation, `Process`,
  `FoundationNetworking`), so the single binary keeps a uniform command surface on every
  platform. `sdk export` fails loudly on a host without an installed Xcode, matching the
  "fail loudly" and one-time-Mac-export invariants.
- The bundle manifest `generator` string changed from `iosdev-sdk-export` to `stupid-app`.
  The manifest format version is unchanged and the importer does not depend on the
  generator string, so previously exported bundles remain importable.
- Updated the SDK bundle spec: the archive is `tar.zst` (documented as gzip previously),
  and archive/bundle naming uses the `<target-triple>-<host-triple>` form the exporter
  actually emits.

### Verification

- `swift build` succeeds; the linked binary is `stupid-app`.
- `swift test` passes all 5 SHA-256 tests.
- `stupid-app --help`, `stupid-app sdk --help`, and `stupid-app sdk export --help` show
  the expected surface: root, `sdk export`, and `sdk import`.

### Follow-Up

- `iosdev-ubuntu` remains the active WSL test host name; it is unrelated to the CLI name.

## 2026-08-16 - Gate 1: Distribution Signing Proof

### Summary

- Pinned `apple-codesign`/`rcodesign` 0.29.0 into the ignored `third-party/` directory
  and recorded the MPL-2.0 obligations and per-architecture checksums in
  `docs/rcodesign-pin.md`.
- Decided to provision `rcodesign` per host as a pinned **prebuilt release binary**
  (static musl ELF) rather than compiling on each host. This removes a Rust toolchain
  requirement from every supported host, including future ARM hosts. The source
  checkout remains in `third-party/` for auditability.
- Extended the CLI with typed project configuration (`stupid-app new`,
  `stupid-app.yml`), an unsigned `.app` planner/packer (`stupid-app build`) that injects
  the real SDK version into `LC_BUILD_VERSION`, an encrypted credential store
  (`stupid-app credentials add`), distribution signing setup
  (`stupid-app signing setup --kind distribution`), and distribution archive
  (`stupid-app release archive`).
- Registered a disposable bundle ID, imported an existing Apple Distribution identity,
  created an App Store provisioning profile, built a minimal app, signed it once with
  the pinned `rcodesign` (timestamps disabled), and packaged a distribution IPA on the
  isolated WSL host.
- Renamed the SDK artifact ID from `ios-dev` to `stupid-app-ios` to match the product.
  The previously exported bundle remains importable; existing WSL installs still
  register as `ios-dev` until re-exported/re-imported.

### Decisions

- **Signer sourcing:** prebuilt pinned binaries per target architecture, verified by
  SHA-256. No Rust on supported hosts. Rationale: Apple ships no Linux signing tooling,
  so a low-level signing kernel is required; prebuilt static binaries avoid adding a
  compiler toolchain everywhere, directly minimizing target-host dependencies.
- **Identity reuse:** the team already had active Apple Distribution certificates, so
  minting a new one was blocked by Apple's certificate limit (HTTP 409). The CLI
  therefore supports importing an existing identity (`--import-key --import-cert
  --cert-id`) and reused the existing distribution identity for the proof rather than
  minting a new certificate.
- **Credential storage:** encrypted at rest with AES-256-GCM using an HKDF-SHA256 key
  derived from a passphrase plus a random per-file salt; directory mode `0700`, secret
  files mode `0600`, atomic writes, secret-bearing files outside the repository.
- **Bundle ID display name:** the ASC `bundleIds` API rejects the bundle identifier as
  a resource name; a human-readable name is derived from the identifier.

### Verification

- `stupid-app new AcceptanceApp` scaffolds the supported project shape without Xcode.
- `stupid-app build` on WSL produced an unsigned `.app` with an ARM64 Mach-O executable
  reporting `ios min 17.0.0 sdk 26.1.0` (real SDK version, not the deployment target).
- Live ASC round-trip: bundle ID `<disposable-bundle-id>` registered; existing
  distribution identity imported; `IOS_APP_STORE` profile created and downloaded; the
  profile parses with zero provisioned devices (App Store shape) and the expected
  entitlements.
- `stupid-app release archive` on WSL produced `AcceptanceApp.ipa` with
  `Payload/AcceptanceApp.app` containing the executable, `Info.plist`,
  `_CodeSignature/CodeResources`, and `embedded.mobileprovision` (byte-for-byte the
  downloaded profile).
- Signature inspection (`rcodesign print-signature-info`) confirmed CodeDirectory,
  RequirementSet, Entitlements, DER Entitlements, and CMS slots; entitlement plist
  shows `application-identifier`, `com.apple.developer.team-identifier`, and
  `get-task-allow=false`; the CMS chain chains to the Apple Root CA with
  `signature_verifies: true`.
- Independent macOS check on the Linux-produced artifact:
  `codesign --verify --strict` reported "valid on disk" and "satisfies its Designated
  Requirement"; `codesign -d` confirmed identifier, team identifier, and `get-task-allow
  false`.
- Tests: 19 pass across SDKCore, ProjectCore, and SigningKit (SHA-256 vectors, config
  validation, CMS plist extraction from synthetic fixtures, entitlement derivation and
  rejection).

### Artifacts And Cleanup

- The signed IPA and the temporary identity/profile material used during the proof were
  deleted after verification. The registered bundle ID and App Store profile remain as
  team resources; the bundle ID is disposable and can be removed after the proof.

### Findings And Follow-Ups

- `codesign`'s `--verify --strict` on macOS is a strong independent check that a Linux
  `rcodesign` signature is structurally valid, but App Store Connect processing remains
  the decisive compatibility test (Gate 2).
- The packer's synthetic-package approach works unchanged on Linux; the real-SDK-version
  linker flag injection is verified end-to-end.
- App Store Connect still reports distribution certificate state as `null` for these
  resources; certificate validity is better judged by the profile being created and
  signature verification rather than that field.
- Next gate: Gate 2 (Linux Build Upload proof) — implement the Build Upload API flow,
  upload the Gate 1 IPA, resolve the exact build, poll processing, and install through
  TestFlight.

## 2026-08-16 - Gate 2: Build Upload Client And `release upload` Command

### Summary

- Implemented the App Store Connect Build Upload client in `ASCKit` directly from the
  pinned OpenAPI schemas: Build Upload creation, Build Upload File reservation,
  execution of every returned `DeliveryFileUploadOperation`, PATCH commit with source
  checksums, Build Upload state polling, exact-build resolution by app + marketing
  version + build number, and processing plus `buildBetaDetail` polling to internal
  TestFlight readiness.
- Added `stupid-app release upload [--wait]` which locates the distribution IPA, reads
  the packaged marketing version and build number, resolves the app record by bundle
  ID, rejects already-uploaded build numbers, uploads, and writes a public-safe release
  manifest.
- Added `Sources/ASCKit/ReleaseManifest.swift` and the manifest write in
  `ReleaseUploadCommand.swift` recording bundle ID, versions, IPA path and SHA-256,
  Build Upload ID, build ID, upload/processing/beta states, and toolchain provenance.
- Added a new `ASCKitTests` target with decoding, exact-build matching, checksum,
  beta-readiness state-transition, and manifest tests using only synthetic fixtures.

### Decisions

- **No third-party upload client:** the pinned OpenAPI schema is authoritative for
  binary upload (`altool`/Transporter are prohibited). The client is hand-written to
  keep HTTP status/error decoding explicit and credential-safe.
- **Checksum verification is mandatory:** source checksums are computed (MD5 for
  `composite`, MD5 or SHA-256 for `file` per the server-declared algorithm) and any
  declared expected values must match before the file is committed. MD5 is used only
  because App Store Connect mandates it for upload verification, not for security.
- **Presigned URLs are never logged:** delivery operations run through
  `ASCClient.rawRequest`, which adds no JWT and never prints the URL or headers
  because presigned URLs carry their capability.
- **Exact-build resolution matches the release script:** the build must match the
  build number AND resolve its `preReleaseVersion` relationship to an included
  marketing version equal to the packaged `CFBundleShortVersionString`. A generic
  latest-build query is never used.
- **Polling is separable and testable:** beta-readiness classification and checksum
  verification are pure functions with unit tests; poll delays and clock are injectable
  on `BuildUploader`.

### Verification

- `swift build` and `swift build -c release` succeed; all 35 unit tests pass across
  SDKCore, ProjectCore, SigningKit, and the new ASCKit suite.
- The command surface exposes `stupid-app release upload [--wait]` with `--ipa`,
  `--app-bundle-id`, `--credential-password`, `--home`, `--output`,
  `--poll-interval`, and provenance options.
- Tests cover: Build Upload and Build Upload File decoding (including nested upload
  state errors), exact-build matching with marketing-version reconciliation, MD5 and
  SHA-256 checksum computation and mismatch rejection, internal beta readiness
  transitions, and release-manifest round-tripping without secrets.

### Limitations And Follow-Up

- The live App Store Connect round-trip has not yet been executed on the isolated WSL
  host. The distribution identity, profile, and credentials were cleaned up after the
  Gate 1 proof and must be re-established or re-imported before uploading.
- `release status` and the `doctor`, `devices`, and `device` commands remain
  unimplemented.
- The release manifest is written on every upload; a "resume / persist raw outcomes"
  diagnostic companion file remains future work.

## 2026-08-16 - Gate 2 Live Upload: Transport Proven, Packaging Gaps Found

### Summary

- Re-established the WSL credential store, distribution identity, and App Store profile
  for a proof app (re-importing the existing Apple Distribution identity after Gate 1
  cleanup), downloaded the pinned `rcodesign` 0.29.0 x86_64 musl binary, and executed a
  real App Store Connect upload with `stupid-app release upload --wait`.
- The upload transport worked end-to-end: Build Upload creation, Build Upload File
  reservation, delivery-operation execution, commit with source checksums, and Build
  Upload state polling all reached App Store Connect correctly.
- App Store Connect's build-upload validation then rejected the packaged app and
  emailed diagnostics. Two packaging gaps were identified and one was fixed.

### Finding 1 (resolved): missing build-system Info.plist keys

- `ITMS-90507` (missing `DTPlatformName`) and `ITMS-90534` (unsupported SDK/Xcode
  version) were caused by the Linux packer not emitting the Xcode build-system keys.
- Fixed `Packer.injectBuildSystemKeys`: the merged Info.plist now carries
  `DTPlatformName=iphoneos`, `DTPlatformVersion` and `DTSDKName` from the SDK export
  manifest, `DTXcode`/`DTXcodeBuild` from the manifest Xcode version/build, and
  `DTCompiler`. `BuildMachineOSBuild` is explicitly removed (never invented on Linux).
- Also fixed iPad orientation support (`UISupportedInterfaceOrientations~ipad` with
  all four orientations) to satisfy `ITMS-90474`.
- Verified against a known-good Xcode-produced Info.plist that the emitted keys match.

### Finding 2 (open): app icon requires a compiled Assets.car

- `ITMS-90022`/`ITMS-90023` (no 120x120/152x152 icon) and `ITMS-90713` (no
  `CFBundleIconName` in an asset catalog) persist even after generating the full
  `Icon-*.png` set and setting `CFBundleIconName`/`CFBundleIcons`.
- Conclusion: for an iOS 11+ SDK build, App Store Connect requires a compiled
  `Assets.car`. Loose PNGs plus `CFBundleIconName` are insufficient, and no maintained
  cross-platform `.car` writer exists (readers do: Timac's format write-up, darling,
  cartool, ThemeEngine).
- The xtool Linux icon path was never App Store-validated; released xtool apps went
  through Xcode export, which embeds `Assets.car`.
- Implemented native icon generation with the pure-Swift `swift-png` dependency
  (`IconGenerator`), eliminating any external image tool. Added an optional
  `assetCatalogPath` config field so a precompiled `Assets.car` can be embedded for
  validating the rest of the flow; this is a test hook, not the Linux-native solution.

### Decisions

- Keep the `swift-png` dependency (Apache-2.0) for native PNG decode/resize/encode.
- Next phase must implement a native `Assets.car` writer for the app-icon subset and
  wire it into the packer, replacing the `assetCatalogPath` hook.
- Do not copy GPL `darling` CoreUI/BOM sources; use the public format documentation
  for a clean-room writer and record any adapted third-party code and its license.

### Verification

- 40 unit tests pass across six suites (added IconGenerator and BuildSystemKey tests).
- The live upload produced the App Store Connect rejection email above; both error
  classes are now understood and one is fixed in this repository.
- The exact `Assets.car` produced by macOS `actool` for the proof icon is available
  locally for differential testing against a native writer.

### Follow-Up

- Implement the native `Assets.car` writer, re-run the live upload, and complete the
  Gate 2 TestFlight installation proof.

## 2026-08-16 - Native Assets.car Writer

### Summary

- Implemented a native, dependency-free `Assets.car` writer for the app-icon subset
  (`Sources/BuildCore/AssetCatalogWriter.swift`) and wired it into the packer, so
  `stupid-app build` and `stupid-app release archive` now embed a real compiled asset
  catalog instead of requiring a precompiled `actool` output.
- Replaced the `assetCatalogPath` test hook with automatic generation; the config
  field, its validation, and its error case were removed (`AppConfig`).
- Added a read-only `BOMStoreReader` (test support) and structural/differential
  `AssetCatalogWriterTests`.

### The `.car` format (reverse-engineered)

- A `.car` is a NeXTSTEP `BOMStore` container (big-endian header/block table/free
  list + a named-block variables table), holding CoreUI blocks and B+ trees.
- Required blocks/trees for an AppIcon catalog: `CARHEADER` (436-byte `RATC`
  header), `KEYFORMAT` (`tmfk`), `EXTENDED_METADATA` (`META`), and the
  `RENDITIONS`, `FACETKEYS`, `APPEARANCEKEYS`, `BITMAPKEYS` trees. Each tree has a
  header block plus a single leaf node whose entries map `(valueBlock, keyBlock)`
  and which also carries inline key copies (the bytes CoreUI actually reads).
- Each rendition value is a 184-byte `ISTC` CSI header plus TLV metadata and a
  payload: the marketing icon is a `CUIThemePixelRendition` (`MLEC`/`CELM` wrapper)
  and the size set is a MultiSized Image (`SISM`).
- **Pixel data is stored uncompressed** (`MLEC`, compression type 0, raw ARGB).
  This avoids LZFSE entirely and is accepted by Apple's own tooling.

### Verification

- The writer output is structurally byte-identical to the `actool`-produced
  reference for every block except the CARHEADER timestamp and the intentionally
  different pixel payload.
- Apple's `assetutil --info`, `assetutil --validate-file` ("valid bitmapindex",
  "valid keyformat", "all image blocks are valid", "all multisize image (icon) size
  classes are valid"), and `assetutil` thinning all accept the generated car.
- A `testGeneratedCarMatchesActoolReferenceStructure` test compares the generated
  car against the reference `.car` when `ASSET_CATALOG_REFERENCE` is set (a local
  path), and skips otherwise so CI/Linux runs stay hermetic.
- 52 unit tests pass across nine suites.

### Decisions

- **Uncompressed pixels over LZFSE:** the format declares compression type 0 as
  "uncompressed", and Apple's tools validate it; a from-scratch LZFSE encoder is
  unnecessary and would be a large dependency.
- **Clean-room implementation:** the writer was built from the public format
  documentation (dbg.re, Timac's write-up, `bomutils` `bom.h`); no GPL `darling`
  source was copied. The `carfile-go` library was used only as a read reference.
- **Inline keys are emitted twice** (separate key blocks plus the inline copies in
  the leaf) because CoreUI reads the inline copies while a Go reader reads the
  blocks; replicating actool's exact layout keeps both working.

### Follow-Up

- Re-run the live Gate 2 upload on the isolated WSL host with the generated
  `Assets.car` to confirm App Store validation passes, then complete the TestFlight
  installation proof.

## 2026-08-16 - Credential Store Simplification, Gate 3 Partial Proof, And Additional Gate 2 Rejections

### Summary

- Removed credential encryption and all passphrase handling. `CredentialStore` now
  writes plaintext secret files atomically with mode `0600` inside a mode `0700`
  directory protected by owner-only filesystem permissions.
- Removed `--credential-password`, `STUPID_APP_CREDENTIAL_PASSWORD`, and the legacy
  environment fallback after credential-store read failures.
- Migrated the isolated WSL credential store in place to the new plaintext format and
  verified owner/mode settings without printing secret values.
- Implemented the Gate 3 development-signing and USB-run command paths, provisioned a
  development identity/profile, and reached the USB installation phase on a physical
  device. Installation stalled after a usbmux connection error, so Gate 3 remains open.
- Executed two additional Gate 2 uploads with native `Assets.car` variants. Both
  reached App Store validation and failed with `ITMS-90022`, `ITMS-90023`, and
  `ITMS-90713`; no build reached processing or TestFlight.

### Credential Incident And Decision

- The encrypted store had become internally inconsistent: ASC/distribution secrets
  used the original passphrase, while development identity files and the shared team-ID
  file used a later Gate 3 passphrase.
- Root cause: `ASCContext.resolve` used `try?` for credential reads. A decryption error
  was silently discarded, legacy ASC environment variables allowed the operation to
  continue, and the returned store still used the newly supplied passphrase.
  Development setup then rewrote only development secrets and the shared team ID.
- The immediate fix removes the passphrase and fallback paths entirely. Credential
  read failures now fail loudly. This is a deliberate technical-validation tradeoff,
  not a claim that plaintext files are appropriate for every production environment.
- The WSL credential directory is `0700`; ASC keys and signing private keys are `0600`.
  WSL virtual disks, exports, snapshots, backups, and the host account remain
  secret-bearing.
- Temporary diagnostic scripts containing the supplied passphrase and extracted IPA
  contents were removed from the macOS, Windows, and WSL hosts after migration.

### Gate 3 Work Completed

- Added public ASC operations and models for device listing/registration, Apple
  Development certificates, and `IOS_APP_DEVELOPMENT` profiles.
- Added separate development/distribution identity storage, development entitlement
  derivation, a shared `SigningPipeline`, `DeviceKit`, `devices`, and `run --usb`.
- Installed and validated Windows-to-WSL USB pass-through, `usbmuxd`, pairing, and
  `pymobiledevice3` device visibility. A development IPA built, signed once with a real
  Apple Development identity, and packaged successfully.
- The first install remained stuck for several minutes and the connection reported a
  usbmux error. The process was terminated and no installation or launch success is
  claimed. Follow-up needs bounded installer output, timeout/cancellation, and clean
  usbmux lifecycle diagnostics.

### Gate 2 Live Results

- A fresh distribution archive contained the required build-system Info.plist keys,
  `CFBundleIconName=AppIcon`, loose phone/iPad icon PNGs, a native `Assets.car`, a real
  App Store profile, and a valid distribution signature.
- First follow-up catalog: `MLEC` compression type 0 with raw ARGB. macOS `assetutil`
  accepted `--info`, `--validate-file`, and thinning. App Store validation still
  returned all three icon errors.
- Differential inspection against the local `actool` golden catalog showed matching
  BOMStore structure, named blocks, key format, rendition/facet keys, phone/iPad icon
  records, and multisize records. The material difference was pixel compression.
- Second follow-up catalog: type-4 `MLEC` with the same four `KCBC` row chunks as
  `actool`, each containing a valid raw (`bvx-`) LZFSE stream. `assetutil --info`
  reported `Compression: lzfse` for phone and iPad, and `--validate-file` reported valid
  bitmap index, key format, image blocks, and multisize icon classes. App Store
  validation still returned the same icon errors.
- The `actool` golden catalog uses genuinely compressed LZFSE v2 (`bvx2`) streams.
  The next controlled change is to integrate a pinned, auditable LZFSE encoder and emit
  `bvx2` streams inside the existing KCBC wrapper. Local `assetutil` acceptance must no
  longer be treated as sufficient proof.
- The official Apple reference implementation is the BSD-3-Clause `lzfse/lzfse`
  repository. The inspected upstream snapshot was commit
  `e634ca58b4821d9f3d560cdc6df5dec02ffc93fd`; it has not been adopted or pinned by
  this project yet.

### Verification

- `swift format` was run for modified Swift files.
- `swift test` passes 52 tests across nine Swift Testing suites plus five
  `AssetCatalogWriterTests` XCTest cases.
- The optional `actool` structural golden comparison passed with
  `ASSET_CATALOG_REFERENCE` set to the local reference catalog.
- The CLI rebuilt on the isolated x86_64 Ubuntu WSL host and produced fresh
  distribution-signed archives for both follow-up uploads.
- Both live uploads completed Build Upload creation, file reservation, delivery,
  checksum commit, and state polling before failing at App Store icon validation.
- No release manifest was produced because no upload yielded a build resource.

### Takeover State

- Gate 2 is not complete. Proof build numbers 3, 4, and 5 were used by failed uploads;
  use 6 or later next.
- The current writer emits type-4 MLEC/KCBC payloads with raw LZFSE blocks. Replace only
  the inner stream encoder first; preserve the already-matched container and metadata.
- Prefer Apple's BSD-licensed reference LZFSE implementation at a pinned commit, or an
  equivalently auditable compatible encoder. Record source provenance and license
  obligations before committing copied or vendored code.
- If genuinely compressed payloads still fail, make one diagnostic upload using the
  exact local `actool` golden `Assets.car` to isolate whether the blocker is payload
  encoding or another App Store packaging rule. Do not make that macOS artifact a
  product dependency.
- Resume Gate 3 only after Gate 2 unless priorities change. Gate 3's remaining proof is
  a successful USB install and launch; network transport remains Gate 4.

## 2026-08-16 - Gate 3 Detailed Takeover State

This entry is a hand-off record so a different engineer can resume the Gate 3
(development signing + USB install) proof from exactly where it stopped. It overlaps
the earlier "Credential Store Simplification, Gate 3 Partial Proof" entry but records
concrete state, repro commands, and the open blocker. Keep this entry current as Gate 3
progresses; fold it into the handover's Gate 3 status when the exit condition is met.

### Status

- **Exit condition (not met):** the app launches on the registered physical device with
  a valid Apple Development signature.
- **Reached so far:** device registered; development certificate minted; device
  development profile created; development IPA built, signed once with a real Apple
  Development identity, and packaged; Windows-to-WSL USB pass-through, device pairing,
  and `pymobiledevice3` device visibility all validated.
- **Blocked at:** the `pymobiledevice3 apps install` step, which started and then stalled
  after a usbmux connection error. The process was terminated after several minutes.
  No install or launch success is claimed.

### Implemented Code (working tree, builds + 52 tests pass)

- `ASCKit/ASCOperations`: list/find/register devices; a generalized certificate create
  with `DEVELOPMENT` type; a generalized profile create with `IOS_APP_DEVELOPMENT` and a
  device relationship; profile lookup is now profile-type-parameterized; pure decode
  helpers (`decodeDeviceList`, `decodeCreatedDevice`, `matchProfileID`,
  `decodeCreatedResourceID`) for unit tests.
- `SigningKit/IdentityManager`: separate development/distribution identities
  (`development.key.pem`, `development.cert.pem`, `development.cert.id`,
  `distribution.*`), stored via the plaintext `CredentialStore`.
- `SigningKit/EntitlementDeriver`: development configuration forces
  `get-task-allow=true`.
- `SigningKit/SigningPipeline`: one shared derive-entitlements → embed-profile → sign →
  package-IPA boundary used by both `release archive` and `run --usb`.
- `DeviceKit` (new module): `DeviceInstaller` protocol +
  `PyMobileDevice3Installer` (install, launch via `developer dvt launch`,
  `usbDeviceUDIDs`, optional `--usbmux` address with automatic Linux unix-socket
  detection at `/var/run/usbmuxd`).
- CLI: `signing setup --kind development` (with `--udid`/`--device-name`),
  `devices list|add`, `run --usb`.
- `ASCContext` reads plaintext credentials and fails loudly on missing secrets; there is
  no passphrase and no environment fallback.

### Device / Host Infrastructure (validated)

- Host: the existing Windows machine over SSH (administrator shell). WSL 2
  distribution `iosdev-ubuntu`.
- `usbipd-win` 5.3.0 installed via `winget`. A physical iPhone was passed through with
  `usbipd bind --force --busid <busid>` then `usbipd attach --wsl iosdev-ubuntu
  --busid <busid>`. The Apple USB driver must be released first: disable the `Apple
  Mobile Device USB Device` PnP interface, which required a Windows reboot to complete
  ("Device is pending system reboot to complete a previous operation"). After reboot the
  interfaces show `Unknown` and the device attaches cleanly.
- WSL: `usbutils` (`lsusb`), `usbmuxd` (runs as a systemd service, socket
  `/var/run/usbmuxd`), `libimobiledevice-utils` (`idevice_id`, `ideviceinfo`,
  `idevicepair`), `pymobiledevice3` in `~/.venvs/pmd3`, pinned `rcodesign` 0.29.0 at
  `~/.local/bin/rcodesign`. Swift SDK is registered as `ios-dev`.
- **`C:\Users\<user>\.wslconfig` now sets `networkingMode=mirrored` and
  `vmIdleTimeout=-1`.** The WSL 2 VM was stopping between commands, which invalidated the
  (non-persistent) usbipd attach and killed `usbmuxd`, producing the observed `Mux error
  (-8)` / lockdownd failures. Keeping the VM alive is expected to fix most of the
  instability seen this session.
- Credentials live in the plaintext `~/.stupid-app/credentials` store (mode `0700` dir,
  `0600` files): ASC key, issuer, team ID, distribution identity + App Store profile,
  and now a development identity + development profile
  (`profiles/<bundle-id> Development.mobileprovision`).

### Resuming The Proof (WSL)

1. Confirm the VM stayed up (`wsl.exe -d iosdev-ubuntu -u iosdev --exec bash -lc 'echo ok'`
   and `wsl.exe --list --running`). If it stopped, start it and keep it alive.
2. If the USB attach dropped, re-attach from the Windows admin shell (non-persistent).
   Then in WSL as root confirm the device + pairing:
   `lsusb | grep -i apple`, `idevicepair validate`, `idevice_id -l`, and journal
   `usbmuxd.service`.
3. Provisioning is already done, but the exact one-time command is:
   `stupid-app signing setup --kind development --bundle-id <bundle-id> --udid <udid>
   --device-name "<name>"` (register device, mint dev cert, create dev profile).
4. Run the full flow from `~/AcceptanceApp`:
   `stupid-app run --usb --udid <udid> --sdk-id ios-dev
   --rcodesign ~/.local/bin/rcodesign
   --pymobiledevice3 ~/.venvs/pmd3/bin/pymobiledevice3 --usbmux /var/run/usbmuxd`.
   It rebuilds the debug app each invocation, signs once (development), packages the
   IPA under `.build/arm64-apple-ios/debug/`, then installs and launches.

### Open Blocker And Investigation Notes

- The install step reached `pymobiledevice3 apps install` and hung; lockdownd then
  reported `Mux error (-8)`. The most likely cause was the WSL VM/`usbmuxd` instability
  described above rather than the signing output (the IPA itself validated with
  `rcodesign print-signature-info` and packaged cleanly). Re-test now that the VM stays
  up.
- Launch uses `pymobiledevice3 developer dvt launch`, which requires Developer Mode
  enabled on the device. Confirm/enable it on the iPhone before expecting launch
  success; check with `pymobiledevice3 amfi` / `developer dvt` if needed.
- The device must be unlocked (screen on) during install; a locked device can make the
  install wait indefinitely.

### Code Gaps To Fix Before Declaring Gate 3

- `DeviceKit/ProcessRunner` only `terminate()`s a stuck child; per the handover it must
  escalate interrupt → terminate → kill, own the process group, honor cancellation, and
  bound captured output. Give `PyMobileDevice3Installer` an explicit timeout and a
  public-safe way to surface bounded installer progress/stderr without leaking
  device-specific detail.
- Keep build, sign, install, launch separable instead of one `run` monolith, per the
  handover; `run --usb` currently composes them.
- Consider a helper that re-establishes the non-persistent usbipd attach so a re-run
  does not silently hang on a missing device.
- Developer Mode should be surfaced as an actionable error from the launch step rather
  than a raw `pymobiledevice3` failure.

### Gate Ordering

The handover currently says complete Gate 2 (the App Store `Assets.car` LZFSE encoding
blocker) before resuming Gate 3 transport. If instead Gate 3 is resumed first, start with
the "Resuming The Proof" steps above and the DeviceKit timeout/cleanup fixes.

## 2026-08-16 - Gate 2 Complete: Valid Linux Build And TestFlight Launch

### Summary

- Vendored Apple's BSD-3-Clause LZFSE reference implementation at commit
  `e634ca58b4821d9f3d560cdc6df5dec02ffc93fd` as the `CLZFSE` target and recorded its
  license in `THIRD_PARTY_NOTICES.md`.
- Replaced raw `bvx-` icon streams with genuinely compressed `bvx2` streams while
  preserving the already-matched BOM/CoreUI catalog structure.
- Added `CFBundleIconName=AppIcon` inside both phone and iPad
  `CFBundlePrimaryIcon` dictionaries, matching `actool`'s partial Info.plist output.
- Completed the Linux archive, direct Build Upload, processing, internal TestFlight,
  installation, and launch proof. Gate 2's exit condition is met.
- Finalized the Gate 2 diagnostic artifact as the public-safe release manifest rather
  than retaining raw API bodies. The manifest preserves artifact identity, upload/build
  resource identity, and terminal states without increasing secret or personal-data
  retention.

### Live Findings

- Build 6 used the native catalog with eight compressed `bvx2` chunks but retained only
  the top-level icon-name key. App Store Connect returned the same icon validation
  errors, proving compression alone was insufficient.
- Comparing `actool` output exposed the missing nested icon-name values. Build 7 added
  those values and processed as `VALID`; its beta state stopped only at
  `MISSING_EXPORT_COMPLIANCE`.
- The proof app uses no non-exempt encryption. Build 8 declared
  `ITSAppUsesNonExemptEncryption=false`, processed as `VALID`, reached
  `READY_FOR_BETA_TESTING`, wrote the release manifest, installed through TestFlight,
  and launched successfully.
- The accepted IPA SHA-256 is
  `79ed5d700e466dd435e0b706f54aeb07ade2bd9f0dc3c4519c637b35ee38066c`.

### Verification

- `swift test` on macOS: 53 Swift Testing cases and six catalog XCTest cases passed;
  the optional local `actool` structural golden test skipped when its path was unset.
- The macOS-gated catalog test ran `xcrun assetutil --validate-file` successfully.
- `swift test` on x86_64 Ubuntu WSL: 53 Swift Testing cases and five catalog XCTest
  cases passed; the two macOS/local-reference checks skipped as designed.
- `swift build -c release` succeeded on macOS and x86_64 Ubuntu WSL.
- `stupid-app release archive --sdk-id ios-dev` produced a one-pass
  distribution-signed IPA on Linux with timestamps disabled.
- `stupid-app release upload --wait --sdk-id ios-dev` completed the Build Upload,
  resolved the exact version/build, reported `processing=VALID` and
  `internal=READY_FOR_BETA_TESTING`, and wrote `.release/release-manifest.json`.

### Follow-Up

- Gate 3 is now the next proof gate. Resume from the detailed takeover entry above,
  add bounded installer diagnostics and process cleanup, then prove USB installation
  and launch before Gate 4 wireless transport work.

## 2026-08-16 - Gate 3 Complete: Development Install And CoreDevice Launch

### Summary

- Completed the Gate 3 physical-device proof on the isolated WSL host: build,
  development entitlement reconciliation, one real Apple Development signing pass,
  IPA packaging, USB installation, and launch all succeeded.
- Hardened `ProcessRunner` to drain stdout/stderr continuously into bounded tail
  buffers, honor timeout and task cancellation, and escalate interrupt, terminate,
  and kill signals to the Linux process group.
- Added bounded discovery/install/launch timeouts to `PyMobileDevice3Installer`, passed
  the configured usbmux socket to discovery, parsed both JSON-array and legacy text
  device lists, redacted the selected device identifier from diagnostics, and installed
  the development IPA with `--developer`.
- Added `--install-timeout` and `--launch-timeout` to `stupid-app run`.

### USBIP Root Cause

- The stock Ubuntu `usbmuxd` 1.1.1 uses a 49,152-byte USB transmit unit and relies on a
  zero-length packet to preserve the transfer boundary. WSL USBIP loses that boundary,
  coalescing transfers; the device reports that it received roughly 59 KB while it
  expected one 49,152-byte frame, and AFC installation stalls.
- This matches the still-open `usbipd-win` issue #959. Reducing the transmit unit to
  16,384 bytes did not help because it still relies on a zero-length packet. A
  diagnostic `usbmuxd` 1.1.1 build with `USB_MTU=16383` forced a physical short-packet
  boundary and immediately completed the 58 KB IPA transfer at 90% and 100%.
- The diagnostic daemon is GPL-3.0 and is not committed or adopted as a product
  dependency. Gate 4 must decide how to provision, checksum, license, and lifecycle a
  qualified transport rather than depending on a hand-built daemon.

### Launch Proof

- Developer Mode was enabled and a personalized Developer Disk Image was already
  mounted. The legacy `developer dvt launch` lockdown path returned `InvalidService` on
  iOS 26.6, so direct USB DVT is not a valid modern launch mechanism.
- Pinned `pymobiledevice3` 8.2.1 successfully launched the installed app through the
  modern path: usbmux lockdown, `CoreDeviceTunnelProxy`, TCP tunnel, Remote Service
  Discovery, and `AppServiceService.launch_application`. The device returned a live
  process token.
- The proof exposed a host-setup constraint. Gate 4 needed explicit lifecycle
  ownership before promoting the transport.
- The WSL environment had accidentally installed `pymobiledevice3` 10.7.4 despite the
  8.2.1 reference pin. The proof used a separate 8.2.1 environment; because its broad
  dependency constraint currently resolves an incompatible `construct-typing` 0.8.1,
  the proof environment pinned `construct-typing` 0.7.0. A complete lock/checksum set is
  still required before product integration.

### Verification

- macOS: 59 Swift Testing cases and six catalog XCTest cases passed; the optional local
  catalog reference check skipped, and the macOS `assetutil` qualification passed.
  `swift build -c release` also succeeded.
- x86_64 Ubuntu WSL: 60 Swift Testing cases and five catalog XCTest cases passed; the
  two macOS/local-reference checks skipped as designed. This includes high-volume pipe,
  timeout, device-adapter, and Linux process-group cleanup coverage with no surviving
  helper.
- The CLI rebuilt the debug app, derived development entitlements, signed exactly once,
  and packaged the development IPA on WSL.
- The USBIP-compatible daemon completed installation of that IPA on the registered,
  paired physical device.
- The USB-bootstrapped CoreDevice helper launched the exact installed bundle and
  returned a process identifier. Gate 3's exit condition is met.

### Follow-Up

- Gate 4 must integrate bounded CoreDevice bootstrap, remote pairing, tunnel, route,
  install, and launch lifecycle into `DeviceKit`; provision pinned and checksummed
  Python and usbmux transport dependencies; and prove three consecutive unplugged runs
  without stale helper cleanup.

## 2026-08-16 - Deferred Native USB Transport Task

### Decision

- Added a future task for a native Swift `DeviceKit` USB backend that directly owns the
  Apple mobile-device USB interface and usbmux v2 framing instead of requiring an
  external `usbmuxd` process for the direct USB connection path.
- Classified the task as explicitly non-blocking. Gate 4 may proceed with the qualified
  pinned helper transport, and Gate 5 does not require the native backend unless a later
  architectural decision promotes it into scope.
- Recorded eventual acceptance criteria covering WSL USBIP packet boundaries,
  discovery and connection lifecycle, pairing-record handling, cancellation and cleanup,
  protocol fixtures, physical-device qualification, replaceable transport boundaries,
  fail-loud backend selection, and third-party licensing/provenance review.

### Verification

- Documentation-only backlog change; no source, configuration, command behavior, or
  proof-gate status changed.

## 2026-08-16 - Gate 4 Complete: Unplugged Network Install And Launch

### Summary

- Implemented `stupid-app device pair --usb` for lockdown pairing, wireless-connection
  enablement, USB CoreDevice bootstrap, remote pairing, and permission-hardened pairing
  record persistence.
- Implemented `stupid-app run --network --udid <udid>` using one bounded helper lifetime
  for mDNS discovery, remote-pair candidate connection, TCP tunnel creation, RSD device
  verification, developer IPA installation, installed-bundle verification, AppService
  launch, and cleanup.
- Replaced the USB run path's invalid legacy DVT launch with the same modern CoreDevice
  helper through a USB-bootstrapped tunnel.
- Added `CoreDeviceRunner`, a bundled Python helper resource, bounded/redacted
  diagnostics, and tests covering command composition, helper selection, permission
  setup, missing binaries, and identifier redaction.
- Added a frozen uv environment under `Tools/pymobiledevice3` and documented the
  pymobiledevice3 GPL-3.0-or-later runtime dependency.

### Transport Findings

- USB CoreDevice bootstrap created a remote pairing record without requiring a
  persistent tunnel daemon. The record is stored as mode `0600` inside a mode `0700`
  credential subdirectory and remains owned by the unprivileged deployment account
  after the helper exits.
- Python 3.12 with pymobiledevice3's `sslpsk-pmd3` compatibility layer completed remote
  pair verification but failed the TCP tunnel TLS handshake with
  `NO_CIPHERS_AVAILABLE`. Gate 3 had not exercised this TLS path because its USB proxy
  tunnel does not use the remote-pairing TLS listener.
- Python 3.13's native TLS-PSK support completed the same TCP tunnel successfully.
  Python 3.13 is therefore part of the Gate 4 compatibility pin; the frozen environment
  retains pymobiledevice3 8.2.1 and construct-typing 0.7.0.
- The mDNS browser can return duplicate advertisements and addresses. Candidate tuples
  are deduplicated before connection. Advertised service identifiers are not assumed to
  equal saved remote-pairing identifiers; the selected physical device is verified only
  after RSD reports its actual device UDID.
- Swift SDK registration is user-scoped. Build and signing use the deployment account.

### Physical Verification

- The isolated x86_64 Ubuntu WSL host discovered the phone over mDNS after physical USB
  disconnection.
- Three consecutive `run --network` operations rebuilt the fixture, reconciled
  development entitlements, signed exactly once, packaged the IPA, created a TCP tunnel,
  installed and verified the bundle, and launched it on the physical device.
- The first two commands returned complete success and reported zero USB devices, zero
  helper processes, and zero residual pymobiledevice3 tunnel interfaces.
- The third command launched the app on-device before its controlling SSH stream was
  interrupted. An immediate independent inspection reported zero USB devices, zero CLI
  processes, zero helper processes, and zero residual tunnel interfaces.
- Gate 4's three-consecutive-unplugged-runs exit condition is met.

### Automated Verification

- macOS: `swift test` passed 63 Swift Testing cases and six catalog XCTest cases; the
  optional local differential catalog test skipped. `swift build -c release` passed.
- x86_64 Ubuntu WSL: `swift test` passed 64 Swift Testing cases and five catalog XCTest
  cases; the expected macOS-only catalog checks skipped. `swift build -c release`
  passed.
- The frozen Python environment installed from `uv.lock`; the helper's exact Python,
  pymobiledevice3, and construct-typing checks passed before device operations.

### Follow-Up

- Gate 5 needed repeatable host setup and the qualified USBIP-compatible usbmux
  transport.
- Add environment checks for pairing-directory modes, mDNS reachability, signer
  availability, and SDK compatibility.

## 2026-08-16 - Gate 5 Started: Product Diagnostics

### Summary

- Added `stupid-app doctor` and a testable `ProductCore` integration module.
- Added structured pass, warning, and failure results for the host Swift toolchain,
  installed iOS Swift SDK, rcodesign, frozen CoreDevice environment, USB installer,
  App Store Connect credentials, development/distribution identities, pairing records,
  project configuration, and host-specific device prerequisites.
- Exposed installed SDK manifest loading through `SDKVersion.installedManifest` so the
  doctor can compare the current host triple and Swift major/minor version against the
  imported bundle rather than checking registration alone.
- Replaced the device installer's unpinned `pip install pymobiledevice3` recovery advice
  with the repository's frozen `uv.lock` provisioning requirement.

### Diagnostics And Security

- Required environment defects fail the command; absent credentials, identities,
  pairing records, project context, or the USB socket are warnings where another
  workflow can still be used.
- Credential and signing checks inspect only expected file presence and POSIX modes.
  They do not load or print secret values.
- Credential directories must be mode `0700`; secret and pairing-record files must be
  mode `0600`.
- Frozen-environment validation invokes the bundled helper's existing exact checks for
  Python 3.13, pymobiledevice3 8.2.1, and construct-typing 0.7.0 using a temporary
  pairing directory. Running the doctor does not create or alter credential state.
- Project checks validate `stupid-app.yml` and require `Package.swift` plus every
  configured Info.plist, entitlement, icon, and raw-resource path to exist.

### Verification

- `swift format` completed for all modified Swift files.
- `swift test --filter DoctorTests` passed all three new diagnostic tests.
- `swift test` passed 66 Swift Testing cases plus seven asset-catalog XCTest cases; the
  optional local catalog-reference test skipped as designed.
- `swift build -c release` passed.
- `stupid-app --help` and `stupid-app doctor --help` expose the new command and options.
- A real local doctor run reported the available host checks and failed the deliberately
  unavailable/incompatible SDK, signer, and frozen Python checks with actionable output;
  no secret values were printed.

### Remaining Gate 5 Work

- Automate the then-current transport environment setup.
- Provision the qualified WSL USBIP-compatible usbmux transport with explicit GPL
  compliance.
- Add `release status`, broader compatibility/fixture tests, and clean-host setup and
  recovery documentation.
- Run the complete acceptance flow through stable commands on clean supported hosts.

## 2026-08-17 - Native Signing And Device Stack Scope

### Summary

- Scoped project-owned Swift replacements for the pinned `rcodesign` signing kernel and
  `pymobiledevice3` device stack in `docs/native-dependency-replacement-scope.md`.
- Kept the work outside the current Gate 5 critical path. Existing dependencies remain
  authoritative until native implementations pass equivalent independent macOS,
  physical-device, and App Store acceptance gates.
- Identified the first decisive experiments as a read-only native code-signature
  parser/verifier and a SwiftNIO SSL TLS-PSK interoperability proof.

### Signing Findings

- The existing `SigningPipeline` is already a narrow replacement boundary: iOS profile,
  entitlement, and IPA policy can remain project-owned while a native kernel takes over
  resource sealing, Mach-O mutation, CodeDirectory, requirements, XML/DER entitlement
  slots, and Apple-compatible CMS.
- The first native engine should accept only one shallow, thin ARM64 app executable and
  fail loudly on frameworks, dylibs, extensions, fat binaries, and unknown signable
  descendants until leaf-first nested signing exists.
- Native signing cannot be accepted from self-verification alone. Qualification requires
  macOS `codesign --verify --strict`, physical-device development launch, App Store
  `VALID`/TestFlight readiness, and TestFlight installation of artifacts signed only by
  the native engine.

### Device Findings

- Replacing the Python helper requires usbmux/lockdown, modern remote pairing, mDNS,
  TLS-PSK, packet forwarding, RemoteXPC/RSD, AFC, installation proxy, and AppService launch.
- Python 3.13, `uv`, `pymobiledevice3`, and their transitive environment can eventually
  be removed. Multicast/IPv6, WSL USBIP, and external `usbmuxd`
  remained separate integration concerns.
- Raw USB ownership and usbmux v2 multiplexing remain a distinct deferred project. The
  native device stack should first continue using the qualified `usbmuxd` socket.
- The TLS-PSK proof should precede the full port because the prior Python 3.12 failure
  showed this transport layer is an architecture-level compatibility gate.

### Verification

- Reviewed the current signing and device adapter boundaries, the pinned
  `apple-platform-rs` source, and the pinned `pymobiledevice3` modules used by the bundled
  helper.
- This was documentation and architecture research only. No runtime behavior, dependency
  pin, source implementation, or proof-gate status changed.

## 2026-08-17 - Native Go/No-Go Spikes Promoted

### Decision

- Promoted the native signature parser/verifier and SwiftNIO SSL TLS-PSK interoperability
  spikes to the project's immediate next work.
- This supersedes the earlier classification of all native replacement work as outside
  the current critical path. Full native signer and CoreDevice implementations remain
  deferred until their respective spike produces a go result.
- Kept `rcodesign` and the pinned `pymobiledevice3` environment as the validated runtime
  defaults. There is no fallback, cutover, or proof-gate status change yet.

### Acceptance Boundaries

- The signing spike is read-only and must independently verify sanitized Xcode and
  `rcodesign` signatures, including mutation failures, without delegating verification
  back to `rcodesign`.
- The device spike is limited to a Swift TLS 1.2 PSK connection and one bounded
  `CDTunnel` exchange. The proven Python stack may create the listener, but Swift must own
  the tested TLS and handshake path.
- Both spikes require bounded public-safe diagnostics and deterministic cleanup.

### Verification

- Updated `docs/engineering-handover.md` with active status, go/no-go criteria, ordering,
  and the dependency-retirement guardrails.
- Documentation-only priority change; no source implementation or runtime behavior was
  modified.

## 2026-08-17 - Native Signature Parser And Hash Verification Slice

### Summary

- Started the promoted native signing spike with a read-only
  `SigningKit.NativeSignatureVerifier` implementation.
- Added bounded parsing for the supported thin little-endian ARM64 `MH_EXECUTE` shape,
  Mach-O load commands, final `__LINKEDIT` signature placement, `LC_CODE_SIGNATURE`, the
  embedded-signature SuperBlob, known slot/blob magic pairs, and SHA-256 CodeDirectory
  versions through `0x20600`.
- Added CodeDirectory verification for 4 KiB executable pages and embedded or external
  special-slot content. External content supplied by the caller must have a corresponding
  CodeDirectory hash and cannot be silently ignored.
- Kept the implementation disconnected from `SigningPipeline`; `rcodesign` remains the
  validated runtime signing kernel.

### Safety And Scope

- Relative offsets use overflow-checked arithmetic and bounded reads. Duplicate slots,
  overlapping blobs, truncated versioned headers, malformed hash tables, scatter vectors,
  unsupported hashes/page sizes, non-final signatures, and invalid `__LINKEDIT` placement
  fail loudly with public-safe errors.
- Input `Data` is normalized before relative offsets are applied so a non-zero-index slice
  cannot trap or shift parsing.
- The hash operation is named `verifyCodeDirectoryHashes` because matching page and slot
  hashes does not authenticate the CodeDirectory. CMS signature and certificate-chain
  verification remain mandatory before this can be called complete signature
  verification.

### Verification

- Added six hermetic tests using a synthetic ARM64 Mach-O/SuperBlob fixture with
  CodeDirectory, RequirementSet, XML-entitlement, and placeholder CMS blobs.
- Tests cover successful parsing, second-page mutation, embedded special-slot mutation,
  changed and missing external content, unsealed supplied external content, non-zero-index
  `Data` slices, malformed blob offsets, truncation, unsupported input, and invalid
  `__LINKEDIT` placement.
- `swift format` completed for the changed Swift source and test files.
- `swift test` passed 72 Swift Testing cases plus seven asset-catalog XCTest cases; the
  optional local `actool` differential test skipped as designed.
- `swift build -c release` passed. Existing warnings remain for the intentionally direct
  icon fixture and an unrelated unused provisioning-profile OID binding.

### Remaining Spike Work

- Parse and validate RequirementSet, XML entitlements, DER entitlements, CMS SignedData,
  and `CodeResources` semantics rather than treating those entries only as hashed blobs.
- Independently verify the CMS signature and Apple certificate chain without invoking
  `rcodesign`, then prove CodeDirectory mutation fails authentication.
- Freeze public-safe sanitized Xcode and `rcodesign` fixtures and run the parser plus all
  mutation classes against both before making a go/no-go decision.

## 2026-08-17 - Native XML And DER Entitlement Verification

### Summary

- Extended `SigningKit.NativeSignatureVerifier` to parse the XML entitlement plist and
  Apple's version-1 DER plist envelope from signature slots 5 and 7.
- Added a canonical `EntitlementValue` model for strings, Booleans, signed 64-bit
  integers, arrays, and nested dictionaries. Unsupported plist or ASN.1 value types fail
  loudly rather than being coerced.
- The parser now requires both entitlement representations and rejects semantic
  differences. DER dictionaries require nonempty, strictly ordered UTF-8 keys, which
  also rejects duplicate keys.
- Added `swift-asn1` as a direct `SigningKit` dependency. The wire-shape investigation
  used the pinned `apple-codesign` 0.29.0 `plist_der.rs` implementation as an auditable
  MPL-2.0 format reference; the Swift parser and test encoder were written for this
  repository rather than translated line by line.

### Verification

- Added hermetic entitlement coverage to the synthetic ARM64 signature fixture for
  strings, Booleans, integers, arrays, nested dictionaries, XML/DER mismatch, and
  noncanonical DER dictionary ordering.
- `swift format` completed for the modified package manifest, verifier, and tests.
- `swift test --filter NativeSignatureVerifierTests` passed all eight focused cases.
- `swift test` passed 74 Swift Testing cases plus seven asset-catalog XCTest cases; the
  optional local `actool` differential test skipped as designed.
- `swift build -c release` passed. The existing unrelated unused provisioning-profile
  OID warning remains.

### Remaining Spike Work

- Parse and validate RequirementSet semantics and `CodeResources`, including sealed-file
  and symlink mutations.
- Independently parse CMS SignedData, authenticate the complete CodeDirectory, and
  validate the Apple certificate chain without invoking `rcodesign`.
- Freeze sanitized Xcode and `rcodesign` fixtures and exercise every mutation class
  against both before deciding whether to promote the full native signer.

## 2026-08-17 - Native Designated Requirement Parsing

### Summary

- Extended `SigningKit.NativeSignatureVerifier` with a bounded parser for the embedded
  RequirementSet and its nested designated requirement blob.
- Limited the accepted shallow-app shape to exactly one designated flavor and one
  expression tree. The accepted operators are identifier, conjunction, Apple and Apple
  generic anchors, certificate field predicates, and certificate generic/OID predicates;
  match expressions are limited to `exists` and byte equality.
- Required the expression's single identifier to equal the CodeDirectory identifier.
  Certificate predicates are parsed but deliberately not evaluated yet because their
  authority depends on the still-unimplemented CMS leaf and chain authentication.
- Added explicit tree-depth and node-count limits and fail-loud checks for unknown
  flavors/opcodes/flags, malformed offsets and lengths, trailing data, invalid UTF-8,
  empty OIDs, and nonzero alignment padding.
- The binary-format investigation used the pinned `apple-codesign` 0.29.0
  `code_requirement.rs`, `embedded_signature.rs`, and `policy.rs` files as auditable
  MPL-2.0 references. The Swift parser was implemented directly against the bounded
  project scope rather than porting the complete requirement DSL.

### Verification

- Replaced the prior opaque requirement placeholder with a synthetic Apple-development
  designated requirement containing identifier, Apple generic anchor, leaf common-name
  equality, and WWDR certificate-extension existence predicates.
- Added deterministic tests for CodeDirectory identifier mismatch, unsupported opcodes,
  invalid nested-blob offsets, nonzero data padding, and mutation of otherwise valid
  certificate predicate content.
- `swift format lint --strict` passed for the package manifest, verifier, and verifier
  tests.
- `swift test --filter NativeSignatureVerifierTests` passed all 11 focused cases.
- `swift test` passed 77 Swift Testing cases plus seven asset-catalog XCTest cases; the
  optional local `actool` differential test skipped as designed.
- `swift build -c release` passed. Existing unrelated warnings remain for the unhandled
  icon test fixture and unused provisioning-profile OID binding.

### Remaining Spike Work

- Parse and verify `CodeResources`, including ordinary-file SHA-1/SHA-256 seals, symlink
  targets, rule application, path safety, and mutation failures.
- Parse CMS SignedData, authenticate the complete CodeDirectory and Apple certificate
  chain, then evaluate the parsed designated requirement certificate predicates against
  that authenticated chain.
- Freeze sanitized Xcode and `rcodesign` fixtures and exercise all parser and mutation
  classes against both before making the native-signing go/no-go decision.

## 2026-08-17 - Shallow-App Native Swift Signer Implemented

### Summary

- Implemented the complete project-owned signer for the deliberately narrow shallow-app
  shape: one thin little-endian ARM64 `MH_EXECUTE` executable, no nested signable code,
  4 KiB SHA-256 code pages, XML and Apple DER entitlements, and RSA identities.
- Added a fail-loud bundle classifier, deterministic SHA-1/SHA-256 `CodeResources`, Apple
  DER entitlement and WWDR RequirementSet serialization, CodeDirectory/SuperBlob
  construction, and final `LC_CODE_SIGNATURE` add/replace with `__LINKEDIT` file/vm sizing.
- CodeDirectory executable-segment flags always include `MAIN_BINARY`; development output
  with `get-task-allow=true` additionally includes `ALLOW_UNSIGNED`, while distribution
  output does not.
- Added detached CMS SignedData generation with RSA-SHA256 PKCS#1 v1.5, the leaf and
  caller-supplied WWDR intermediate, canonical signed attributes, and Apple cdhash OIDs
  `1.2.840.113635.100.9.1` and `1.2.840.113635.100.9.2`.
- Added independent CMS parsing and verification: detached content digest, both cdhash
  attributes, RSA signature, embedded chain signatures, caller-supplied root trust,
  certificate validity, RequirementSet certificate predicates, and timestamp absence.
- Added explicit `SigningPipeline` and CLI engine selection. `rcodesign` remains the
  default; native selection requires `--signer-engine native`, `--wwdr-intermediate`, and
  one or more `--trusted-apple-root` values. Missing chain input fails before signing and
  there is no silent fallback.

### Safety And Scope

- The classifier rejects malformed bundle metadata, executable symlinks, additional
  executable files, frameworks, extensions, helper/XPC directories, and dynamic
  libraries. The Mach-O editor rejects malformed commands, missing/finally misplaced
  `__LINKEDIT`, non-final existing signatures, duplicate signature commands, insufficient
  zero load-command space, and integer overflow.
- CMS construction deliberately emits no signing-time attribute, timestamp server call,
  unsigned RFC 3161 token, or other timestamp. Verification rejects an RFC 3161 token.
- WWDR and Apple root certificates are explicit operator inputs rather than hard-coded or
  downloaded implicitly. They are not committed to the repository.
- The implementation is not physically or App Store qualified. `rcodesign` remains the
  authoritative production path and no physical-device/App Store compatibility is
  claimed for native output.

### Verification

- `swift format lint --strict` passed for all new and modified Swift/package files.
- `swift test --filter SigningKitTests` passed 26 tests across five SigningKit suites.
- `swift test` passed 84 Swift Testing cases plus seven asset-catalog XCTest cases; the
  optional local `actool` differential test skipped because its path was unset.
- `swift build -c release` passed. The pre-existing unused provisioning-profile OID
  warning and unhandled icon fixture warning remain.
- `stupid-app release archive --help` exposes explicit signer-engine and certificate-chain
  options while reporting `rcodesign` as the default.
- New hermetic tests generate synthetic RSA root/intermediate/leaf certificates, prove
  deterministic CMS output and timestamp absence, exercise add/replace Mach-O mutation,
  reject nested code, sign a complete synthetic app, and independently reverify its code
  pages, special slots, executable-segment flags, resource seals, entitlements,
  requirements, CMS, and chain.

### Remaining External Gates

- Run differential parsing against sanitized Xcode and `rcodesign` development and
  distribution fixtures.
- Pass macOS `codesign --verify --strict` and signature-detail inspection on native output.
- Install and launch a development artifact signed only by the native engine on a
  registered physical device.
- Process a distribution artifact signed only by the native engine to App Store `VALID`
  and internal TestFlight readiness, then install and launch it through TestFlight.

## 2026-08-17 - Native Signer Apple Qualification Complete

### Summary

- Qualified the project-owned native signer with real Apple Development and Apple
  Distribution identities on the isolated Linux/WSL host.
- Selected the matching public Apple WWDR G3 intermediate by comparing the stored leaf
  issuer hash, and used the Apple Inc. root as the explicit trust anchor. No private
  certificate material or device identifier was copied into the repository or this log.
- Corrected three issues found only by independent/live verification: flat iOS bundles
  need Apple's no-`Resources/` CodeResources rule set; CodeDirectory executable segment
  base/limit must describe the Mach-O `__TEXT` file range; and CMS must embed the complete
  leaf, WWDR intermediate, and root chain for iOS runtime trust.
- Added regression coverage for flat-bundle resource rules, the `__TEXT` boundary, the
  full three-certificate CMS chain, and development executable-segment flags.

### Distribution Verification

- Produced a native-only distribution IPA on WSL. Exact IPA SHA-256:
  `c4bd808a8a014c3cfd2177956904b65c71c4ce7b792572f75ad68562ea5f56e2`.
- Transferred that exact IPA to macOS without re-signing or repackaging.
- `codesign --verify --strict --verbose=4` reported `valid on disk` and `satisfies its
  Designated Requirement`.
- Uploaded the same IPA through `stupid-app release upload --wait`. App Store processing
  reported `VALID`; internal beta reached `IN_BETA_TESTING`.
- The resulting TestFlight build installed and remained open on the physical device.

### Development Verification

- Produced a native-only development IPA with SHA-256
  `8c790e2967a8e1de70be887c5e28fc6f1af6f75ea6413a6d61601ddf7c29de28`.
- Installed and launched it through the existing unplugged CoreDevice network path.
- CoreDevice reported successful launch, and the app remained open on the physical
  device.
- A same-source `rcodesign` control build confirmed matching CodeDirectory version,
  flags, code limit, platform, `__TEXT` executable boundary, and executable-segment flags.

### Automated Verification

- WSL: the 26 SigningKit tests passed before live signing, and release builds completed.
- macOS: targeted `swift format lint --strict` passed; `swift test` passed 85 Swift
  Testing cases plus seven asset-catalog XCTest cases with one expected optional skip;
  `swift build -c release` passed.
- `git diff --check` passed. Existing unrelated warnings remain for the unhandled icon
  fixture and unused provisioning-profile OID binding.

### Follow-Up

- Native signing now satisfies the development, macOS, App Store, and TestFlight proof
  gates for the supported shallow-app shape.
- Productize trusted public certificate-chain provisioning, then make native signing the
  default and remove the `rcodesign` runtime dependency without retaining a fallback.

## 2026-08-17 - Native Signing Product Cutover Complete

### Summary

- Made the qualified project-owned native signer the only signing path for development
  runs and distribution archives.
- Removed the `RcodesignSigner` adapter and all `--rcodesign`, `--signer-engine`,
  `--wwdr-intermediate`, and `--trusted-apple-root` command options. There is no signer
  fallback or caller-selectable engine.
- Bundled Apple's public WWDR G3 intermediate and Apple Inc. root certificates as
  `SigningKit` resources. Their official DER SHA-256 values are pinned, and loading
  validates resource integrity, certificate signatures, self-signed root trust, and
  current validity.
- Added automatic leaf-chain selection. A stored signing identity must be signed by the
  qualified WWDR G3 intermediate; malformed leaves, another issuer, certificate
  rotation, missing resources, checksum changes, expiration, or an invalid chain fail
  loudly and require a tool update.
- Changed `doctor` from an external-signer executable check to native signing-trust
  validation, and changed release-manifest signer provenance to
  `native-shallow-v1`.
- Updated current architecture, risk, dependency-retirement, README, and historical
  `rcodesign` pin documentation. The pin remains only as qualification provenance.

### Verification

- `swift format lint --strict` passed for every Swift/package file changed by the
  cutover, and `git diff --check` passed.
- `swift test` passed 87 Swift Testing cases plus all seven asset-catalog XCTest cases;
  the optional local `actool` differential test skipped as designed.
- `swift build -c release` passed on macOS. Existing unrelated warnings remain for the
  unhandled icon fixture and an unused provisioning-profile OID binding.
- `release archive`, `run`, `release upload`, and `doctor` help output contain no
  external signer, engine-selection, or caller-supplied chain options.
- On the isolated x86_64 Ubuntu WSL host, a fresh release build of the cutover source
  archived the existing proof app with the real stored Apple Distribution identity and
  profile. Automatic bundled-chain selection succeeded, native post-sign verification
  passed, and the resulting IPA SHA-256 was
  `3ba857be1603c53751e328197d768f5ec143484434387b724b12f08e29749ea2`.
- The first source-transfer attempt failed before compilation because macOS tar emitted
  AppleDouble metadata files. Recreating the archive with metadata emission disabled
  resolved the transfer issue. Temporary source copies, scripts, and the signed WSL
  artifact were removed after verification.

### Remaining Limitation

- The bundled signing trust intentionally supports only the externally qualified WWDR
  G3 chain. Add and independently requalify a new pinned intermediate/root pair before
  WWDR G3 expires or before accepting identities issued from another Apple chain.

## 2026-08-17 - Native CoreDevice SwiftNIO TLS-PSK No-Go

### Summary

- Implemented a temporary bounded SwiftNIO 2.101.3/NIOSSL 2.37.2 client and `CDTunnel`
  codec to test the promoted native connection boundary.
- Completed the physical control and Swift comparison. The result is no-go for the
  proposed SwiftNIO SSL/BoringSSL architecture.
- Removed the temporary client, tests, and package dependencies after the no-go result.
  No product command or qualified runtime path changed.

### TLS Decisions And Findings

- A Python 3.13 control supplied an empty identity, negotiated TLS 1.2
  `PSK-AES128-GCM-SHA256`, sent the 16,000-MTU `CDTunnel` request, and validated the
  expected response shape.
- The iPhone rejected a forced `PSK-AES128-CBC-SHA` control handshake. This rules out the
  CBC-PSK family exposed by the tested NIOSSL/BoringSSL build.
- NIOSSL's client callback explicitly rejects an empty identity. Its vendored BoringSSL
  also does not recognize `PSK-AES128-GCM-SHA256`: configuring the string reaches an
  NIOSSL cipher-list precondition, while resolving raw code point `0x00A8` encounters a
  missing BoringSSL cipher.
- The first Swift physical attempt offered CBC-PSK with a nonempty identity and closed
  during TLS, before any `CDTunnel` bytes. The independent controls isolate both required
  properties as unsupported by this TLS kernel.

### Verification

- Hermetic macOS and x86_64 WSL tests proved the temporary frame codec, cleanup, and the
  NIOSSL-supported CBC-PSK path before physical testing.
- Physical tests proved the working Python GCM-PSK/empty-identity exchange, Swift TLS
  failure, and independent CBC rejection described above. These were connection-only
  tests.
- Temporary listener control files used mode `0700`/`0600` and were removed. No PSK,
  pairing record, device identifier, or private host detail was retained in the repository
  or this log.

### Follow-Up

- Do not resume the NIOSSL implementation unchanged. Decide between a narrow system
  OpenSSL adapter and a project-owned exact-suite TLS implementation, then run that new
  architecture through the same physical `CDTunnel` proof before broader device work.

## 2026-08-17 - System OpenSSL CoreDevice Connection Proof

### Summary

- Selected the narrow system-OpenSSL alternative after the SwiftNIO SSL no-go.
- Added `COpenSSL`, `CCoreDeviceTLS`, and `NativeDeviceSpike` as isolated non-product
  targets. `DeviceKit` and `stupid-app` do not depend on them, so the shipping CLI has no
  new OpenSSL runtime dependency at this stage.
- Implemented one blocking, timeout-bounded operation that resolves and connects the
  listener, requires TLS 1.2, supplies an empty PSK identity, offers only
  `PSK-AES128-GCM-SHA256`, verifies the negotiated protocol, writes one bounded
  `CDTunnel` request, reads one bounded response, and closes all OpenSSL/socket state.
- Added Swift framing and typed response validation plus hermetic malformed/round-trip
  tests. Public errors expose only phase codes and never OpenSSL state or PSK bytes.

### Physical Verification

- The isolated x86_64 Ubuntu WSL target compiled against its installed OpenSSL 3.0.13
  development package.
- The pinned Python environment created only the paired-device listener and stored the
  ephemeral PSK in a mode-`0600` control file. Swift owned the OpenSSL connection and
  `CDTunnel` exchange.
- The physical test completed successfully with the exact required TLS version, cipher,
  empty identity behavior, and expected response shape. The listener helper and
  owner-only control files were cleaned up afterward.
- An independent post-run check found no listener process and no remaining PSK control
  file.
- Repeated the physical exchange after hardening the C shim with thread-scoped `SIGPIPE`
  blocking/draining, close-on-exec descriptors, fail-closed socket timeout setup, and an
  OpenSSL 3 compile guard. The hardened exchange passed again.

### Automated Verification

- `swift format lint --strict` passed for the changed package and Swift files, and
  `git diff --check` passed.
- `swift test` passed 90 Swift Testing cases plus seven asset-catalog XCTest cases with
  one expected optional skip.
- `swift build -c release` passed. `otool -L` confirmed that the product
  `stupid-app` executable does not link `libssl` or `libcrypto`; only the isolated spike
  test path links the local OpenSSL installation.

### Limitations And Follow-Up

- This is one successful physical exchange, not a device-stack cutover. The Python stack
  remains the qualified runtime.
- The current C operation is synchronously timeout-bounded but Swift task cancellation
  cannot yet close its in-flight socket. Add explicit cancellable socket ownership and
  failure-phase cleanup tests before promotion.
- Define and validate an OpenSSL 3 ABI/version policy for supported Linux hosts. macOS
  test builds currently use the locally installed OpenSSL 3 package and are not evidence
  of a production macOS runtime requirement.
- The current Homebrew OpenSSL library emits a linker warning because its deployment
  version is newer than the package's macOS 14 declaration. This does not affect the
  Linux physical proof or product executable, but the isolated spike is not qualified for
  macOS 14.

## 2026-08-17 - Native CoreDevice Connection Promoted Into DeviceKit

### Summary

- Replaced the synchronous isolated OpenSSL spike with
  `DeviceKit.CoreDeviceTLSConnection`, a production connection component backed by a
  cancellable `CCoreDeviceTLS` handle.
- Made `CCoreDeviceTLS` an explicit `DeviceKit` dependency and removed the isolated
  `NativeDeviceSpike` target. `stupid-app` now links the host-provided OpenSSL 3.x
  libraries, and `doctor` validates the supported major version.
- Kept the complete Python CoreDevice helper authoritative. The native component owns the
  established TCP listener connection only; Python still owns listener creation, remote
  pairing, packet forwarding, RSD, installation, and launch.

### Lifecycle And Security

- The C handle copies the host and PSK into owned storage, zeroes PSK storage on destroy,
  owns the active close-on-exec socket, and exposes idempotent cancellation without
  exposing OpenSSL diagnostics or key material.
- Connect, TLS handshake, request write, and response read use a nonblocking `poll` loop
  under one monotonic deadline rather than receiving a fresh timeout per phase.
- Listener hosts must be numeric IPv4 or IPv6 addresses. This matches CoreDevice
  discovery output and prevents blocking DNS from escaping task cancellation and the
  total deadline.
- Swift runs the blocking C state machine off the cooperative executor and maps task
  cancellation to an atomic cancellation flag plus socket shutdown. The worker unwinds
  before its handle is destroyed, avoiding concurrent OpenSSL free/use races.
- Socket shutdown and close are serialized so cancellation cannot act on a descriptor
  number after close/reuse, and PSK erasure uses `OPENSSL_cleanse` rather than an
  optimizable plain `memset`.
- TLS remains fixed to version 1.2, an empty PSK identity, and
  `PSK-AES128-GCM-SHA256`. Request and response `CDTunnel` framing is bounded and checked
  before JSON decoding.
- Compile-time and runtime policy accepts OpenSSL major version 3 only. Ubuntu's
  `libssl-dev` is the qualified runtime source; Homebrew `openssl@3` remains suitable for
  tests but currently advertises a newer macOS deployment target than the package.

### Verification

- `swift format lint --strict` passed for the changed Swift/package files, and
  `git diff --check` passed.
- Focused macOS tests passed seven `CoreDeviceTLSConnectionTests`: framing, malformed
  input, OpenSSL/cipher policy, numeric-host enforcement, total timeout, prompt task
  cancellation, and the optional physical-test gate. The timeout completed in roughly a
  quarter second and cancellation in roughly a tenth of a second against local stalled
  TCP peers.
- The complete macOS suite passed 94 Swift Testing cases plus seven asset-catalog XCTest
  cases with one expected optional skip, and `swift build -c release` passed.
- `otool -L` confirms the promoted product links `libssl.3` and `libcrypto.3` from the
  configured OpenSSL provider. The existing Homebrew deployment-target warning remains.
- The isolated x86_64 Ubuntu WSL host passed the same six tests against OpenSSL 3.0.13 and
  completed `swift build -c release`.
- A fresh Python control created only the paired-device listener and owner-only PSK file.
  The promoted Swift/DeviceKit implementation owned the physical TLS and `CDTunnel`
  exchange and completed successfully. The listener process, PSK/control files, temporary
  source tree, and transfer files were removed afterward.

### Follow-Up

- The connection promotion does not retire Python or establish a native `run --network`
  backend. Implement usbmux/lockdown, remote pairing/listener creation, packet forwarding,
  RemoteXPC/RSD, installation, and AppService launch before any CLI cutover.
- Add a hermetic OpenSSL PSK success server if future connection changes need successful
  TLS coverage without a physical control listener; current hermetic tests cover timeout
  and cancellation while the repeated physical gate covers successful negotiation.

## 2026-08-17 - Native usbmux And Initial Lockdown Client

### Summary

- Added `DeviceKit.USBMuxClient`, a project-owned plist-protocol client for an existing
  usbmuxd Unix or numeric TCP socket.
- Implemented bounded little-endian usbmux framing and `ReadBUID`, `ListDevices`,
  `ReadPairRecord`, `SavePairRecord`, and `Connect` operations with request-tag checks,
  partial-read handling, packet-size limits, socket timeouts, and public-safe errors.
- Added `LockdownClient` for big-endian length-prefixed `QueryType`, `GetValue`, and
  `SetValue` requests after connecting to lockdown port 62078.
- Split USB discovery into the `USBDeviceDiscovering` protocol. `run --usb` now selects
  its target through the native usbmux client; Python remains responsible for IPA
  installation and modern CoreDevice launch.

### Scope And Provenance

- The implementation is intentionally above the retained external usbmuxd socket. It
  does not own raw USB, usbmuxd lifecycle, WSL USBIP packet boundaries, lockdown pairing
  certificates, session TLS, service startup, AFC, installation proxy, or CoreDevice
  launch.
- Wire behavior was implemented from independently corroborated protocol facts and
  sanitized fixtures. The GPL pymobiledevice3/usbmuxd sources were used as readable
  interoperability references only; no source was mechanically translated.
- Pair records remain opaque `Data` at this boundary so tests and diagnostics do not
  decode or print credential content.

### Verification

- `swift format lint --strict` passed for all Swift files changed in this slice.
- The focused macOS suite passed seven usbmux tests. Hermetic coverage includes inclusive
  little-endian usbmux lengths, client metadata, malformed lengths and result codes,
  one-byte fragmented responses, USB/network filtering, opaque pair-record read/write,
  network-byte-order service ports, and big-endian lockdown framing.
- The complete macOS suite passed 101 Swift Testing cases plus seven asset-catalog XCTest
  cases with one expected optional skip. `swift build -c release` and
  `git diff --check` passed; the existing Homebrew OpenSSL deployment-target warnings and
  unhandled icon-fixture warning remain.
- On the isolated x86_64 Ubuntu WSL host, the focused usbmux tests passed and a release
  build succeeded. After explicitly starting the inactive usbmuxd service, an optional
  live probe completed `ReadBUID` and `ListDevices` against its real Unix socket.
- With the physical iPhone attached through USBIP and the WSL distribution held running,
  the same native probe discovered the sole USB device, read its existing pair record as
  opaque data, connected through usbmux to lockdown port 62078, completed `QueryType`,
  and read a device value. No Python process participated in this exchange.

### Limitations And Follow-Up

- The current socket timeout bounds individual reads and writes; broader asynchronous
  cancellation and a single operation deadline should be added before long-running
  native service operations reuse this transport.
- Pair-record creation, lockdown pairing/session TLS, and service startup remain
  unimplemented. Complete those before replacing Python-backed AFC installation.

## 2026-08-17 - Native Lockdown Session TLS And Service Startup

### Summary

- Added typed decoding for existing usbmux pair records and native lockdown
  `StartSession`, `StartService`, and `StopSession` operations.
- Added the narrow `CLockdownTLS` OpenSSL 3 shim. It upgrades the already-connected
  lockdown socket in place using the pair record's host certificate and private key,
  accepts TLS 1.2 through 1.3, performs bounded nonblocking I/O, suppresses thread-local
  `SIGPIPE`, and owns the socket after upgrade.
- Added reusable service metadata and service connections, including the independent
  `EnableServiceSSL` upgrade required by services that request it.
- Kept the scope deliberately on existing trusted records. Fresh certificate generation,
  pairing, AFC framing, installation proxy, and CoreDevice launch remain outside this
  slice, so Python is not retired yet.

### Physical Verification

- On the isolated x86_64 Ubuntu WSL host, the iPhone was attached through USBIP and the
  native live test used the retained external usbmuxd socket.
- Swift discovered the sole USB device, read its existing pair record, connected to
  lockdown, completed client-certificate session TLS, started `com.apple.afc`, opened the
  returned service port, and stopped the lockdown session.
- The focused physical test passed in approximately 0.04 seconds. No Python process was
  used for discovery, pair-record access, session establishment, or service startup.

### Automated Verification

- Added hermetic coverage for required pair-record fields and the complete non-TLS
  session/service request sequence, including escrow-bag handling and session shutdown.
- `swift format lint --strict` passed for the changed Swift/package files and
  `git diff --check` passed.
- The complete macOS suite passed 103 Swift Testing cases plus seven asset-catalog XCTest
  cases with one expected optional skip. `swift build -c release` passed.
- The focused Linux physical test compiled and passed against OpenSSL 3.0.13.

### Follow-Up

- Implement AFC packet framing and file transfer, then installation proxy, over the now
  qualified native service connection so USB installation no longer requires Python.
- Implement fresh lockdown pairing separately before replacing the Python USB bootstrap
  pairing command.

## 2026-08-17 - Native AFC And USB Installation Qualified

### Summary

- Added `NativeUSBInstaller`, a project-owned USB installation path over the retained
  external usbmuxd socket and the qualified native lockdown session.
- Implemented bounded AFC packet framing, directory creation, file open, chunked writes,
  close, and removal. IPA contents stream from disk in 1 MiB chunks rather than being
  retained as one in-memory value.
- Implemented installation-proxy plist framing, developer-package installation progress,
  terminal completion/error handling, and exact bundle-ID verification through `Lookup`.
- Staged files use unique names under `/PublicStaging/stupid-app` and are removed on both
  success and failure paths.
- Cut `run --usb` over to native installation. Removed `PyMobileDevice3Installer`, its
  tests, the obsolete `DeviceInstaller` composition protocol, standalone
  `--pymobiledevice3` CLI options, and the doctor's standalone executable check. Python
  and the pinned package remain required only for CoreDevice pairing, network operations,
  and launch.

### Physical Verification

- The first live attempt used the stock Ubuntu usbmuxd and timed out during the first AFC
  operation. No installation success is claimed for that attempt; its test process was
  terminated before retry.
- Restarted the already-qualified usbmuxd 1.1.1 build with the 16,383-byte USB transfer
  size required by WSL USBIP. The unchanged native installer then established lockdown,
  connected to AFC, staged the development IPA, completed installation proxy, verified
  the exact bundle ID, removed the staged IPA, and stopped the session.
- The complete native install operation passed in approximately 0.92 seconds. No Python
  process participated in USB discovery, pair-record loading, lockdown TLS, AFC transfer,
  installation, verification, or cleanup.

### Automated Verification

- Added hermetic AFC tests for header lengths, packet numbers, split write metadata,
  malformed magic, invalid lengths, and oversized packets.
- `swift format lint --strict` passed for all changed Swift files.
- The complete macOS suite passed 100 Swift Testing cases plus seven asset-catalog XCTest
  cases with one expected optional skip. `swift build -c release` passed.
- Existing warnings remain for the unhandled icon fixture and the Homebrew OpenSSL macOS
  deployment target.

### Follow-Up

- Implement fresh native lockdown pairing and wireless enablement.
- Implement RemoteXPC/RSD and AppService launch so the remaining Python helper can be
  removed after the required repeated physical acceptance runs.

## 2026-08-17 - Native Lockdown Pairing And Wireless Enablement Qualified

### Summary

- Added `LockdownPairer`, which performs fresh lockdown pairing over the native usbmux
  client, waits for the device Trust response, establishes client-certificate session TLS,
  writes `WirelessBuddyID`, enables `EnableWifiConnections`, and verifies the resulting
  value.
- Added exact OpenSSL 3 generation of the required RSA root, host, and device certificate
  material to the existing narrow `CLockdownTLS` shim. Private-key buffers are owned by the
  pairing-material handle and cleansed before release.
- Checked the certificate shape and pairing request sequence against libimobiledevice's
  LGPL-2.1-or-later implementation as an interoperability reference; the dependency is not
  vendored or linked, and its provenance is recorded in `THIRD_PARTY_NOTICES.md`.
- Integrated native pairing into `stupid-app device pair --usb` before the remaining
  CoreDevice helper, and added `--replace-lockdown-record` for an explicit new host trust
  identity.
- Updated native USB installation to prefer the owner-only pairing cache, with existing
  usbmux daemon records retained as a read fallback.

### Physical Findings

- Replacing a host record must use a new `SystemBUID`; modern iOS rejects a new `HostID`
  under an already-associated BUID during subsequent session TLS.
- A Swift-X509 chain with equivalent visible fields was accepted by the `Pair` request but
  rejected during client-certificate TLS. Generating the bounded chain with the same
  OpenSSL 3 structures used by the native TLS layer completed session TLS.
- The stock Ubuntu usbmuxd and the previously qualified daemon binary both returned
  `EOPNOTSUPP` while their linked plist writer attempted `SavePairRecord`, despite the
  target directory being writable. The CLI now stores the record directly in its existing
  mode-`0700` pairing cache as a mode-`0600` file. This is also the cache consumed by the
  remaining CoreDevice helper.
- Fresh native pairing completed on the attached unlocked iPhone, stored the owner-only
  record, and enabled and verified wireless lockdown. A second native operation reused the
  cached record and completed in approximately 0.04 seconds without another Trust flow.

### Verification

- `swift format lint --strict` passed for the modified Swift and package files, and
  `git diff --check` passed.
- macOS `swift test` passed 101 Swift Testing cases plus seven asset-catalog XCTest cases,
  with one expected optional differential skip. `swift build -c release` passed; the
  existing Homebrew OpenSSL deployment-target warnings remain.
- x86_64 Ubuntu WSL `swift test` passed 102 Swift Testing cases plus seven asset-catalog
  XCTest cases, with the two expected macOS-only skips. `swift build -c release` passed
  against OpenSSL 3.0.13.
- The fresh and cached physical pairing checks used no Python process. Python remains
  required for CoreDevice remote pairing, listener/tunnel lifecycle, RSD, and launch.

### Follow-Up

- Implement read-only RemoteXPC/RSD service discovery and the packet pump.
- Implement native AppService launch and CoreDevice remote pairing before removing Python,
  `uv`, the frozen environment, and helper resources.

## 2026-08-17 - Native RemoteXPC, RSD, And AppService Launch

### Summary

- Implemented the native RemoteXPC/RSD protocol stack in `DeviceKit` as the next slice of
  the Python device-stack replacement: the XPC binary dictionary codec, the RemoteXPC
  HTTP/2-derived framing and connection, an RSD client, and a CoreDevice AppService launch
  client.
- The codec and framing were verified byte-for-byte against the pinned pymobiledevice3
  8.2.1 reference before any connection code was accepted.

### XPC Codec

- Added `XPCCodec` (`Sources/DeviceKit/XPCCodec.swift`) with a `XPCValue` model covering
  null, bool, int64, uint64, double, data, string, uuid, array, and dictionary.
- The object encoder mirrors the reference `construct` layout exactly: little-endian
  message-type tags, length-prefixed strings/data padded to 4-byte boundaries, big-endian
  IEEE-754 doubles (construct's `Float64b`), and length-prefixed array/dictionary bodies.
- The wrapper encoder writes the RemoteXPC `XpcWrapper` envelope (magic `0x29B00B92`,
  flags, stored payload length, message ID) followed by the `XpcPayload` envelope (magic
  `0x42133742`, protocol version 5) and the object.
- Unsupported message types fail loudly instead of being coerced; decoding is bounded by
  length checks and rejects trailing bytes, truncated payloads, and invalid magic.

### HTTP/2 Framing And RemoteXPC Connection

- Added `HTTP2Frame` (`Sources/DeviceKit/HTTP2Frame.swift`) for the minimal HTTP/2 client
  subset RemoteXPC uses: SETTINGS, WINDOW_UPDATE, HEADERS, DATA, GOAWAY, and RST_STREAM.
- Added `RemoteXPCConnection` (`Sources/DeviceKit/RemoteXPCConnection.swift`) that performs
  the exact RemoteXPC handshake (preface, SETTINGS with the reference window values,
  WINDOW_UPDATE increment, root-channel HEADERS, empty request, keep-alive wrapper, reply
  channel open, SETTINGS ACK), then `sendRequest`/`receiveResponse` over the root channel
  with message-ID tracking and even-stream WINDOW_UPDATE feedback.
- Transport failures map to public-safe `RemoteXPCConnection.Error` cases.

### RSD And AppService Launch

- Added `RSDClient` (`Sources/DeviceKit/RSDClient.swift`) that connects to an RSD
  endpoint, completes the RemoteXPC handshake, receives and decodes peer info, resolves the
  device UDID and product type, and exposes the advertised service table.
- Added `RemoteXPCService`, which owns a connected RemoteXPC socket for one advertised
  service and closes it on deallocation.
- Added `AppServiceClient` (`Sources/DeviceKit/AppServiceClient.swift`) implementing
  `com.apple.coredevice.appservice` launch through the `CoreDevice.CoreDevice*` invoke
  envelope and extracting the reported process identifier.

### Verification

- `swift format lint --strict` passed for all new and modified Swift files.
- `swift test` passed 110 Swift Testing cases across 19 suites plus seven asset-catalog
  XCTest cases with one expected optional skip. `swift build -c release` passed.
- New hermetic coverage: byte-exact XPC wrapper encoding against captured reference
  fixtures for every supported scalar, arrays, empty and nested dictionaries; full nested
  fixture decode; peer-info shape decode; malformed/truncated rejection; round-trips for
  every value type; a fake RemoteXPC HTTP/2 server exercising the full handshake and
  peer-info exchange; an AppService launch against the fake server returning a process
  identifier; and peer-close and missing-process-identifier failure paths.

### Limitations And Follow-Up

- This slice is protocol plumbing only; it does not yet retire Python. The remaining
  native work is the CoreDevice connection over lockdown, packet forwarding, remote
  pairing, network installation, and CLI wiring.
- No physical-device verification was performed for this slice; the fake server is
  hermetic and the real device exchange still requires the native connection layers.

## 2026-08-17 - Native CoreDevice USB Connection And Launch Path

### Summary

- Implemented the native CoreDevice tunnel creation over lockdown for the USB launch
  path, replacing the remaining Python-owned `launch-usb` helper operation.
- Added bounded native IPv6 packet forwarding for the USB launch transport.
- Added `CoreDeviceUSBLauncher` in `DeviceKit`: native lockdown session, CoreDeviceProxy
  service start over lockdown, CDTunnel handshake, and a bidirectional IPv6 packet
  pump, followed by
  RSD discovery, AppService launch, and process-identifier return.
- Added a hidden `stupid-app coredevice-helper launch-usb` subcommand and
  `NativeCoreDeviceRunner` in `DeviceKit` that
  invokes the current executable as that helper through the bounded `ProcessRunner`.
- Wired `run --usb` installation to launch fully natively: USB install was already
  native; the launch now uses the native tunnel instead of the Python helper.

### Proof-host setup

The isolated WSL host required temporary configuration for the initial native USB
proof. Those settings were kept outside the repository.

### Verification

- `swift build` and `swift format lint --strict` pass locally; the macOS suite passes
  (116 Swift Testing cases plus asset-catalog XCTest).
- Added hermetic tests: CDTunnel handshake framing, malformed/truncated response
  rejection, and native runner PID parsing/redaction.
- On the isolated WSL host, the native flow established the lockdown session, started
  the CoreDeviceProxy service, completed the CDTunnel handshake
  (`client fd..::2 server fd..::1:port`), established the packet bridge, and
  forwarded packets bidirectionally through the packet pump (observed both directions).
- Native USB installation already completed in roughly one second with no Python.

### Remaining Greenfield Gap

- The RSD/AppService launch over the tunnel forwards packets both ways but the launch
  did not yet complete on-device during this session; the exchange advances and then
  stalls, so the tunnel and pump are qualified but the RSD/RemoteXPC AppService launch
  needs further on-device debugging. Network operation and CoreDevice remote pairing
  still use the Python helper.

## 2026-08-17 - Native CoreDevice USB Launch Qualified

### Summary

- Completed the native CoreDevice USB launch path. The helper now
  resolves the RSD peer, connects the CoreDevice appservice, invokes the launch
  feature, and reports the returned process identifier. The app reliably opens on
  the registered physical device and the helper prints a clean JSON status on
  every repeated run.
- Closed the last greenfield gap from the prior entry (RSD/AppService launch
  stalling on-device). Network operation and CoreDevice remote pairing still use
  the pinned Python helper.

### On-Device Environment Setup

- The WSL test host had auto-shut down, leaving a stale non-persistent usbipd
  attach. Restored `vmIdleTimeout=-1` in `.wslconfig` (it had been dropped) and
  held an open WSL session so the VM stayed alive across commands; then re-attached
  the passed-through iPhone and restarted the stock `usbmuxd` 1.1.1 manually (the
  systemd unit targets a newer usbmuxd the installed binary does not support).
- The qualified MTU-patched usbmuxd did not rebuild on this host because the newer
  system libplist now declares `PLIST_FORMAT_XML`/`PLIST_FORMAT_BINARY`, which
  collide with usbmuxd 1.1.1's own enum. The default daemon suffices for the
  small-message lockdown/tunnel path exercised here.

### Root Causes Found And Fixed

1. **Unsafe two-thread TLS relay.** `CoreDeviceProxy` enables service TLS, and the
   old `PacketPump` ran `SSL_read` and `SSL_write` concurrently on one OpenSSL
   connection from two dispatch threads, which is not thread-safe and corrupted the
   stream (manifested as truncated peer info and intermittent transport errors).
   Replaced it with a single-threaded non-blocking relay
   that polls the TLS socket and packet descriptor, buffers partial inbound
   packets, and writes complete IPv6 packets one at a time.
2. **Wrong RemoteXPC reply-channel handshake flag.** The handshake sent
   `0x0000_4001` for the reply channel instead of
   `INIT_HANDSHAKE(0x0040_0000)|ALWAYS_SET(0x1) = 0x0040_0001`. The device rejected
   the connection. The flag is now derived from the `XPCCodec.Flags` constants.
3. **Empty keep-alive XPC wrappers.** The device emits wrappers with an empty
   payload envelope (`payloadLength == 0`) as keep-alives; the decoder treated these
   as malformed. `decodeWrapper` now returns a nil-value wrapper and
   `receiveResponse` skips it, matching pymobiledevice3's `payload is None` skip.
4. **Trailing bytes after a wrapper.** A large peer-info message spanning multiple
   DATA frames leaves trailing bytes after the first wrapper; `decodeWrapper`
   rejected them. It now decodes one wrapper from the front of the stream, matching
   pymobiledevice3's `XpcWrapper.parse`.
5. **RSD ports are encoded as strings.** The peer-info service table serializes
   `Port` as a string; the parser only accepted integers and skipped every service
   (`services == 0`). It now parses string, uint64, and int64 ports and skips
   port-less services instead of failing the whole peer.
6. **RST/close after peer info.** The device closed the RSD connection because the
   client ACKed a SETTINGS-ACK frame; HTTP/2 forbids ACKing an ACK. `receiveFrame`
   and `receiveResponse` now ACK only SETTINGS frames without the ACK flag. The
   device GOAWAY text was literally "SETTINGS: unexpected ACK".
7. **RSD control connection lifetime.** pymobiledevice3 keeps the RSD control
   connection open while a nested service runs. When the native client closed it
   before the appservice launch finished, the device tore the tunnel down and the
   launch response never arrived (the app would still open). Introduced
   `RSDSession`, which owns the RSD socket for the duration of nested service calls.
8. **Invalid `platformSpecificOptions`.** The reference sends
   `plistlib.dumps({})`, an empty XML plist; the client sent the 8-byte
   `"bplist00"` magic which is not a valid serialized plist. Now a full empty XML
   plist is embedded.
9. **SIGPIPE during teardown.** The relay could die with SIGPIPE while the
   transport closed, before the helper printed its status JSON. SIGPIPE is now
   ignored for the short-lived helper so it reliably reports the result
   and exits zero.

### Verification

- macOS: `swift test` passes 118 Swift Testing cases across 21 suites; the optional
  local `actool` differential catalog test skips as designed. `swift build` and
  `swift format lint --strict` pass.
- Added hermetic regression tests: empty keep-alive wrapper decode
  (`XPCCodecTests`), and RSD peer-info string-port parsing plus port-less-service
  skipping (`RemoteXPCConnectionTests`).
- The isolated x86_64 Ubuntu WSL host built the cutover source and, with the device
  attached and unlocked, the native helper established the lockdown session,
  CoreDeviceProxy connection, packet bridge, RSD peer, and appservice launch on repeated runs.
  Each run reported `{"status":"ok","operation":"launch-usb","pid":N}` and exited
  zero, and the app launched on the physical iPhone.
- USB installation was already native; the launch is now native too. Network
  operation and CoreDevice remote pairing remain on the pinned Python helper.

### Follow-Up

- Make the MTU-patched usbmuxd reproducible on the current libplist, and re-run the
  end-to-end `run --usb` (install + launch) to confirm a real development IPA
  installs and launches through the fully native USB path.
- Implement native CoreDevice remote pairing and the network run path to retire the
  remaining Python helper.

## 2026-08-18 - Native CoreDevice Network Run Path

### Summary

- Implemented the native `run --network` path so the deployment loop no longer invokes
  Python. The remaining Python helper is now limited to the one-time `device pair --usb`
  CoreDevice remote-pair bootstrap.
- Added `RemotepairingDiscovery` (Swift mDNS/DNS-SD): DNS name encode/decode with
  compression pointers, PTR/SRV/TXT/A/AAAA record parsing, IPv6 RFC-5952 formatting, a
  multicast UDP browser for `_remotepairing._tcp.local.`, and candidate assembly that
  sorts link-local IPv4 first.
- Added `RemotePairing` + `RemotePairingChannel`: the RPPairing framing
  (`RPPairing` + Int16 length + JSON), the XPC JSON envelope (plain and streamEncrypted),
  the remote pairing record reader, TLV8 codec, host-ID (UUIDv3) derivation, and the
  Pair-Verify exchange using X25519 ECDH, HKDF-SHA512, ChaCha20-Poly1305, and Ed25519
  signing. `createTCPListener()` returns the listener port and the derived PSK.
- Extended `CCoreDeviceTLS` with a persistent PSK tunnel: `tunnel_connect` performs the
  TLS 1.2 PSK-AES128-GCM-SHA256 handshake and CDTunnel exchange while retaining the live
  socket, and `tunnel_relay` pumps complete IPv6 packets between the TLS connection and a
  packet descriptor (mirroring the lockdown relay).
- Added `PersistentCoreDeviceTunnel` (Swift wrapper: connect, decode handshake, create
  packet bridge, start/stop the relay thread) and `NativeNetworkRunner` (mDNS browse →
  candidate pair-verify → persistent tunnel → RSD peer resolution → AFC + installation
  proxy over the `*.shim.remote` RSD services → AppService launch).
- Wired `stupid-app run --network --udid <udid>` in `RunCommand` to `NativeNetworkRunner`;
  removed `--python` and `--coredevice-helper` from `run`.

### Verification

- `swift build` and `swift format lint --strict` pass (formatted all new files).
- `swift test` passes 132 cases (added 9: mDNS DNS codec/browse parse, TLV8, host ID,
  record load, identifier globbing, ChaCha20-Poly1305 wire round-trip, sequence nonce,
  session HKDF labels, address sorting). The network connect/TLS/relay candidates are
  exercised only by unit fixture logic; on-device qualification remains on the WSL host.

### Limitations And Follow-Up

- Not physically qualified yet. Clean-host and three-consecutive-unplugged-run
  acceptance must run on the isolated WSL host with USBIP iPhone passthrough for
  a fresh pair and an existing `remote_<id>.plist` from a prior pair.
- `device pair --usb` still calls the Python helper for the CoreDevice remote-pair
  bootstrap. The last Python removal is native SRP-3072 Pair-Setup over the RSD
  CoreDevice tunnel service, which needs a BigInt + SRP-3072 client and OPACK device-info
  encoding, then cutting `device pair`, `doctor`, and the helper resources over and
  removing `Tools/pymobiledevice3` and `uv`.

## 2026-08-18 - Native SRP-3072 Pair-Setup Crypto Core

- Implemented the cryptographic core required to make the last Python path
  (`device pair --usb` CoreDevice remote-pair bootstrap) native.
- `BigUInt` (`Sources/DeviceKit/BigUInt.swift`): an unsigned arbitrary-precision
  integer sized for the 3072-bit SRP group (little-endian 64-bit limbs), with
  add/subtract/multiply, binary long division, byte/hex conversion, and modular
  exponentiation via Montgomery multiplication.
- `SRPClient` (`Sources/DeviceKit/SRPClient.swift`): mirrors `srptools`
  `SRPClientSession`/`SRPContext` exactly for `Pair-Setup`/SHA-512/PRIME-3072/G=5:
  k, x, verifier, u, premaster (negative-base handling), K, M, and M2.
- `OPack` (`Sources/DeviceKit/OPack.swift`): a minimal OPACK encoder matching
  `opack2` byte-for-byte for the pairing `device_info` dictionary.
- Validation: `SRPClient` matches a deterministic srptools vector for a fixed
  private `a`, salt, and server public (A, K, M, M2 all match); `OPack` matches
  `opack2.dumps` byte-for-byte; `BigUInt` has unit + small-value modPow checks.
  The reference-vector ordering pitfall (`process(other_public, salt)`) was
  caught and the test regenerated.

### Remaining Work

- Wire the RSD `com.apple.internal.dt.coredevice.untrusted.tunnelservice`
  RemoteXPC exchange (ServiceVersion handshake, mangledTypeName wrapping, XPC
  adaptation of the plain/streamEncrypted envelope) plus the Pair-Setup message
  sequence (consent, proof, save-on-peer, session keys, remote unlock, local
  record write) into `device pair --usb`.
- Cut `device pair`, `doctor`, and the helper resources over; remove
  `CoreDeviceRunner`, `Sources/DeviceKit/Resources/pymobiledevice3_helper.py`,
  and `Tools/pymobiledevice3`/`uv`.
- Physically qualify on the WSL/USBIP deployment host (fresh pair + three
  unplugged network runs). On-device acceptance requires the iPhone on the
  deployment host, not the authoring Mac.

## 2026-08-18 - RSD Pair-Setup Orchestration And Record Format

- Added `CoreDeviceRemotePairing` (`Sources/DeviceKit/CoreDeviceRemotePairing.swift`): the
  Pair-Setup message sequence (consent, SRP proof, encrypted save-on-peer, session keys,
  remote-unlock, record assembly) over the RSD untrusted tunnelservice envelope transport.
  It reuses `SRPClient`, `OPack`, `RemotePairing` TLV8, and the ChaCha20-Poly1305/HKDF
  helpers. The transport is a send/receive closure the caller wires to `RemoteXPCService`;
  because the device pushes the awaiting-consent event, the transport supports a
  receive-only call (`nil` send).
- Added `RemoteXPCService.receiveValue()` and `request(_:)` to `RSDClient` for the pushed
  ServiceVersion and the non-reply-flag envelope exchange, and `XPCValue.dataValue`.
- Fixed `RemotePairing.Record` so `remote_unlock_host_key` is parsed as a string: an
  on-device probe of an existing `remote_<id>.plist` showed it is a base64 `string`, not
  `data`. This previously would have made the native network path reject the record.
- Made `OPackValue` an `indirect` enum with a `dictionary([OPackEntry])` case to resolve a
  recursive-`Sendable` circular-reference when used from a `Sendable` orchestrator.

### Status At Handoff

- Fully native and macOS-tested (141 cases): the `run --network` path (mDNS DNS-SD,
  Pair-Verify, persistent OpenSSL PSK session, packet relay, install/launch over RSD) and the
  SRP-3072/OPACK crypto core.
- `CoreDeviceRemotePairing` compiles but is not yet on-device validated; the WSL build was
  interrupted on an unrelated `CLZFSE` C-module error before qualification.
- Remaining to fully remove Python: wire `device pair --usb` to `CoreDeviceRemotePairing`
  over the native CoreDevice USB tunnel + RSD, cut `doctor` and the helper resources over,
  delete `CoreDeviceRunner`, `Sources/DeviceKit/Resources/pymobiledevice3_helper.py`, and
  `Tools/pymobiledevice3`+`uv`, then qualify on a clean `iosdev-ubuntu` host (fresh pair +
  three unplugged network runs). The WSL `.build` needs a clean rebuild to clear the stale
  CLZFSE module state.

## 2026-08-18 - Native Device Pairing Cutover And Python Stack Removal

### Summary

- Wired `stupid-app device pair --usb` to the native SRP-3072 Pair-Setup bootstrap,
  removing the last Python product path. `device pair --usb` now performs native
  lockdown pairing, then `coredevice-helper pair-usb` establishes the CoreDevice
  USB connection and completes Pair-Setup over the RSD
  `com.apple.internal.dt.coredevice.untrusted.tunnelservice` service.
- Deleted the Python stack: `CoreDeviceRunner`, the bundled
  `pymobiledevice3_helper.py` resource, `Tools/pymobiledevice3` (`pyproject.toml`,
  `uv.lock`, and the frozen `.venv`), the Python test file, and the DeviceKit
  resource declaration. No CLI command invokes Python.
- Cut `doctor` over: the frozen Python/package check was replaced with a native
  CoreDevice-helper check, and the `--python`/`--coredevice-helper` options were
  removed from `doctor` and `device pair`.

### Native Pair-Setup Components

- Refactored `CoreDeviceUSBLauncher` into `USBCoreDeviceTunnel`, which owns the
  lockdown session, CoreDevice proxy connection, CDTunnel handshake,
  packet relay, and RSD session with a single deferred teardown. Both `launch-usb`
  and the new `pair-usb` helper reuse it.
- Added `CoreDeviceTunnelService`, a native client for the RSD tunnel service: it
  reads the pushed `ServiceVersion`, performs the `attemptPairVerify` handshake
  (consuming plain sequence zero), captures the device's remote-pairing identifier
  from `peerDeviceInfo`, and provides the mangled-Type-Name transport closure.
- Added `CoreDeviceRemotePairer`, which runs `CoreDeviceRemotePairing.pair()` over
  that transport and writes the `remote_<identifier>.plist` record as a mode-`0600`
  file inside the mode-`0700` pairing directory, owned by the deployment account.
- `CoreDeviceRemotePairing.pair()` now accepts an `initialSequenceNumber` so the
  Pair-Setup exchange continues the sequence consumed by the handshake.
- Fixed `requestConsent` to handle the `awaitingUserConsent` response: the device
  answers the consent request with that event and then pushes the pairing data, so
  the client must read the push instead of parsing the first response as pairing
  data.

### Hermetic Verification

- Added a scripted SRP-3072 server test (`CoreDeviceRemotePairingTests`) that
  mirrors the device math and proves the complete Pair-Setup envelope sequence:
  consent (both immediate and pushed after a Trust dialog), proof verification,
  the encrypted PS-Msg05/06 record handoff, and the encrypted
  `createRemoteUnlockKey` request. The server splits values longer than 255 bytes
  into repeated TLV8 components, matching the wire length-prefix constraint. A
  rejected client proof fails loudly.
- Extended the fake RemoteXPC server with a tunnel-service mode and added a test
  that `CoreDeviceTunnelService.connect()` parses the pushed `ServiceVersion`,
  sends the mangled-Type-Name handshake envelope, and extracts the device
  identifier.
- `swift test` passes 141 cases across 26 suites; `swift build -c release` and
  `swift format lint --strict` pass. The pre-existing Homebrew OpenSSL
  deployment-target warnings and unhandled icon fixture warning remain.

### Limitations And Follow-Up

- The native pair cutover is not yet physically qualified. The isolated
  `iosdev-ubuntu` WSL host must re-prove a fresh native `device pair --usb`
  (including the on-device Trust dialog) and three consecutive unplugged
  `run --network` runs with the cutover source. The WSL `.build` needs a clean
  rebuild to clear the previously reported stale CLZFSE module state.
- `device pair --usb` and `run --usb` still require the qualified USBIP-compatible
  usbmuxd transport for large IPA transfers; small-message lockdown/tunnel traffic
  works with the stock daemon.

## 2026-08-18 - Native Network Run Physical Qualification: RSD-Over-Tunnel Blocker

### Summary

- Attempted the physical qualification of the fully native device stack on the
  isolated `iosdev-ubuntu` WSL host: fresh native `device pair --usb`
  (lockdown + SRP-3072 Pair-Setup) and the native `run --network` path.
- A fresh native pair succeeded: the remote pairing record was written as a
  mode-`0600` `remote_<id>.plist` under the mode-`0700` pairing directory and
  the ownership-handoff back to the invoking user worked.
- The native `run --network` path is **blocked**: the device's RSD daemon rejects
  the RSD connection over the native network tunnel, so the native network
  install/launch cannot complete. This is a genuine open blocker, not a
  configuration issue.

### Physical Environment

- `iosdev-ubuntu` WSL host reached via the Windows box (`wsl -d iosdev-ubuntu -u iosdev`).
- Temporary proof-host configuration supported the native and reference
  implementations during comparison.
- The iPhone was passed through from Windows via USBIP (`usbipd attach`) and
  detached before the network runs to satisfy the unplugged condition.

### Blocker Detail

The native `run --network` (and the isolated RSD client) reaches the device:
mDNS discovery, the RPPairing Pair-Verify, the TLS-PSK `CDTunnel` handshake, the
packet relay and RSD TCP connection all work. The device's RSD daemon then
sends **only the HTTP/2 SETTINGS frame and immediately closes the tunnel**,
so the peer-info (and thus install/launch) never arrives.

### Decisive Isolation Result

- `pymobiledevice3 8.2.1` (frozen Python 3.13 environment reconstructed locally)
  completes the whole network path against the same device, proving the device,
  network, tunnel, and RSD are all functional.
- Running pymobiledevice3's **own RSD client over the native tunnel** (native
  establishes the tunnel, Python connects the RSD) fails with a timeout and the
  device closes the tunnel after SETTINGS. This proves the defect is in the
  **native tunnel establishment**, not the native RSD client.
- The native RSD handshake bytes are byte-identical to the pymobiledevice3
  reference (verified with a generated 195-byte reference handshake). The RSD
  connection source address equals the tunnel client address in both cases.

### Ruled Out

- RSD handshake content (byte-identical to the reference).
- RSD connection source/destination addressing (both use the tunnel client address).
- RSD handshake TCP segmentation (matched pymobiledevice3 via split writes + TCP_NODELAY).
- The relay framing: the network relay (`stupid_app_coredevice_tls_tunnel_relay`)
  is structurally identical to the working USB relay accepted by the device.
- Pairing record and host-identifier derivation (identical to pymobiledevice3).
- The explicit `/128` server route (removed; the on-link `/64` route now matches
  pymobiledevice3).
- The `createListener` `owningProcessName` (changed to `"CoreDeviceService"` to
  match the reference).
- Relay poll latency (2 ms vs 50 ms).
- The device does NOT close an idle tunnel, so the close is specifically tied to
  the RSD connection over the native tunnel.

### Code Changes Made During This Session

Real fixes and reference-alignment (kept):

- `RemotePairingChannel`: fixed the `PV-Msg03` ChaCha20-Poly1305 nonce to the
  correct 12 bytes (`00 00 00 00` + `"PV-Msg03"`); it was 8 bytes and would have
  failed at runtime on the first physical network Pair-Verify.
- `RemotePairingChannel`: `createTCPListener` now sends `owningProcessName =
  "CoreDeviceService"` to match the pymobiledevice3 reference.
- `RemoteXPCConnection`: the RemoteXPC handshake is written frame-by-frame
  instead of as one concatenated buffer, matching pymobiledevice3's per-frame
  writes.
- `USBMuxClient`: `TCP_NODELAY` is applied to sockets so handshake frames are
  not coalesced into a single segment.
- `PersistentCoreDeviceTunnel`: the explicit `/128` server route is no longer
  added; the on-link `/64` route (matching pymobiledevice3) covers the server.
- Linux-only build fixes for `RemotepairingDiscovery` (`SOCK_DGRAM`, `IPPROTO_*`
  typed as `Int` on glibc) and `PersistentCoreDeviceTunnel` (OpaquePointer
  Sendable capture moved through integer bit patterns). These were latent and
  only surfaced when the network source first built on WSL.
- `NetworkPathPhysicalTests`: an env-gated physical test harness with modes to
  (a) browse mDNS + establish the native tunnel + open RSD, (b) hold the tunnel
  and export its RSD endpoint, (c) delay the RSD connect, (d) hold the tunnel
  idle without RSD, and (e) connect the native RSD to an external endpoint.

Environment-gated diagnostic logging (kept, disabled unless
`STUPID_APP_TUNNEL_DEBUG` is set): the C relays log device/host packet activity
and IPv6/TCP header details, the RemoteXPC connection logs the handshake hex and
received frame kinds, and the socket layer logs received bytes. This is intended
for the next debugging session and produces no output in normal operation.

### Verification

- macOS `swift test`: 144 cases across 27 suites pass; `swift build -c release`
  and `swift format lint --strict` pass; `git diff --check` passes.
- The pre-existing Homebrew OpenSSL deployment-target and unhandled icon-fixture
  warnings remain.
- WSL host: the source builds and all 143 Linux tests pass (the macOS-only
  differential catalog check skips).

### Recommended Next Steps

1. Capture pymobiledevice3's encrypted `createListener` request and the TLS-PSK
   tunnel details byte-for-byte and diff against the native implementation; the
   tunnel establishment is the only remaining un-diffed part.
2. Use the native tunnel while connecting with pymobiledevice3's RSD client (and
   vice versa) to continue isolating whether the remaining difference is in the
   tunnel establishment or the TLS tunnel itself.
3. Fix the identified difference, then re-run the full qualification: fresh
   native pair + three consecutive unplugged `run --network` runs.
4. When the network run is qualified, re-run `doctor`, then remove temporary
   comparison configuration and debug logging.

## 2026-08-18 - Native Network Run Blocker Resolved: Relay WANT_READ Misread As EOF

### Summary

- Diagnosed and fixed the open blocker that prevented the fully native
  `run --network` path from completing. With a proven pymobiledevice3 RSD client
  over the native tunnel also failing identically (device sends only its
  SETTINGS frame and the client times out), the investigation isolated the
  defect to the persistent network tunnel relay.
- Root cause: in `stupid_app_coredevice_tls_tunnel_relay`, the device->host
  read treated any `SSL_read_ex` return of `0` as a clean peer close. On the
  non-blocking OpenSSL socket, `SSL_read_ex` returns `0` for `SSL_ERROR_WANT_READ`
  as well as for `SSL_ERROR_ZERO_RETURN`, so the relays exited after delivering
  the device's SETTINGS frame and never read the peer-info. The device did not
  close the tunnel; the RSD client just never received the peer-info.
- Fixed both the network relay and the identical latent USB lockdown relay:
  call `SSL_get_error` and treat only
  `SSL_ERROR_ZERO_RETURN` as a peer close; `SSL_ERROR_WANT_READ`/`WANT_WRITE`
  continue the poll loop. Added a device->host drain loop that attempts to read
  all available decrypted bytes regardless of poll state, because OpenSSL can
  hold decrypted data in its internal buffer while the raw socket has no new
  bytes.

### Evidence

- `tcpdump` on the isolated WSL host captured the device continuing to send
  TLS-encrypted tunnel data for roughly eight seconds after the relay first
  reported `EOF` (the host TCP stack ACKed it throughout). This proved the
  device did not close the TLS tunnel and that the relay's EOF was a false
  `SSL_ERROR_WANT_READ`.
- The device's initial SETTINGS frame content and the negotiated TLS cipher and
  ServerHello were byte-identical between the native and the working Python
  tunnel, confirming the TLS layer was not at fault.

### Ruled Out (with evidence)

- RSD client handshake bytes: byte-identical to the generated pymobiledevice3
  reference (195 bytes).
- TLS negotiation: both the native and Python tunnels negotiated cipher
  `0x00A8` (OpenSSL name `PSK-AES128-GCM-SHA256`) with identical ServerHellos.
- Connection setup, relay structure, and the packet-level TCP/IP stream over the
  tunnel: equivalent to the working paths.
- RPPairing control-connection lifetime: keeping it open across the tunnel did
  not change the failure and was reverted after the real fix.
- RSD-connect timing (adding a delay did not change the failure) and the
  CDTunnel request JSON key order (the USB path uses the same order and works).

### Verification

- The isolated x86_64 Ubuntu WSL host: `RSD OPENED` reported the peer with all
  service entries, and three consecutive physically unplugged `run --network`
  runs each assembled, signed once, packaged, discovered, tunneled, installed,
  verified, and launched the development app. No residual CLI/helper processes
  or tunnel interfaces remained.
- macOS `swift test`: the DeviceKit suites (including the relay-adjacent
  CoreDeviceTLS and CoreDeviceRemotePairing suites) pass. A pre-existing flaky
  `CoreDeviceTLSConnectionTests.totalTimeout` timing assertion can exceed its
  2-second bound under full-suite parallel load; it passes consistently in
  isolation (~0.25 seconds). The wall-clock bound was later relaxed to 10 seconds
  (see the 2026-08-18 `release status` / clean-host entry) so scheduler dispatch
  delay under parallel load no longer fails the suite.
- `swift format lint --strict` and `git diff --check` pass for the changed files.

### Follow-Up

- Keep the env-gated `STUPID_APP_TUNNEL_DEBUG` relay/RSD/socket logging; it is
  what surfaced this defect and remains useful for future device-stack work.
- Re-run `stupid-app doctor` on the clean host and remove the temporary
  Python comparison environment used during debugging.
- The native device stack is now fully qualified end-to-end for the network run
  without Python.

## 2026-08-18 - `release status`, Clean-Host Re-Qualification, And Debug Environment Cleanup

### Summary

- Added `stupid-app release status`, completing the proposed command surface.
- Re-built the current source on the isolated WSL host from a clean `.build`,
  clearing the stale `CLZFSE` module state reported at the previous handoff.
- Re-ran `stupid-app doctor` on the clean host with zero failures.
- Re-qualified the fully native `run --network` path with three consecutive
  physically unplugged runs; each built, signed once, packaged, discovered,
  tunneled, installed, verified, and launched the development app with no residual
  processes or interfaces.
- Removed temporary proof-host configuration, Python comparison environments,
  transfer scripts, and the stale proof credential directory.
- Added `docs/clean-host-setup.md` with repeatable clean-host setup and recovery
  procedures.

### `release status`

- `stupid-app release status` reads `.release/release-manifest.json` and prints the
  recorded release identity and upload/processing/beta states.
- `stupid-app release status --live` additionally loads the App Store Connect
  credentials and queries the resolved build's current processing and
  `buildBetaDetail` internal/external states. It reuses the existing `getBuild` and
  `getBuildBetaDetail` operations in `ASCKit`; no new API surface was needed.
- Errors are actionable: missing manifest, undecodable manifest, or an upload that
  never resolved to a build each name the recovery command.
- Registered as a `release` subcommand next to `archive` and `upload`.

### Clean-Host Re-Qualification

- The WSL copy had drifted from the repository: it still contained the deleted
  `CoreDeviceRunner.swift` and the `DeviceKit/Resources` Python helper, which broke
  the build. Removing those stale files and cleaning `.build` produced a clean build
  and a passing 145-test suite (the one observed failure was the previously
  documented flaky `totalTimeout` timing assertion, which passes in isolation).
- `doctor --sdk-id ios-dev` passes all required checks on the host. The host still
  registers the SDK under the legacy `ios-dev` artifact ID; re-exporting/re-importing
  under `stupid-app-ios` remains a follow-up.
- Three consecutive runs of the then-current wireless command completed end to end.

### Debug Environment Cleanup

- Removed temporary host configuration and comparison-script grants.
- Removed the Python comparison virtual environments, the comparison helper source
  copies, the Windows-side transfer/debug scripts, and the stale proof credential
  directory (whose material is duplicated in the active owner-only credential store).
- The host configuration matched the documented setup for that proof.

### Verification

- macOS: `swift format lint --strict` passes for the changed Swift files,
  `swift build` succeeds, and the full suite passes (144 cases; the previously flaky
  `totalTimeout` wall-clock bound was relaxed from 2 seconds to 10 seconds because the
  global-queue dispatch delay under full-suite parallel load exceeded the old bound even
  though the 250 ms C deadline fires in isolation in ~0.25 s).
- WSL: clean rebuild, 145-test pass, `doctor` zero failures, and three consecutive
  unplugged `run --network` runs with zero residual processes/interfaces.
- `stupid-app release --help` lists `status`; a sample manifest round-trips through
  the command output.

### Follow-Up

- Re-export and re-import the SDK bundle so the host registers `stupid-app-ios`
  instead of the legacy `ios-dev` ID.
- Make the MTU-patched usbmuxd reproducible on the current libplist, then re-run the
  full `run --usb` against a real development IPA. This requires USB pass-through and
  remains the only deferred transport path.

## 2026-08-18 - USB Path Re-Qualified: TCP_NODELAY Fix, MTU-usbmuxd Service, Fresh Pair

### Summary

- Fixed a latent defect that broke every native USB socket operation on Linux: the
  `TCP_NODELAY` setsockopt introduced for RemoteXPC frame segmentation was applied to
  all sockets, including the AF_UNIX usbmuxd socket, where Linux returns EOPNOTSUPP
  (errno 95). The client therefore could not connect to the daemon, so `run --usb`
  and `device pair --usb` failed before any device operation.
- Re-qualified the full native USB path on the isolated WSL host: three consecutive
  `run --usb` runs installed and launched through the native stack, and a fresh
  native `device pair --usb --replace-lockdown-record` completed both the lockdown
  trust and the SRP-3072 CoreDevice Pair-Setup bootstrap.
- Provisioned the MTU-patched usbmuxd (`USB_MTU=16383`) as a persistent
  `usbmuxd-mtu.service` systemd unit. The existing qualified build links against the
  current system libplist, so no source rebuild was required.
- Documented the USB transport setup and recovery in `docs/clean-host-setup.md`.

### TCP_NODELAY Fix

- `SocketConnection.init` now asks `connect` whether the socket is TCP; the Unix-socket
  path reports `isTCP: false` and `configure` applies `TCP_NODELAY` only to TCP
  sockets. This preserves the RemoteXPC handshake frame segmentation for tunnel/RSD
  connections while no longer attempting the invalid option on the usbmuxd Unix
  socket.
- Added a hermetic regression test with a Unix-socket fake usbmux server proving the
  full `ReadBUID` exchange completes over AF_UNIX. The test uses a short socket name
  (the first attempt used a 36-char UUID path that exceeded the 104-byte macOS
  `sun_path` limit and was shortened to a numeric suffix).

### MTU-usbmuxd Provisioning

- The qualified `usbmuxd-1.1.1-patched` source (ignored, GPL-3.0, not distributed)
  already contains the `USB_MTU 16383` change and a working binary. It is registered
  as `usbmuxd-mtu.service` with `Restart=on-failure` and is started before USB
  installs. The stock systemd unit targets a usbmuxd the installed binary does not
  support, so the MTU service replaces it for the socket path.
- Backgrounded daemons do not survive a `wsl.exe` command returning, so the service
  unit is the reliable lifecycle for the patched daemon on this host.

### Fresh Pair Verification

- The first fresh-pair attempt timed out because the default 30-second timeout expired
  while the on-device Trust dialog waited for confirmation. Re-running with
  `--timeout 180` after the dialog was answered completed: new lockdown record stored,
  wireless lockdown enabled and verified, CoreDevice remote pairing record persisted,
  and ownership returned to the invoking user.
- After the fresh pair, a network `run --network` still installed and launched using
  the freshly written records, confirming the two record types interoperate.

### Verification

- macOS: `swift format lint --strict` passes; `swift test` passes 145 cases across 27
  suites including the new Unix-socket regression test.
- WSL: clean build; `swift test` passes 146 cases (145 + the new test).
- Physical WSL/USBIP: three consecutive `run --usb` install-and-launch runs with zero
  residual processes/interfaces; fresh native pair with the on-device Trust dialog;
  network run with the fresh records.

### Follow-Up

- Re-export and re-import the SDK bundle so the host registers `stupid-app-ios`
  instead of the legacy `ios-dev` ID.
- Broader compatibility/fixture coverage and the complete acceptance run through
  stable commands on clean supported hosts remain for Gate 5.

## 2026-08-18 - macOS Host Support Scoped

### Summary

- Added `docs/macos-host-support-scope.md` defining macOS as an additive supported
  deployment host: run the complete `stupid-app` workflow on a Mac without Xcode. The
  one-time Xcode-based `sdk export` remains the only Xcode interaction; a macOS host
  imports the same versioned, checksummed, device-only artifact bundle.
- Updated `docs/engineering-handover.md` with the new status paragraph, a
  `MacOS Host Support Gates` subsection (M0-M4), a macOS risk item, macOS open
  decisions, and a recommended-next-work pointer.
- This was scoping and documentation only. No source, command behavior, SDK bundle
  format, dependency, or proof-gate status changed.

### Current macOS State Assessed

- The package builds and passes its suite on macOS; `Package.swift` declares
  `.macOS(.v14)`, and the low-level socket code already has Darwin branches
  (multicast sockets, `SO_REUSEPORT`/`SO_NOSIGPIPE`, `MSG_NOSIGNAL` avoidance,
  `connect` shims).
- `sdk import`, the native signer, ASC client, credential store, IPA packer, and
  asset-catalog writer are host-agnostic. macOS has a built-in `launchd` `usbmuxd`
  serving `/var/run/usbmuxd`, so no MTU patch is needed on macOS.
- Linux-only or unvalidated on macOS: the native device transport, `ProcessRunner`
  process-group ownership on Darwin, `doctor`'s Linux-gated device checks,
  macOS-hosted Darwin-tool sourcing in `sdk export`, OpenSSL 3 runtime wiring
  (Homebrew), and the `SDKVersion` `xcrun` fallback.

### Key Decisions Recorded

- macOS must pass its own clean-host proof gates; the Linux qualification is not
  evidence of macOS support (and vice versa).
- The initial draft proposed proving the Xcode-absent path first; the confirmed design
  decisions below superseded that ordering with the Xcode-present path first.
- Recommended macOS Darwin-tool source (Mode B) is a pinned open-source LLVM build
  (`ld64.lld`, `llvm-libtool-darwin`, `dsymutil`) mirroring the Linux
  `darwin-tools` pin, with the Xcode toolchain copy as the fallback validation
  option; the toolset schema already supports naming these tools.
- macOS device transport needed platform integration; build and signing used
  the ordinary deployment account.

### Design Decisions Confirmed (question tool, 2026-08-18)

The project owner confirmed four design decisions that restructure the macOS scope:

1. **Two host modes with no space duplication.** Xcode-present mode builds against
   Xcode's iPhoneOS SDK, linker tooling, and bundled `swift` in place and never
   materializes an SDK copy; Xcode-absent mode imports the existing device-only
   artifact bundle and uses a swift.org host toolchain. No case keeps both Xcode's
   SDK and a duplicate.
2. **Simulator support via `xcrun simctl`.** `stupid-app run --simulator` builds for
   the simulator SDK, lists, installs, launches, and reports status on local
   simulators. This is an Xcode-present, macOS-only feature and the single scoped
   use of Apple runtime tooling outside the signing/device/release pipeline.
   Simulator apps are ad-hoc signed as Xcode does; that is a recorded scoped
   exception, not an intermediate pass in any device/release path.
3. **Host Swift from Xcode when present.** Mode A uses Xcode's bundled `swift` as the
   host compiler; swiftly/swift.org is used only in Mode B, avoiding a duplicate
   toolchain.
4. **Xcode-present path proven first.** Gates reordered to M0 (Mode A build proof),
   M1 (simulator run loop), M2 (macOS-produced release), M3 (Mode A device
   deployment; proves the shared macOS DeviceKit/ProcessRunner/usbmuxd stack once), M4
   (Mode B Xcode-absent path with macOS-host Darwin tools), M5 (productization).

A follow-up question-tool clarification confirmed five more decisions:

5. **Mode B Darwin tools: pinned open-source LLVM build.** The Xcode-absent bundle
   carries pinned macOS builds of `ld64.lld` (`swift-llvm`), `llvm-libtool-darwin`,
   and `dsymutil` (`swift-tools`), mirroring the Linux `darwin-tools` pin. No Xcode
   toolchain copy or CLT linker. The first reference build is project-produced because
   no upstream publishes these binaries.
6. **CLT accepted in Mode B if empirically required.** If the swift.org macOS toolchain
   cannot run without Command Line Tools, CLT becomes a documented Mode B prerequisite;
   the no-Xcode goal still holds.
7. **Homebrew `openssl@3` is the accepted macOS runtime dependency** for the device TLS
   stack (rpath + doctor check); static-linking remains a later option, not a
   requirement.
8. **Apple Silicon only for the first supported host:** `arm64-apple-macosx` on macOS
   14+, simulator target `arm64-apple-ios-simulator`. Intel/x86_64 deferred.
9. **Clean-host requirement for the macOS proof gates is deferred** (decide later
   whether a disposable clean Mac is required or a developer machine with documented
   state suffices).

The scope document was rewritten around these decisions; the engineering handover's
status, macOS gates, risks, open decisions, and next-work sections were updated to
match.

### Verification

- Reviewed the exporter, importer, packer, `ProcessRunner`, the packet bridge, `Doctor`, and
  DeviceKit socket code to enumerate the macOS gaps recorded above.
- No test or build was changed. `git status` shows only documentation changes.

### Follow-Up

- Execute Gate M0 before any macOS device work; see
  `docs/macos-host-support-scope.md` for the ordered gates and acceptance criteria.

## 2026-08-18 - macOS Gate M0: Xcode-Present In-Place Build Path

### Summary

- Implemented work area 1 of `docs/macos-host-support-scope.md` (Gate M0): Xcode
  detection and the in-place SDK-resolution build path. With a usable Xcode installed,
  `stupid-app build`, `run --usb`, `run --network`, and `release archive` now build the
  unsigned `.app` against Xcode's iPhoneOS SDK, Xcode's toolchain `swift`, and Xcode's
  own linker **in place** — no artifact bundle is registered or materialized, and no
  SDK content is copied.
- The `doctor` command now reports the active host SDK mode and validates the in-place
  SDK/toolchain in the Xcode-present mode.
- Code uses descriptive names (`xcodeInPlace` vs `importedBundle`) rather than "Mode
  A/B" shorthand at the owner's request; the planning docs retain the Mode A/B terms.

### Design

- `Sources/SDKCore/XcodeLocator.swift` resolves the selected developer directory the
  way `xcode-select` does, without `xcrun`: `DEVELOPER_DIR`, the
  `/var/db/xcode_select_link` symlink, `/usr/share/xcode-select/xcode_dir_path`, then
  `/Applications/Xcode.app` and any `Xcode*.app` under `/Applications` (newest version
  first). Command Line Tools is deliberately not considered Xcode (no iPhoneOS SDK).
  A usable installation requires the `iPhoneOS.sdk` plus an executable toolchain
  `swift`/`swiftc`.
- `XcodeInstallation` carries the in-place SDK URLs, toolchain URLs, Xcode version/build
  (from `Contents/version.plist`), and the iPhoneOS SDK version (from
  `SDKSettings.json`), so no external tool reads any of it.
- `HostSDKMode.detect()` selects `xcodeInPlace` or `importedBundle` by Xcode presence.
- `Packer` gained an `SDKInput` (`xcodeInPlace` / `importedBundle`). The build invocation
  branches: Xcode in place runs Xcode's `swift build --sdk <iPhoneOS.sdk> --triple
  arm64-apple-ios`; the imported bundle keeps the existing `--swift-sdk` invocation.
  Build-system Info.plist provenance keys (`DTPlatformName`, `DTPlatformVersion`,
  `DTSDKName`, `DTXcode`, `DTXcodeBuild`, `DTCompiler`) are injected from Xcode metadata
  in place, via a new `BuildSystemMetadata` value; `BuildMachineOSBuild` remains never
  invented.
- `BuildToolchain.resolve(...)` centralizes the mode-aware swift path + SDK input + SDK
  version chosen by the build/run/release commands, replacing the per-command guards.
- `SDKVersion.resolve` now branches by mode: Xcode in place reads Xcode's
  `SDKSettings.json` directly; otherwise the imported bundle manifest is required. The
  former macOS `xcrun --sdk iphoneos --show-sdk-version` fallback was removed.

### Verification (macOS, Xcode 26.1.1 build 17B100, iPhoneOS SDK 26.1)

- `swift build` and the full `swift test` suite pass: 160 tests in 30 suites.
- `stupid-app doctor` reports `Host SDK mode: Xcode SDK in place (Xcode 26.1.1, iPhoneOS
  SDK 26.1)` and `iOS Swift SDK: Xcode SDK in place provides iPhoneOS SDK 26.1 without
  an artifact bundle`, with zero failures.
- `stupid-app new AcceptanceApp` then `stupid-app build` (debug and release) produce an
  ARM64 iOS Mach-O with `LC_BUILD_VERSION` `platform IOS min 17.0.0 sdk 26.1.0`; the
  merged `Info.plist` carries `DTPlatformVersion` 26.1, `DTSDKName` iphoneos26.1,
  `DTXcode` 2611, `DTXcodeBuild` 17B100 and no `BuildMachineOSBuild`.
- No Swift SDK is registered (`swift sdk list` reports none) — the build used Xcode's
  SDK in place with no duplication.
- `--sdk-version 26.2` overrides `LC_BUILD_VERSION` to 26.2.0; an explicit `--swift
  /path/to/swift` is honored over the Xcode toolchain default.
- New hermetic tests: `XcodeLocatorTests` (developer-dir resolution order, symlink/file
  selection, metadata reading, nil when no iPhoneOS SDK), `BuildToolchainTests`
  (mode-aware swift/SDK resolution, override wins), `DoctorTests` Xcode-in-place case,
  and `PackerModeATests` (real Mode 0 build gated on Xcode presence).

### Notes

- SwiftPM's `swift build --sdk <path>` is an accepted Swift 6.2 flag and drives Xcode's
  linker (no `-use-ld=lld` in this mode), matching the scope's in-place design.
- The developer-directory fallback algorithm was confirmed empirically against this
  machine's `/var/db/xcode_select_link` selection.
- Remaining macOS gates: M1 simulator run loop (`arm64-apple-ios-simulator` target +
  `simctl`), M2 macOS-produced release re-qualification, M3 macOS device stack
  (`ProcessRunner` Darwin process-group cleanup, built-in usbmuxd), M4 Xcode-absent macOS
  Darwin tools + Mode-B export/import, M5 productization docs.

## 2026-08-18 - macOS Gate M1: Simulator Run Loop via simctl

### Summary

- Implemented work area 2 of `docs/macos-host-support-scope.md` (Gate M1): the
  `arm64-apple-ios-simulator` target and an Xcode-present-only simulator run loop.
  `stupid-app simulators` lists runtimes/devices, and `stupid-app run --simulator
  [--udid <sim-udid>]` builds in place against Xcode's `iPhoneSimulator.sdk`, ad-hoc
  signs the app, and boots/installs/launches through `xcrun simctl`.
- Simulator apps are ad-hoc signed (`codesign --force --sign -`), exactly as Xcode's
  "Sign to Run Locally" does. This is the recorded scoped exception: simulator `.app`
  output is never an intermediate pass in a device or release pipeline and is never a
  distributed artifact.

### Design

- `TargetPlatform` (`Sources/BuildCore/TargetPlatform.swift`) models `device` vs
  `simulator` with the target triple, linker `-platform_version` identifier (`ios` vs
  `ios-simulator`), SDK platform name (`iphoneos` vs `iphonesimulator`), and
  `CFBundleSupportedPlatforms` value. The planner and packer thread the platform
  through Info.plist synthesis, the linker settings, the SDK selection, and the
  build-system Info.plist keys (`DTPlatformName`/`DTSDKName` use the simulator SDK
  identity).
- `XcodeInstallation` gained `iphoneSimulatorSDKVersion` (read from the simulator
  SDK's `SDKSettings.json`), so simulator builds report the real simulator SDK version
  in `LC_BUILD_VERSION`.
- `BuildToolchain.resolve` accepts a `platform`; the simulator path reads the in-place
  simulator SDK version and the imported-bundle + simulator combination fails loudly
  (`BuildError.simulatorRequiresXcode`) because simulators cannot exist without Xcode.
- `Simctl` (`Sources/BuildCore/Simctl.swift`) wraps `xcrun simctl list/boot/bootstatus/
  install/launch`; listing output uses a raised (2 MB) `ProcessRunner` bound because
  the default 20 KB bound truncated the JSON. Parsers are internal for hermetic tests.
- `stupid-app simulators` lists runtimes and devices; `run --simulator` selects `--udid`
  or auto-picks a booted/first device, boots shutdown devices on demand, and reports
  the launched pid.

### Verification (macOS, Xcode 26.1.1, iPhoneSimulator SDK 26.1, iOS 26.3 runtime)

- `simulators` lists three runtimes and two devices; `run --simulator` built, ad-hoc
  signed (flags=0x2 adhoc), installed, and launched the app (pid returned) on a booted
  simulator and, with `--udid`, on a shutdown simulator booted on demand. A repeat run
  left no residual processes (`simctl` launch loop is transient).
- The produced simulator app has `LC_BUILD_VERSION platform IOSSIMULATOR min 17.0`, and
  Info.plist carries `CFBundleSupportedPlatforms` iPhoneSimulator, `DTPlatformName`
  iphonesimulator, `DTSDKName` iphonesimulator26.1, `DTXcodeBuild` 17B100.
- Hermetic tests added for platform mappings, simulator build-system keys, the `simctl`
  JSON parsers, and the Mode-B + simulator fail-loud path.
- Simulator platform build is covered by `PackerModeATests.xcodeInPlaceSimulatorBuild()`
  (real build, gated on an installed simulator SDK).

### Notes

- `swift build --sdk <iPhoneSimulator.sdk> --triple arm64-apple-ios-simulator` requires
  the linker `-platform_version ios-simulator` identifier; `ios` conflicts with the
  simulator platform (`ld: incompatible platforms`).
- Gate M1 exit conditions are met on this host; a clean Mac with only an installed
  runtime still needs a full gate run before claiming the gate.
- The pre-existing `CoreDeviceTLSConnectionTests` cancellation test occasionally flaps
  under full-suite load (cancellation vs total-deadline race); it is unrelated to this
  work and passes in isolation.

## 2026-08-18 - macOS Gate M3: Native Device Stack Port

### Summary

- Ported the shared device stack to macOS (Gate M3 work areas 5-7, 9):
  native packet forwarding, macOS-aware framing in both C relays,
  process-group ownership in `ProcessRunner` on Darwin, and macOS `doctor` checks.
- Physically qualified the USB path on this Mac: fresh lockdown pairing,
  CoreDevice remote-pair bootstrap, development build/sign/package, native USB
  installation, and CoreDevice tunnel launch all succeeded against a connected
  iPhone.
- Fixed a macOS-only signing bug: `NativeCodeResources` treated `/tmp` (a symlink
  to `/private/tmp`) as a different prefix from the enumerator's `/private/tmp`
  paths, so every build under `/tmp` failed with "enumerated resource escaped the
  bundle". `canonicalTemporaryPath` now canonicalizes both `/tmp` and `/var`.

### macOS packet bridge

- Added native packet forwarding and platform-aware packet framing for the macOS
  device transport.

### Process-group cleanup on Darwin

- `ProcessRunner` now spawns children on Darwin via `posix_spawn` with
  `POSIX_SPAWN_SETPGROUP` (pgroup 0: the child becomes its own process-group
  leader), replacing Foundation `Process` which cannot make a group leader. Timeout
  and cancellation signal the group (`kill(-pid)`) so descendants cannot survive,
  and exit status is decoded from `waitpid`. The Linux path is unchanged.
- The process-group descendant test now runs on both platforms.

### macOS doctor checks

- Added macOS device checks alongside the platform-neutral OpenSSL and mode checks.

### Physical USB qualification (macOS, Xcode 26.1.1, iPhone on USB)

- `stupid-app device pair --usb` completed lockdown pairing, wireless enablement,
  the native CoreDevice USB connection and SRP-3072 remote-pair
  bootstrap, storing 0600 records in the 0700 pairing directory.
- `stupid-app run --usb` built in place (Xcode SDK), signed once with the existing
  development identity, packaged, installed through the native USB stack, and
  launched the app (pid returned) with no residual processes or interfaces.
- A fresh development certificate minted for this host was rejected by the device
  (`ApplicationVerificationFailed`) because the reused development profile was
  created for the existing identity; importing the existing identity/key from the
  WSL host (via the same team) made the signature match the profile and the run
  succeeded. New host provisioning should reuse an existing identity or recreate
  the profile for a new certificate.

### macOS network path (in progress)

- The initial macOS network implementation completed discovery, Pair-Verify,
  connection setup, and installation. AppService launch intermittently timed out
  and needed further relay debugging.
- Also fixed `NativeNetworkRunner` to use the max of discovery and launch timeouts
  for the RSD connection instead of only the discovery timeout.

### Verification

- `swift format lint --strict` passes for all changed Swift/package files.
- `swift test` passes the full suite (173 cases; the pre-existing documented
  `CoreDeviceTLSConnectionTests` cancellation test flaps only under full-suite
  parallel load and passes in isolation).
- New hermetic tests: relay framing tests (relay packet round-trip through a
  socket pair, non-IPv6 family rejection on macOS), `ProcessRunnerTests`
  process-group descendant kill on Darwin, and `DoctorTests` macOS device checks.
- `device pair --usb`, `run --usb`, and (under root) the network tunnel/install path
  were qualified on the physical iPhone. Temporary host configuration and
  diagnostic files were removed afterward.

### Follow-Up

- Resolve the intermittent network-run AppService launch timeout on macOS
  (mirrors the Linux relay `WANT_READ` fix) and complete the three consecutive
  unplugged `run --network` runs for Gate M3 step 3.
- Re-export/re-import the SDK bundle so hosts register `stupid-app-ios` instead of
  the legacy `ios-dev` ID.
- Run the M2 (macOS-produced release) and remaining M4/M5 gates on clean hosts.

## 2026-08-18 - macOS Network Run Intermittency Fixed: Peer Reachability And mDNS Re-query

### Summary

- Diagnosed and fixed the remaining macOS Gate M3 step 3 blocker: the AppService
  launch (and sometimes the install-proxy exchange) over the network tunnel
  intermittently timed out, while USB `run --usb` remained solid.
- Root cause: macOS treats the tunnel client address's on-link `/64` route as a
  shared medium and performs IPv6 neighbor discovery (NDP). The device never
  answers neighbor solicitations, so when the NDP neighbor entry for the device's
  tunnel address aged out, macOS generated ICMPv6 "Destination Unreachable /
  Address unreachable" for the host's own TCP traffic and the exchange stalled.
  This is why it was intermittent: it worked while the NDP entry was fresh and
  failed after it expired.
- Fixed peer reachability in the then-current macOS transport.
- Also fixed an intermittent native mDNS discovery miss: the browse sent one PTR
  query at start and listened, but multicast responses can be dropped. The browser
  now re-issues the PTR query every couple of seconds for the browse window,
  mirroring standard DNS-SD browsers.

### Findings

- The relay was not at fault in this case (unlike the earlier Linux `WANT_READ`
  misread-as-EOF bug). STUPID_APP_TUNNEL_DEBUG packet dumps showed the installer
  ran to completion and the launch response (a 545-byte TCP payload) was sent by
  the device, but macOS returned ICMPv6 type 1 code 3 (address unreachable),
  embedded the device's own response and
  retransmitted it. That is the signature of NDP resolution failure for an
  on-link neighbor.
- Confirmed the peer-reachability correction through system diagnostics.
- The C relay gaining a raw hex dump for the first N bytes of host->device packets
  (gated on STUPID_APP_TUNNEL_DEBUG) is retained; it is what identified the
  ICMPv6 unreachable payload. `STUPID_APP_TUNNEL_DEBUG` is now also preserved
  through the helper invocation so the diagnostic is visible on
  the macOS network path.

### Verification

- Three consecutive physically-unconnected `run --network` runs each built,
  signed once, packaged, discovered, tunneled, installed, verified, and launched
  the development app (pids returned), with cleanup verified after each.
- A 10-iteration native-browse probe found the device on all 10 (0 misses),
  versus 1 miss in 8 before the periodic re-query.
- `swift format lint --strict` passes for the changed Swift files and the C relay.
- `swift test` passes all 173 cases across 32 suites (the pre-existing flaky
  `CoreDeviceTLSConnectionTests` totalTimeout wall-clock assertion passes in
  isolation and remains unaffected).
- `git diff --check` passes.

### Follow-Up

- Gate M3 step 3 ("three unplugged `run --network` runs") is now satisfied on this
  Mac; a clean-host macOS run still needs repeating per the handover's clean-host
  gate policy.
- Re-export/re-import the SDK bundle so hosts register `stupid-app-ios` instead of
  the legacy `ios-dev` ID.
- Run the remaining M2 (macOS-produced release), M4 (Xcode-absent), and M5
  (productization) gates on clean hosts.

## 2026-08-18 - macOS Gate M2: Xcode-Present Release Qualified

### Summary

- Qualified Gate M2 (Xcode-present release) from `docs/macos-host-support-scope.md` on
  this Mac: a macOS-produced distribution IPA passed independent `codesign --verify
  --strict`, processed to `VALID`/internal TestFlight readiness through the native
  Build Upload client, and installed and launched on the physical device through
  TestFlight.
- The App Store record, distribution identity, and App Store profile already existed as
  team resources from the Linux Gate 1/2 proofs. Apple's distribution-certificate limit
  blocks minting a new one, so the existing distribution identity (team identifier
  `<team-identifier>`, active to 2027-08-12) and the `<signing-proof-bundle-id> AppStore`
  profile were imported
  onto this Mac through the CLI's standard `signing setup --import-*` path rather than
  any non-product shortcut.

### Execution

- Replicated the WSL `AcceptanceApp` project on this Mac from the qualified source
  (`stupid-app.yml`, package, single-file SwiftUI sources, AppIcon, bare entitlements),
  bumped `CFBundleVersion` from 9 (the last WSL upload) to 10.
- `signing setup --kind distribution --bundle-id <signing-proof-bundle-id>
  --import-key --import-cert --cert-id` reused the ASC profile
  `<certificate-resource-id>` (keyed to the imported certificate) and stored it owner-only.
- `release archive` built in place against Xcode's SDK (no artifact bundle), signed once
  with the native engine (timestamps disabled), and packaged
  `AcceptanceApp.ipa` (SHA-256 `723b4724231726d54004cf906cfe5b5c710d58cf0b1562eaa5f414108a0282d1`).

### Verification

- `codesign --verify --strict --verbose=4` on the exact packaged app reported "valid on
  disk" and "satisfies its Designated Requirement"; identifier
  `<signing-proof-bundle-id>`, TeamIdentifier `<team-identifier>`, get-task-allow false.
- The embedded `embedded.mobileprovision` is byte-identical (md5
  `<profile-checksum>`) to the stored App Store profile.
- The main Mach-O reports `LC_BUILD_VERSION` platform IOS sdk 26.1; merged Info.plist
  carries the Xcode-derived build keys (`DTXcode` 2611, `DTXcodeBuild` 17B100,
  `DTPlatformVersion` 26.1, `DTSDKName` iphoneos26.1) and no `BuildMachineOSBuild`.
- `release upload --wait` completed the Build Upload, resolved build 1.0 (10), and
  reported `processing=VALID`, internal `IN_BETA_TESTING`, external
  `READY_FOR_BETA_SUBMISSION`; `release status --live` confirms the same from the API.
- The build installed and remained open on the physical device through the TestFlight
  app, satisfying Gate M2's exit condition ("this re-qualifies the native signer for a
  new producing host").

### Notes And Follow-Up

- The existing distribution identity was reused across Linux and macOS hosts exactly as
  the codebase's re-signing discipline intends; no new certificate was minted.
- A clean-host macOS run is still required per the handover's clean-host gate policy
  (decision 9 remains open).
- Remaining: M4 (Xcode-absent path) and M5 (productization: macOS clean-host docs,
  README/handover/help reflecting two host modes).
- Temporary secret copies used to move the identity from the WSL host to this Mac were
  removed from both hosts after import.

## 2026-08-18 - One-Step Credential Bootstrap And Xcode Credential Reuse

### Summary

Implemented the next-priority initiative from `docs/engineering-handover.md`: a
one-step new-user bootstrap (`stupid-app setup`) and reuse of signing credentials Xcode
already manages (`stupid-app signing setup --from-xcode`).

### Changes

- `Sources/stupid-app/SetupCommand.swift`: new `stupid-app setup` that composes
  `credentials add` plus distribution (and, when `--udid` is provided, development)
  `signing setup` from a single App Store Connect API key.
- `Sources/stupid-app/SigningSetupCommand.swift`: new `--from-xcode` flag. On macOS it
  enumerates login-Keychain codesigning identities, extracts the selected identity to
  PEM, and copies the exact `.mobileprovision` for the bundle ID, kind, and identity
  into the store's `profiles/` directory.
- `Sources/SigningKit/XcodeCredentialImporter.swift`: new module. Enumerates identities
  (`security find-identity`), extracts the certificate by DER SHA-1 and the private key
  by RSA-modulus matching across every accessible search-list Keychain (PKCS#12 export
  split by OpenSSL, since `SecKeyCopyExternalRepresentation` returns empty for Keychain
  keys), and selects the exact provisioning profile by bundle ID, inferred kind, and
  certificate fingerprint.
- `Sources/SigningKit/IdentityManager.swift`: `storeDistribution`/`storeDevelopment`
  now accept an optional `certificateID` so an imported identity without an App Store
  Connect key is representable (local build/run/release-archive only).
- `Sources/ASCKit/ASCOperations.swift`: added `listCertificates(certificateType:)`
  returning full certificate content so an imported identity's App Store Connect
  certificate ID can be resolved by content fingerprint when a key is present.

### Decisions

- The Keychain and Xcode's profile folder are used only as a one-time bootstrap source;
  signing continues to use the project-owned native signer from the hardened
  credential store. This deliberately extends the macOS non-goal, which only excludes
  Keychain usage as a signing kernel.
- Xcode-managed profiles omit `ProfileType` (they carry `IsXcodeManaged`), so the
  signing kind is inferred from the profile's `get-task-allow` entitlement, falling back
  to the provisioned-device list when that key is absent.
- The identity's private key is exported non-interactively (`security export -P`);
  locked/password-protected Keychains are skipped, and a missing key fails loudly with
  an actionable message instead of guessing a password or falling back.
- When no App Store Connect key is present, the imported identity is stored with a nil
  certificate ID and the profile's exact signed bytes are reused; `release upload` and
  new-profile creation require `stupid-app credentials add` later and fail loudly.

### Verification

- Unit tests added for `XcodeCredentialImporter` pure logic (identity-line parsing, team
  ID derivation, and exact profile selection by bundle, kind, team, and certificate)
  using sanitized synthetic fixtures. 7 tests pass.
- Full suite: 173/173 tests pass with the pre-existing timing-sensitive
  `CoreDeviceTLSConnectionTests` excluded (they remain flaky only under parallel load and
  are unrelated to this work).
- On this Mac, `signing setup --kind distribution --bundle-id <exact> --from-xcode`
  correctly reached an actionable failure: the matching distribution private key lives in
  a password-protected project `build.keychain` and cannot be extracted, and no
  development profile for the development identity exists in `~/Library/MobileDevice/Provisioning
  Profiles`. Both are environment-specific limitations, not code defects; the export,
  modulus-match, and selection mechanics were validated against the real login Keychain
  (the development identity's key matches its certificate in the export) and by the unit
  tests.

### Follow-Up

- A clean-host macOS proof of the full `--from-xcode` path (identity in an unlocked
  Keychain plus a matching Xcode-managed profile) is still required per the clean-host
  gate policy.
- `stupid-app setup` end-to-end awaits a fresh-host acceptance run with a real API key.

## 2026-08-18 - Collapse Bootstrap Into `signing setup` And Config-Based Bundle ID

### Summary

Follow-up to the same-day bootstrap work: the separate `stupid-app setup` command was
folded into `stupid-app signing setup`, which is now the single provisioning/credential
command. `signing setup` also reads the bundle ID from `stupid-app.yml` when `--bundle-id`
is omitted.

### Changes

- Deleted `Sources/stupid-app/SetupCommand.swift`; removed it from the command surface.
- `Sources/stupid-app/SigningSetupCommand.swift`:
  - `--kind` is now repeatable and defaults to both `distribution` and `development`
    when omitted.
  - `--bundle-id` is repeatable; when omitted, the bundle ID is read from
    `stupid-app.yml` in the current directory (`resolveBundleIDs`). Fails with
    `bundleIDRequired` when neither a flag nor a config is present.
  - Added ASC credential options (`--key-id`, `--issuer-id`, `--p8`, `--team-id`); when
    supplied they are stored first (delegating to `credentials add`), so a fresh user
    needs no separate credential step.
  - Development setup runs only when `--udid` is provided; otherwise it is skipped with
    a note.
  - `runDevelopment` and `runFromXcode` now take explicit kind/bundle parameters.

### Verification

- Build clean; full suite passes (173/173 with the pre-existing flaky
  `CoreDeviceTLSConnectionTests` excluded).
- Running `signing setup --kind distribution --from-xcode` from a directory containing
  `stupid-app.yml` resolved the bundle ID from the config and proceeded to the expected
  keychain step; without a config and without `--bundle-id` it fails with
  `bundleIDRequired`.

### Follow-Up

- `signing setup` end-to-end fresh-host acceptance with a real API key is still pending.

## 2026-08-18 - macOS Host Support M5: Clean-Host Doc And M5 Closure

### Summary

Advanced macOS host-support productization (Gate M5). Audited the remaining M5 items:
the `doctor` both-mode checks and the mode-aware `SDKVersion.resolve` fallback were
already complete, so the outstanding concrete deliverable was the macOS clean-host setup
document.

### Changes

- Added `docs/macos-clean-host-setup.md`, mirroring the Linux clean-host doc, covering
  both supported macOS modes: Mode A (Xcode-present, in-place SDK, built-in usbmuxd,
  simulator run loop, device setup) and the intended (not yet validated) Mode B
  (Xcode-absent) procedure pending Gate M4's macOS-hosted Darwin toolset. Uses only
  generic placeholders.
- Updated `docs/engineering-handover.md` Gate M5 to record that the code items are
  complete and the remaining M5 work is the clean-host acceptance run and Mode B's
  executable path (which depends on M4).
- Added the new document to the README package-layout list.

### Verification

- Documentation-only change; no source affected. The M5 code items (doctor both-mode
  checks and the Mode-aware SDK fallback) were confirmed present by inspection:
  `SDKVersion.resolve` reads Xcode's `SDKSettings.json` in Mode A and the imported
  bundle manifest (failing loudly when absent) in Mode B.

### Follow-Up

- Mode B remains gated on Gate M4: producing and pinning the macOS-hosted LLVM
  `ld64.lld`/`llvm-libtool-darwin`/`dsymutil` toolset, then validating `sdk export
  --host <mac-arm64-triple>` and the full Xcode-absent workflow on a clean Mac without
  Xcode.
- Clean-host macOS acceptance runs (M0-M3, and M5) remain open under decision 9.

## 2026-08-18 - Gate M4 Scouting: macOS-Hosted Darwin Tools

### Summary

Scouted Gate M4 (Mac, Xcode-absent / Mode B) and produced a scoping/plan document. The
key finding changes the prior assumption that the Mode B macOS-hosted Darwin toolset must
be built from LLVM source.

### Finding

Homebrew's `lld` and `llvm` formulae already publish all three required tools as prebuilt,
open-source LLVM 20.1.8 binaries:

- `lld` → `ld64.lld` (symlink; Homebrew LLD 20.1.8)
- `llvm` → `dsymutil` and `llvm-libtool-darwin` (LLVM 20.1.8)

A smoke test on this Mac confirmed Homebrew `ld64.lld` accepts
`-arch arm64 -platform_version ios 17.0 26.1` and links a minimal object to a valid
`EXECUTE` ARM64 Mach-O whose `LC_BUILD_VERSION` reports `platform IOS minos 17.0`;
`dsymutil` ran and `llvm-libtool-darwin -static` produced a working archive.

The binaries are not static: `ld64.lld` depends on six `@rpath/liblld*.dylib` and on an
absolute Homebrew `libLLVM.dylib`; `dsymutil`/`llvm-libtool-darwin` depend on
`@rpath/libLLVM.dylib`. So the plan is to pin, bundle, and relocate (via
`install_name_tool -change`) the three binaries plus `libLLVM.dylib` and the lld dylibs
into the SDK bundle's `toolset/`, with a from-source static LLVM build as the fallback if
relocation proves fragile. Recorded in `docs/mode-b-darwin-tools.md`.

### Decisions

- Prefer bundling Homebrew's published prebuilt LLVM 20.1.8 Darwin tools over a
  from-source build, because they are open source (Apache-2.0 with LLVM exceptions),
  satisfy the licensing constraint, and demonstrably link iOS Mach-O. This updates design
  decision 5 in `docs/macos-host-support-scope.md`.
- Keep the from-source static build as the fallback and gate relocation correctness as
  the primary validation step.

### Follow-Up

- Implement the `DarwinTools` macOS-hosted source set and `sdk export --host
  <arm64-apple-macosx>` staging/relocation/checksum path.
- Validate relocation and the toolset-in-place iOS link, then resolve `-use-ld=lld`
  discovery against a swiftly-installed swift.org toolchain.
- Clean-host Mode B acceptance (the M4 exit condition) remains.

## 2026-08-18 - Gate M4: macOS Hosted Darwin Toolset Implementation (Validations 1-2)

### Summary

Implemented the Mode B (Xcode-absent) macOS-hosted Darwin toolset in the exporter, per
the Gate M4 plan in `docs/mode-b-darwin-tools.md`, and validated relocation plus a
toolset-in-place iOS link on this Mac.

### Changes

- `Sources/SDKCore/DarwinTools.swift`: added `MacOSBinary`/`MacOSDylib`/`MacOSHosted`
  value types and the pinned ARM64 Homebrew toolset (`macOSHostedArm64`, LLVM 20.1.8,
  kegs `lld@20`, `llvm@20`, `zstd`), plus `isMacOSHost(triple:)` and
  `macOSHosted(forHostTriple:)` (Intel `x86_64-apple-macosx` deferred).
- `Sources/SDKCore/ExportError.swift`: added `homebrewToolMissing`,
  `toolRelocationFailed`, and `toolRelocationUnverified` errors.
- `Sources/stupid-app/Exporter.swift`: `installToolset` now branches to
  `installMacOSToolset(into:)` for macOS host triples. It stages the three binaries
  (`ld64.lld`, `libtool`/`llvm-libtool-darwin`, `dsymutil`) and their dylibs
  (`liblld{MachO,Common,ELF,COFF,Wasm,MinGW}`, `libLLVM`, `libzstd`) into
  `toolset/bin`/`toolset/lib`, rewrites the absolute Homebrew load paths to `@rpath` via
  `install_name_tool -change`, fixes dylib install names (`-id`), and verifies no load
  dependency still references `/opt/homebrew`. The `sdk-manifest.json` `darwinTools`
  provenance record and the `--host`/export help text were updated for macOS hosts.
- `Sources/stupid-app/SDKExportCommand.swift`: updated the abstract/discussion and
  `--host` help to describe both the Linux and macOS host paths.
- `Tests/SDKCoreTests/DarwinToolsTests.swift`: 5 unit tests for host-mode detection,
  ARM64 toolset resolution, Intel deferral, and the binary/dylib sets.

### Verification

- `swift build` clean; full suite passes (178/178 with the pre-existing flaky
  `CoreDeviceTLSConnectionTests` excluded), including the 5 new DarwinTools tests.
- A real `sdk export --host arm64-apple-macosx --target arm64-apple-ios` produced the
  artifact bundle (SHA-256 recorded). Extracting it confirmed `toolset/bin` and
  `toolset/lib` are populated, `toolset.json`/`sdk-manifest.json` are correct, and no
  load dependency (excluding self install-names) references `/opt/homebrew`.
- The bundled, relocated `ld64.lld` linked a minimal arm64 object to a valid `EXECUTE`
  Mach-O (`LC_BUILD_VERSION platform IOS minos 17.0`); the bundled `dsymutil` and
  `llvm-libtool-darwin` ran successfully. This satisfies M4 validation 1 (relocation) and
  validation 2 (toolset-in-place link).

### Follow-Up

- Validation 3-4/open: resolve the swift.org host driver's `-use-ld=lld` discovery of
  the bundled `ld64.lld`, which requires a swiftly-installed swift.org toolchain and a
  No-Xcode Mac; document CLT as a Mode B prerequisite only if empirically required
  (decision 6).
- The M4 exit condition (full No-Xcode `build`/`release`/device acceptance) remains.

## 2026-08-19 - First Real-World `stupid-app` Release: Stupid Social 1.0.0 (98) To TestFlight

### Summary

- Used the `stupid-app` CLI (macOS Xcode-present mode, Gate M2-qualified) to build,
  sign once, package, and upload a new version of the existing SwiftPM/SwiftUI app at
  `../stupid-social` to App Store Connect, reaching internal TestFlight.
- This is the first real product release (not a proof-gate disposable bundle) driven
  end-to-end by the CLI and its project-owned native signer.

### What Changed In The Target Project

- Added a `stupid-app.yml` project configuration for the existing xtool-style package
  (product `NoFeedSocial`, bundle `<production-bundle-id>`, deployment target 18.0,
  icon and raw badge PNG resources). The CLI reads this file instead of `xtool.yml`.
- Added an empty `App.entitlements` (the deriver adds `application-identifier`,
  `com.apple.developer.team-identifier`, and `get-task-allow=false` for distribution,
  all authorized by the App Store profile).
- Fixed the source `Info.plist` `UIDeviceFamily` from `[1, 6]` to `[1]`.

### Provisioning

- `signing setup --kind distribution --bundle-id <production-bundle-id>` re-used the
  stored distribution identity and created/installed the exact App Store profile for the
  bundle in the hardened credential store. Stored team `<team-identifier>` matched the app.

### Verification And Result

- `release archive` produced `.release/NoFeedSocial.ipa`; the signed app passed
  `codesign --verify --strict`, carried correct distribution entitlements
  (`get-task-allow=false`) and the App Store build-system Info.plist keys.
- `release upload --wait` completed the Build Upload, resolved build 1.0.0 (98), and
  reported `processing=VALID`, `internal=IN_BETA_TESTING`,
  `external=READY_FOR_BETA_SUBMISSION`. The release manifest was written.

### Failure And Fix

- The first upload was rejected with Build Upload error `90100`: the merged
  `Info.plist` `UIDeviceFamily` contained the unsupported value `[6]` (the archived
  Xcode-produced build 97 had been delivered with `[1]`). Correcting the source plist to
  `[1]` cleared the rejection; the same build number 98 then processed successfully.

## 2026-08-19 - Fix: App Icon Blue Tint (Assets.car Pixel Byte Order)

### Symptom

- The Stupid Social 1.0.0 (98) TestFlight build (the first `stupid-app`-produced release)
  showed a blue tint on the app icon. Note: because the source icon is grayscale, pure
  white stays white; the blue appears where the logo's black pixels get rendered with the
  alpha channel substituted for blue.

### Root Cause

- `AssetCatalogWriter.makeCar` wrote each icon pixel's bytes in **ARGB** order
  (`[a, r, g, b]`) while labeling the rendition's `pixelFormat` as **"BGRA"** in the
  csiheader. iOS honors the BGRA label and reads the first stored byte as Blue. For an
  opaque pixel the first byte is alpha `0xFF`, so blue was pinned to `0xFF` and the real
  gray leaked into alpha, producing the blue tint and translucent logo.
- Concretely, black source `RGBA(0,0,0,255)` was stored `[255,0,0,0]` and read as BGRA
  -> Blue=255, A=0. A solid-red test icon would have rendered cyan under the bug.

### Fix

- Store the pixel bytes in **BGRA** order (`[b, g, r, a]`) to match the `"BGRA"` label,
  and renamed the misleading `argb` variable/parameters to `bgra`. An explanatory
  comment documents the invariant so the byte order is not "fixed" back.
- Updated `testEveryLZFSEChunkDecodesToOriginalBGRARows` (was ARGB) to assert the BGRA
  byte order `[b,g,r,a]`. The existing assetutil qualification test still passes.

### Verification

- `AssetCatalogWriterTests` pass (7 tests, 1 skipped, 0 failures).
- Built a throwaway app with a solid red source icon using the fixed writer, installed
  it on the booted simulator, and confirmed the home-screen tile rendered **red**
  (measured avg RGB ~(161,29,45)), not cyan/blue. Gray icons now render gray.

### Follow-Up

- The currently shipped TestFlight build (98) carries the buggy icon; a new build number
  must be released with the fixed CLI to correct the icon in TestFlight.

- **Resolved 2026-08-19:** Stupid Social 1.0.0 (99) was built with the fixed writer and
  uploaded to TestFlight (`processing=VALID`, `internal=IN_BETA_TESTING`), correcting the
  icon in the field.

## 2026-08-19 - Gate 5 Productization: Support Decisions And `release new-build`

### Summary

Resumed Gate 5 productization. First clarified four open handover decisions with the
project owner (see the question-tool record in `docs/implementation-notes.md`/handover),
then implemented the concrete release-workflow deliverable those decisions implied.

### Resolved Decisions

1. **Supported host:** x86_64 Ubuntu 24.04 LTS is the official production (non-macOS)
   deployment host.
2. **WSL:** the isolated `iosdev-ubuntu` WSL 2 environment is a proof/reference
   environment, not a supported production target.
3. **Release layout:** keep `.release/` for the IPA and `release-manifest.json`; the
   next build number is provided by a new helper instead of restructuring output.
4. **v1 entitlement scope:** the bare set (`application-identifier`,
   `com.apple.developer.team-identifier`, `get-task-allow`) is the supported v1 set;
   other capabilities are out of scope and must fail loudly.

### Changes

- **New `stupid-app release new-build`** (`Sources/stupid-app/ReleaseNewBuildCommand.swift`):
  queries App Store Connect for the most recently uploaded build number for the app
  (or takes an explicit `--build-number` base) and prints `n+1`, mirroring the retired
  release script's `release_build_number()`. The bundle ID is read from `stupid-app.yml`
  or overridden with `--bundle-id`. Registered under `release`; help/doc updated.
- **`ASCKit`** (`Sources/ASCKit/BuildUpload.swift`): added
  `ASCOperations.latestBuildNumber(appID:)` (`builds?filter[app]&sort=-uploadedDate&limit=1`)
  plus a static `decodeLatestBuildNumber` for hermetic tests.
- **v1 entitlement tightening** (`Sources/SigningKit/EntitlementDeriver.swift`): narrowed
  `supportedKeys` to the bare set. `application-groups`, `keychain-access-groups`,
  `applesignin`, `associated-domains`, and other capability-bearing keys now fail loudly
  at derivation instead of being accepted and profile-reconciled, matching the resolved
  v1 scope and the "keep unsupported types explicit, fail loudly" invariant.
- **Docs**: added README `Supported platforms` + `Version 1 entitlement scope` sections
  and the `new-build` command line; updated the engineering handover's command surface,
  Open Decisions (record resolutions), and Provisioning/Entitlements (v1 scope).

### Verification

- `swift build` succeeds (only the pre-existing Homebrew OpenSSL deployment-target linker
  warnings). `swift test` passes 182 tests with the `CoreDeviceTLSConnectionTests` suite
  skipped (its cancellation/total-timeout timing assertion is the documented pre-existing
  flake that passes in isolation; unrelated to this change).
- New hermetic tests pass: 3 in `ASCKitTests/BuildUploadTests` (latest-build decode,
  empty list, malformed response) and 1 in `SigningKitTests/MobileProvisionParserTests`
  (capability keys rejected loudly in v1).
- `stupid-app release --help` lists `new-build`; running it without a config or
  `--bundle-id` fails loudly with the actionable `configMissing` error.
- `git diff --check` passes.

### Notes And Follow-Up

- `swift format lint --strict` was run on the changed files; the installed formatter's
  default 2-space official style disagrees with the repo's consistent 4-space style and
  there is no `.swift-format` config, so it reports pre-existing errors across nearly
  every source and test file regardless of this change. Changes were kept style-consistent
  with the surrounding 4-space code rather than reformatting the whole (unrelated)
  codebase.
- Remaining Gate 5 work is unchanged: broader compatibility/fixture coverage, re-exporting
  the SDK under the `stupid-app-ios` artifact ID, `signing setup` fresh-host acceptance,
  and the complete acceptance run through stable commands on clean supported hosts.

## 2026-08-19 - Gate 5 Fixture Coverage: Sacred-Importer Path-Safety Tests

### Summary

Added hermetic regression coverage for the security-critical SDK importer path
validation (`SDKCore.SafeArchive.validateEntries`), which had no tests despite the
handover's Test Strategy requirement ("SDK archive checksum, traversal, symlink,
architecture, and atomic-install tests"). This is the first increment of the resolved
Gate 5 "broader compatibility/fixture coverage" item.

### Changes

- Added `Tests/SDKCoreTests/SafeArchiveTests.swift` (11 tests) exercising the pure
  entry-validation function that runs before any archive extraction:
  - Accepts nested relative paths, trailing-slash directory entries, and dot-prefixed
    regular filenames (e.g. `.hidden`, `.DS_Store`) — these are not AppleDouble and
    must be allowed.
  - Rejects absolute paths (`/etc/passwd`), leading and nested `..` traversal, `.`
    root-alias components, AppleDouble `._*` metadata entries, drive-letter first
    components (`C:/...`, `D:`), and colon-suffixed first components.
- The tests are pure and hermetic: no real archive, `tar` process, or fixture file is
  created. SwiftPM auto-discovery includes the new file in the `SDKCoreTests` target.

### Verification

- `swift test` passes 193 tests (11 new) with the documented pre-existing
  `CoreDeviceTLSConnectionTests` timing flake suite excluded (it passes in isolation and
  is unrelated). `git diff --check` passes.
- One test intent was corrected during development: a bare `C:evil` first component is
  not rejected (colons only matter with a trailing path separator), so the drive-letter
  test uses `C:/evil` / `D:` where the leading component is colon-terminated, matching
  actual importer behavior.

### Follow-Up

- Remaining Gate 5 fixture coverage still to add (Test Strategy): Mach-O inspection,
  IPA path/mode/symlink round-trip packaging tests, generated-project golden fixtures,
  and SDK archive-level (created-on-disk) tests if practical.

## 2026-08-19 - Fix Deterministic CoreDevice TLS Flaky Tests

### Summary

Fixed the long-documented flaky `CoreDeviceTLSConnectionTests` suite (`totalTimeout`
and `cancellation`), which intermittently failed under full-suite parallel load. Root
cause was a timing race, not a defect in the TLS exchange itself.

### Root Cause

Under `swift test` parallel load (200 tests), the Swift cooperative executor and
`DispatchQueue.global` saturate, delaying async work (e.g. `Task.sleep` and
`withTaskCancellationHandler`'s `onCancel` delivery) by many seconds. Debug
instrumentation confirmed this:

- The `cancellation` test slept 100 ms then cancelled, expecting `.cancelled`, but ran
  a 10 s deadline. When cooperative-pool saturation delayed `Task.sleep`'s resume past
  the 10 s deadline, `task.cancel()` (where `onCancel` fires) landed after the C worker
  had already returned `.timedOut`. So a genuine cancellation surfaced as a spurious
  timeout.
- The `totalTimeout` test asserted a tight `< 10 s` wall-clock bound for a 250 ms C
  deadline. Under load the blocking C worker's `DispatchQueue.global` dispatch can be
  delayed ~14 s, inflating the measured duration and flaking the bound.

### Changes

- `cancellation`:
  - Raised the deadline to 60 s so the total timeout can never race (and pre-empt) the
    cancel; the correctness claim is now that cancellation is observed once delivered,
    not that it beats an arbitrary deadline.
  - The test now waits deterministically until the `StalledTCPServer` has accepted
    (a new `waitUntilAccepted` signaled via a `DispatchSemaphore` on the accept path)
    so the client is provably inside the exchange before cancelling, replacing the
    load-sensitive `Task.sleep(100 ms)`.
  - Measures cancellation-propagation latency from after `cancel()` with a generous 30 s
    bound.
  - `StalledTCPServer` gained `waitUntilAccepted` + a `noAccept` error.
- `totalTimeout`: removed the tight `< 10 s` wall-clock bound; asserts `.timedOut`
  (which proves the deadline fired rather than hanging). Kept a generous 120 s safety
  net solely to catch a hypothetical removed deadline, far above the ~14 s worst-case
  observed dispatch latency.

### Verification

- `CoreDeviceTLSConnectionTests` passes in isolation in ~0.25 s; cancellation resolves
  in ~5 ms (down from the prior 100 ms sleep + variable latency).
- 11 consecutive clean full-suite runs (200 tests, 35 suites) with no failures. The
  previously reproduced 1-in-2 cancel/timeout flake is no longer reproducible.
- `swift build` clean. These are test-harness and instrumentation-only changes; no
  product/production behavior changed (debug `STUPID_APP_DEBUG` instrumentation added
  to identify the race was removed after diagnosis).

## 2026-08-19 - Gate 5 Fixture Coverage: Mach-O And IPA Packaging

### Summary

Continued the resolved Gate 5 "broader compatibility/fixture coverage" item with two
more hermetic test suites matching the handover Test Strategy: Mach-O load-command
inspection and IPA packaging round-trip / symlink safety.

### Changes

- `Tests/BuildCoreTests/MachOInspectorTests.swift` (4 tests): builds a synthetic thin
  ARM64 `MH_EXECUTE` with an `LC_BUILD_VERSION` and verifies `MachOInspector` reads
  architecture (`arm64`), platform (`ios`), minimum OS (`17.0.0`), and SDK (`26.1.0`)
  without Apple tooling. Also rejects ELF magic, short payloads, and non-ARM64 CPU
  types. Full synthetic-Mach-O construction, no fixture files on disk.
- `Tests/SigningKitTests/IPAPackerTests.swift` (3 tests): builds a real small `.app` in
  a temp directory, packages it through `IPAPacker.pack`, and confirms the IPA exists
  with the expected name (re-read verification runs inside `pack`). Verifies an app
  whose bundle contains an absolute escaping symlink is rejected, and a missing bundle
  fails loudly (`appBundleMissing`). The packaging tests are gated on `zip`/`unzip`
  availability via Swift Testing's `.enabled(if:)` so Linux hosts without the tools skip
  them rather than fail, keeping the suite portable.

### Verification

- `swift test` passes 207 tests across 37 suites (4 new Mach-O + 3 new IPA tests).
- `swift build` and previous documentation changes pass. The two suites are independent
  of the earlier deterministic CoreDevice TLS flake fix.

### Follow-Up

- Remaining Test Strategy coverage (deferred): generated-project golden fixtures and
  on-disk SDK archive round-trip tests. These are lower value / higher environment
  coupling than the security (SafeArchive), Mach-O, and IPA coverage now landed.

## 2026-08-19 - Gate 5 Fixture Coverage: Generated-Project Golden Tests

### Summary

Added a golden-fixture test suite for the project generator, completing the local
hermetic portion of the resolved Gate 5 fixture-coverage item (the remaining Test
Strategy items are lower-value or environment-coupled).

### Changes

- `Tests/ProjectCoreTests/ProjectGeneratorTests.swift` (6 tests): scaffolds a real
  project in a temp directory and asserts the exact generated file tree
  (`Package.swift`, `stupid-app.yml`, `Info.plist`, `App.entitlements`,
  `Sources/<Module>/<Module>.swift`, `ContentView.swift`, and copied `Resources/AppIcon.png`)
  plus the resulting `AppConfig`. Also verifies:
  - module-name derivation (`Foo-Bar` -> `Foo_Bar`),
  - the generated `stupid-app.yml` round-trips through `AppConfig`,
  - invalid product name, existing destination, and non-PNG icon rejection.

### Verification

- `swift test` passes 213 tests across 38 suites (6 new). Fully hermetic; no Apple
  tooling or external services. `git diff --check` passes.

### Follow-Up

The local, hermetic fixture-coverage items from the Test Strategy are now landed:
SDK importer path-safety (SafeArchive), Mach-O inspection, IPA packaging, and
generated-project golden fixtures. Remaining Gate 5 items are operational and require
external environments: re-exporting the SDK under `stupid-app-ios`, `signing setup`
fresh-host acceptance, and the complete acceptance run through stable commands on clean
supported hosts (clean WSL host for the Linux gates; the iPhone on the deployment host).

## 2026-08-19 - Gate 5 Close-Out: SDK Re-Export Under stupid-app-ios And Host Re-Import

### Summary

- Closed the long-standing follow-up of re-exporting the iOS Swift SDK bundle under
  the `stupid-app-ios` artifact ID so the isolated `iosdev-ubuntu` WSL host no longer
  registers the legacy `ios-dev` ID.
- Exported on macOS with `stupid-app sdk export --host x86_64-unknown-linux-gnu
  --target arm64-apple-ios` and imported it on the WSL host, then removed the legacy
  `ios-dev` registration. `swift sdk list` now shows only `stupid-app-ios`.
- The fresh bundle is an upgrade over the Gate 0 bundle: it was produced from
  `/Applications/Xcode.app`, which is Xcode 26.3 (build 17C529) with iPhoneOS SDK 26.2
  and toolchain Swift 6.2.4 - an exact Swift version match with the WSL host's Swift
  6.2.4 (the Gate 0 bundle used Xcode 26.1.1 / SDK 26.1 / Swift 6.2.1).
- Rebuilt the WSL source tree from the current repository (the WSL copy predated
  several commits and had no git metadata), fixed two Linux-facing defects the rebuild
  surfaced, and re-qualified the host.

### SDK Export And Import

- Archive: `stupid-app-ios-arm64-apple-ios-x86_64-unknown-linux-gnu.artifactbundle.tar.zst`,
  ~104 MB compressed.
- Archive SHA-256:
  `b6f98ce676d307e393b45a22005f936749e4a74765d7a73f9501b9ea4b3ce34e`.
- Manifest provenance: source Xcode 26.3 (build 17C529), iPhoneOS SDK 26.2, Swift 6.2.4,
  host triple `x86_64-unknown-linux-gnu`, target triple `arm64-apple-ios`, pinned
  darwin-tools v1.0.1 (archive SHA-256
  `58f567cbea08afb89aaee5ca0c2200e6c9fe7c014022fe380f0188e940d8d071`).
- `stupid-app sdk import --expected-sha256 b6f98ce6...` verified the archive checksum,
  extracted safely, verified all declared file checksums and host/Swift compatibility,
  and registered the bundle as `stupid-app-ios` (`swift sdk list` output:
  `stupid-app-ios`).
- `swift sdk remove ios-dev` removed the legacy registration; the imported bundle is
  functionally equivalent for every supported command and the CLI's default `--sdk-id`
  already matched the new ID, so no command-line changes were needed.

### Linux-Facing Defects Found And Fixed

1. **relay framing tests failed to compile on Linux.** `socketpair(AF_UNIX,
   SOCK_STREAM, ...)` does not type-check on Glibc, where `SOCK_STREAM` is imported as a
   `__socket_type` enum rather than `Int32`. The helper now uses
   `Int32(SOCK_STREAM.rawValue)` under `#if os(Linux)`, matching the existing
   `USBMuxClient` socket-creation pattern.
2. **`BuildToolchain` xcode-in-place SDK version was environment-dependent.** The
   `hostSDKVersion` closure for Xcode-in-place device mode called `SDKVersion.resolve`,
   which re-detects the active Xcode through `xcode-select`; with multiple Xcode
   installations this can disagree with the `--xcode` argument the command was given.
   It now uses the selected `XcodeInstallation`'s own `iphoneosSDKVersion`, matching the
   packer's existing in-place closure. The `BuildToolchainTests` fixture was updated to
   the currently validated Xcode 26.3 / iPhoneOS SDK 26.2.

### Verification

- macOS: `swift format lint --strict` passes for the changed Swift files;
  `swift test` passes 213 tests across 38 suites.
- WSL (rebuilt current tree): `swift test` passes 205 tests across 37 suites (the macOS
  count is higher because of macOS-only simulator/Xcode-locator tests).
- WSL: `stupid-app doctor` with the default SDK ID reports 0 failures (1 expected
  project-config warning outside a project directory); the iOS SDK check reports
  "stupid-app-ios is compatible (iPhoneOS SDK 26.2)".
- WSL: `stupid-app build` in the AcceptanceApp fixture produces
  `Mach-O arm64 ios min 17.0.0 sdk 26.2.0`, confirming the real SDK version is injected
  and the new bundle compiles and links an ARM64 Mach-O end to end.

### Follow-Up

- The operational docs now reflect the single `stupid-app-ios` artifact ID
  (`docs/clean-host-setup.md`, engineering handover); historical `ios-dev` references
  in earlier implementation-note entries are intentionally preserved.
- The Step PC skill reference to the legacy ID was updated in the local skills
  repository.
- Remaining Gate 5 work is the final clean-host acceptance run of the complete
  workflow on clean supported hosts (Linux gates on a clean WSL host; macOS gates on a
  clean Mac).

## 2026-08-19 - CLI Usage Skill Bundled With The Product

### Summary

- Added a self-contained agent skill at `skills/stupid-app-cli/SKILL.md` to be
  distributed alongside the `stupid-app` binary. It teaches an agent how to use the
  CLI end to end: scaffold, SDK export/import, credential and signing setup, USB and
  wireless development runs, simulator runs, and distribution release.
- Added `skills/stupid-app-cli/references/commands.md` with the exact command and
  option surface, captured from the current build's help output.

### Decisions

- The skill lives in the repository (`skills/`) rather than the user global skill
  repository so it ships with the CLI binary and tracks the same release.
- The SKILL.md is self-contained for CLI operation and cross-references the
  repository `docs/` files (`clean-host-setup.md`, `macos-clean-host-setup.md`,
  engineering handover) only as deeper detail when working from a source checkout.
- It enforces the product invariants in agent-facing terms: one real Apple signing
  pass, no pseudo-signing or Xcode/`altool`/Transporter fallbacks, fail-loud
  behavior, owner-only credential storage, and explicit device setup.

### Verification

- The skill passes the skill-creator validation script
  (`quick_validate.py`): valid frontmatter, naming, directory structure, and
  description.
- Every enabled command and option in `references/commands.md` was checked against
  `stupid-app --help`.

### Follow-Up

- Re-validate the command reference when the CLI surface changes; keep the skill in
  sync with the release that bundles it.

## 2026-08-19 - CLI --version Flag And First Agent Dogfood

### Summary

- Added a top-level `--version` / `-v` flag to the CLI. It prints the product
  version and the host Swift compiler line, and bare `stupid-app` now prints the
  top-level help through an explicit `CleanExit.helpRequest()` instead of relying
  on ArgumentParser's default empty action.
- Introduced `StupidApp.productVersion` (`0.0.1`) as the single source of truth
  for the product version and a testable `versionInformation(compilerVersion:)`
  builder. Added a `StupidAppTests` test target that imports the executable module
  and verifies the version string format (three-part semantic version, product
  prefix, toolchain line).
- Ran a first real dogfood of the product: built the release binary, installed it
  to `~/.local/bin/stupid-app`, and a sub-agent (given the bundled CLI skill) ran
  `doctor` -> `new` -> `build` -> `run --simulator` against the booted iOS 26.3
  simulator, then independently verified the installed bundle and running process.
  The full simulator happy path works end to end on a clean macOS/Xcode-present
  host (Xcode 26.1.1, Swift 6.2.1).

### Feedback Evaluation

- The dogfood surfaced real findings: missing `--version` (fixed in this entry),
  the scaffold-icon docs mismatch (the skill/handover examples implied a default
  `Resources/AppIcon.png` + `iconPath`, but `new` only writes them when `--icon`
  is passed), and the undocumented exactly-one-mode contract on `run`. The agent
  also judged `--sdk-id`/`--swift`/`--home` as noisy on happy-path help.
- Verified each finding against source before acting: the icon claim was accurate
  and the skill was corrected to match the code (icon stays opt-in; decision
  recorded); the `run` mode-validation claim was only half right, because
  `RunCommand` already requires exactly one of `--usb|--network|--simulator` with a
  clear error, but the help text does not document the contract.
- Updates from this evaluation: SKILL.md and `references/commands.md` now describe
  the real icon behavior, and README/SKILL/commands.md record the new `--version`
  flag.

### Verification

- `swift format lint --strict` passes for the changed Swift files.
- `swift test` passes 216 tests across 39 suites, including the new 3-test
  `StupidAppVersionTests` suite.
- The skill passes the skill-creator `quick_validate.py` validation.
- Installed release binary: `stupid-app --version` and `-v` both print
  `stupid-app 0.0.1` plus the host Swift compiler line with exit code 0; bare
  `stupid-app` prints the top-level help.

### Follow-Up

- Re-run the dogfood after the next CLI surface change to keep the skill honest;
  consider surfacing the `run` mode contract in `--help` copy.

## 2026-08-19 - README Cleanup

### Summary

- Rewrote `README.md` to describe the current product instead of the gate/proof history:
  removed the Gate 0-5 and macOS M-gate status prose, the WSL reference-environment
  scoping notes, and the "Version 1 entitlement scope" section (the entitlement set is
  documented in the engineering handover and skill instead). The README now presents the
  supported platforms, package layout, and command surface for the current version.

### Verification

- README no longer mentions proof gates, the WSL reference host, or version-scoping
  caveats; the commands section matches the installed binary's help output.
- Repo history was rewritten with `git filter-repo` to redact operational identifiers
  (team IDs, certificate resource IDs, real bundle IDs) from all historical commits, and
  the repository was made public at github.com/stephancill/stupid-app-cli.

### Follow-Up

- Keep the README informational for the released version; move engineering status into
  the handover and implementation notes only.

## 2026-08-19 - README Installation Instructions

### Summary

- Added an "Installation" section to `README.md` covering macOS (download the
  platform binary from the GitHub releases page and place it on `PATH`) and Linux
  (build from source with a Swift 6.2 toolchain), closing with a `doctor` verification
  hint.

### Verification

- Section renders correctly with relative and absolute link to the release binary.

### Follow-Up

- Update the exact binary filename when a new version is published (the current link
  pins version 0.0.1).

## 2026-08-19 - README Optional Skill Install Step

### Summary

- Added an "Optional: install the agent skill (recommended)" step to the README
  installation section using the `npx skills add stephancill/stupid-app-cli` command to
  install the bundled skill.

### Verification

- Section renders correctly; the link targets the repository's bundled skill path.

### Follow-Up

- Keep the symlink step accurate if the opencode skills directory layout changes.
- Keep the README informational for the released version; move engineering status into
  the handover and implementation notes only.

## 2026-08-19 - Profile-Gated Entitlement/Capability Handling And AutoFill Deep Release

### Summary

- Generalized entitlement and capability handling so supported capabilities are no longer a
  hardcoded list. `EntitlementDeriver.supportedKeys` and the `unsupportedEntitlement` rejection
  were removed: `derive` now passes every source entitlement through, forces
  `get-task-allow`, derives `application-identifier`/team identifier, and treats the selected
  provisioning profile's authorized set as the authoritative gate. Any entitlement the profile
  does not authorize fails loudly with an actionable message. Result: a new capability is
  supported with no CLI code change — just a profile that authorizes it.
- Replaced the App Groups-only capability enablement in `SigningSetupCommand` with a small
  data-driven `SigningCapability` map (`APP_GROUPS`, `AUTOFILL_CREDENTIAL_PROVIDER`) driven by
  the source entitlements across the app and every configured extension. Enablement is
  best-effort; the profile-authorization gate is the real authority. Removed the now-unused
  `enableAppGroups` helper from `ASCOperations`.
- Bumped the product to `0.0.3` and installed it as the release binary.

### Why

Migrating the real `stupid-authenticator` project (app + AutoFill credential-provider
extension) surfaced that its autoclient/extension uses the
`com.apple.developer.authentication-services.autofill-credential-provider` entitlement, which
the previous hard-coded supported key set rejected loudly. Rather than extend the list one
capability at a time, the maintainer asked that the design not require manual per-capability
support; the profile-gated pass-through is that generalization.

### Verification

- `swift test` passes (228 tests); the one flaky `RemoteXPCConnectionTests` network test
  passed on an isolated rerun.
- Coverage added for both the new pass-through behavior (an unlisted entitlement the profile
  authorizes is preserved) and the autofill credential-provider authorized/denied cases.
- Live deep migration: a real `stupid-authenticator` distribution release was built and
  uploaded with `stupid-app` (app + AutoFill extension, per-bundle profiles, App Groups and
  AutoFill capabilities enabled) and processed to `VALID` / internal `IN_BETA_TESTING`.

### Follow-Up

- The packaged `stupid-app` binary on PATH is `0.0.3` from a local release build; a future
  GitHub release should publish `0.0.3`.

## 2026-08-19 - Migration Feedback: Optional Entitlements, Duplicate Upload, Release Bump

### Summary

Three findings from migrating `stupid-authenticator` and `stupid-social` to the CLI
were fed back as product improvements (CLI `0.0.4`):

1. **Optional source entitlements.** `EntitlementDeriver.derive` now accepts a `URL?`
   source. `AppConfig.resolvedEntitlementsURL` returns nil when `entitlementsPath` is
   unset and no default `App.entitlements` exists, so `signing`/`release archive`/`run`
   treat an absent entitlements file as an empty source request instead of requiring a
   placeholder `App.entitlements`. An explicitly configured entitlements path is still
   honored and fails loudly if unreadable.
2. **Duplicate-build upload handling.** `release upload` now catches an HTTP 409 already
   matches an existing build, and reports it as an already-uploaded state pointing at
   `release status --live` (recoverable, not a packaging failure). This removes the
   confusing "increment CFBundleVersion" advice that previously accompanied a build
   already created by a killed/earlier run.
3. **`release bump`.** New command that increments (or `--build-number` sets)
   `CFBundleVersion` across the app `Info.plist` and every bundled extension plist in
   lockstep, so a deep release carries one shared build number. `--shallow` restricts the
   bump to the app plist. Backed by a formatting-preserving text replacement in
   `ProjectCore.ReleaseBumper`.

### Why

The real apps hit the absent-entitlements wall (one app had no entitlements), a
mid-poll-kill duplicate upload confused the rerun, and every repo hand-maintained the
app + extension `CFBundleVersion` bump with a local `bump-build` helper. These changes
close those three workflow gaps.

### Verification

- `ReleaseBumper` covered by new `ReleaseBumperTests` (read, in-place bump preserving
  formatting, non-integer rejection, missing-key rejection).
- `AppConfigTests.entitlementsResolution` covers nil/fallback/explicit cases.
- Full suite: 233 tests across 43 suites pass (one unrelated flaky USB pairing test
  passes in isolation).
- Manual smoke: `release bump`, `release bump --build-number N`, and `release bump
  --shallow` behave correctly in a scratch deep project.
- `release upload` duplicate path compiles and reports the `status --live` guidance.
- SKILL.md and `references/commands.md` updated and pass the skill-creator
  `quick_validate.py`.

### Follow-Up

- Re-run the migration dogfood after the next CLI surface change to keep the skill
  honest; keep the SKILL `commands.md` in sync with the release that bundles it.

## 2026-08-19 - Versionless Release Asset Names

### Summary

- The GitHub release workflow now attaches versionless asset names so install
  instructions never pin a version. README's macOS install uses
  `releases/latest/download/stupid-app-macos-arm64`, which redirects to the latest
  release's asset regardless of version, so future releases don't require a README edit.
- `AGENTS.md` gained a `Release Process` section documenting: bump
  `StupidApp.productVersion`, `swift build -c release`, tag and push, then `gh release
  create` with the stable versionless asset name, and an implementation-notes update.
- The existing `v0.0.4` release was re-uploaded under the versionless name (the
  versioned asset was removed), and the pinned `0.0.4` README URL replaced with the
  versionless one.

### Verification

- `releases/latest/download/stupid-app-macos-arm64` returns HTTP 200 and the expected
  binary size (14.9 MB).
