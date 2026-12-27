---
name: stupid-app-cli
description: "Operate the stupid-app CLI for iOS development without Xcode on Mac or Linux. Use to scaffold (new), export/import the iOS Swift SDK (sdk export/import), provision ASC credentials/signing (credentials add, signing setup), build (build), register devices, pair (device pair), and run/install/launch over USB, network, a simulator, or on-Mac (run --usb/--network/--simulator/--mac) — or release with preflight/archive/upload/status/new-build/bump and external TestFlight (external-beta, beta-group, beta-notes). Also diagnose with doctor."
---

# stupid-app CLI

`stupid-app` creates, builds, signs, installs, launches, and releases iOS
SwiftPM/SwiftUI apps without Xcode or macOS at runtime. Linux is the production
host; macOS is an additive host either with Xcode present or using an imported
SDK bundle. Distribution uses real Apple certificates and public App Store
Connect APIs only.

`stupid-app --version` (or `-v`) prints the product version and the host Swift
compiler line; bare `stupid-app` prints the top-level help.

This skill is distributed with the CLI binary. It is self-contained; the
repository's `docs/` files hold deeper architecture detail when you are working
from a source checkout.

## Ground rules

- Follow the product invariants. Never pseudo-sign or ad-hoc sign an app as an
  intermediate step. Every device or release build gets exactly one real Apple
  signing pass. Do not rewrite or prefix configured bundle identifiers.
- Prefer failing loudly. If a required credential, SDK, profile, signer, or host
  dependency is missing or invalid, stop with an actionable error. Do not fall
  back to another tool, Xcode, `altool`, Transporter, or pseudo-signing.
- Never print, log, or commit secrets: ASC `.p8` keys, signing private keys,
  PKCS#12 files, provisioning profile contents, pairing records, JWTs, or
  presigned upload URLs. Credentials live in `~/.stupid-app/credentials`
  (directory `0700`, files `0600`, plaintext, atomic writes).
- Use `run --network --udid <udid>` for daily physical-device development. Pair
  once and keep the phone unlocked on the same network. Consult command help
  for the host-specific requirements of initial pairing and USB operations.
- Version 1 supports one SwiftPM library product with code-based SwiftUI, plus an
  optional `extensions:` list in `stupid-app.yml` for bundled `PlugIns/*.appex`
  extensions (e.g. a WidgetKit extension) sharing App Groups. A `binaryTarget` is
  accepted as an XCFramework, local or remote (`url:checksum:`), with an arm64 slice
  for the build's platform (device, or the simulator slice for `run --simulator`):
  static libraries (`.a`) link into the executable; dynamic frameworks are embedded in
  the app's `Frameworks/` (headers stripped, thinned to arm64) and signed before the
  app. An app extension cannot link a dynamic framework yet. Package dependencies (`.package(url:)` or
  `.package(path:)`) are supported: the build resolves them like `swift build`, uses the
  versions pinned in the project's `Package.resolved`, and bundles their resources;
  dependency repositories must be reachable with the host's git access. Xcode project inputs, storyboards, un-compiled asset
  catalogs, Core Data models, ExtensionKit products, artifact-bundle binary targets,
  loose `.dylib`s, and other unsupported resources must fail loudly.

## Environment requirements

- **Linux (production):** x86_64 Ubuntu 24.04 LTS. A Swift toolchain matching the
  SDK's Swift major.minor (6.4 for Xcode 27 exports), the imported `stupid-app-ios`
  Swift SDK (registered via `swift sdk install`; `stupid-app-ios-simulator` too for
  simulators),
  OpenSSL 3.x (`libssl-dev`), `zstd`, and `zip`/`unzip`. USB installs under
  WSL USBIP need the qualified MTU-patched `usbmuxd`. A prebuilt package also exists for
  aarch64 Ubuntu 24.04; it needs an SDK for aarch64 hosts
  (`scripts/aarch64-sdk.sh`, or `sdk export --host aarch64-unknown-linux-gnu`),
  has no simulators, and is not yet qualified for the full workflow.
- **Alpine Linux (experimental):** aarch64, with the static `stupid-app-linux-aarch64-musl.tar.gz`
  package. Building apps also needs `scripts/alpine-setup.sh`, which installs Swift's Ubuntu
  toolchain and glibc beside musl, and then `scripts/aarch64-sdk.sh`, which downloads and imports
  the iOS device SDK.
- **macOS:** Apple Silicon macOS 14+. Either Xcode-present (builds in place) or
  Xcode-absent (uses an imported bundle). `run --simulator` uses Xcode's simulators
  there, and x86Sim's on Linux.
- **Physical device:** a paid Apple Developer Program account, an iPhone with
  Developer Mode enabled, unlocked/on-screen during pairing and install, and on
  the same LAN as the deployment host for network runs.

## First-time setup

Verify the host first: run `stupid-app doctor` and resolve every failure.

```bash
# 1. Import the pre-exported SDK bundle (Linux) or export one (macOS), see below.
stupid-app sdk import stupid-app-ios-arm64-apple-ios-x86_64-unknown-linux-gnu.artifactbundle.tar.zst --expected-sha256 <sha256>

# 2. Store the App Store Connect team API key + team ID, then provision identities
#    and profiles. Passing the credential options to `signing setup` skips this
#    step entirely.
stupid-app credentials add --key-id <id> --issuer-id <id> --p8 <key.p8> --team-id <TEAM>
stupid-app signing setup --kind distribution --bundle-id net.example.app
stupid-app signing setup --kind development --bundle-id net.example.app --udid <udid> --device-name "<name>"

# 3. Verify again: 0 failures.
stupid-app doctor
```

One-shot equivalent for a fresh user:

```bash
stupid-app signing setup --key-id <id> --issuer-id <id> --p8 <key.p8> --team-id <TEAM> \
  --bundle-id net.example.app --udid <udid>
```

`signing setup` is the single provisioning command. `--kind` is repeatable and
defaults to both distribution and development; development runs only when
`--udid` is given. When run in a project directory, `--bundle-id` defaults to
all bundle IDs in `stupid-app.yml` (the app plus every configured extension), and
each bundle's declared `capabilities:` entries are enabled on that bundle ID via
the API. ASC credentials may also come from environment
variables `ASC_API_KEY_ID`, `ASC_API_ISSUER_ID`, `ASC_API_KEY_PATH`, and
`DEVELOPER_TEAM_ID`.

Development setup reconciles the profile set instead of reusing a stale one: if
no profile provisions the requested `--udid`, it creates a replacement that also
provisions every previously provisioned device and retires the stale remote
profiles only after the replacement is stored and validated. Profiles are stored
at a canonical `<kind>/<bundle-id>.mobileprovision` path and located by content
(bundle + kind), so re-runs on a new phone don't need the manual delete/rename/
copy dance. `--profile-name` is a display-name prefix, not the full name.

After adding a capability (a new `capabilities:` entry plus its entitlement), rerun
`signing setup`: a profile that no longer authorizes the bundle's entitlements, such
as one made before the capability was enabled, is replaced (`<name> 2`) and retired,
for distribution and development alike, so `release archive` doesn't fail at the
profile-authorization gate.

On macOS, reuse what Xcode already manages instead of minting credentials:

```bash
stupid-app signing setup --kind distribution --bundle-id net.example.app --from-xcode
```

This imports the matching Keychain identity and Xcode-managed provisioning
profile; it does not make the Keychain a signing-time dependency.

## SDK export and import

SDK bundles are exported one-time on a Mac from an installed Xcode and consumed
on a Linux host.

```bash
# macOS, once per (Xcode, host triple) pair:
stupid-app sdk export --xcode /Applications/Xcode.app --host x86_64-unknown-linux-gnu --target arm64-apple-ios --output .
# Produces stupid-app-ios-arm64-apple-ios-<host>.artifactbundle.tar.zst + SHA-256.
# For simulators on Linux, also --target arm64-apple-ios-simulator
# (-> stupid-app-ios-simulator-arm64-apple-ios-simulator-<host>.artifactbundle.tar.zst).

# Linux, per host:
stupid-app sdk import <archive> --expected-sha256 <sha256>
swift sdk list   # -> stupid-app-ios (and stupid-app-ios-simulator)
```

The importer verifies the archive and every declared file checksum, rejects path
traversal and unsafe entries, checks host-triple and Swift compatibility, then
registers with `swift sdk install`. Alert the user if they attempt to run
`run`/`build`/`release` without an imported SDK; the CLI doesn't download one itself. Two scripts in
the repository do, from stupid simulator's public store: `scripts/cloud-setup.sh` on x86_64 Ubuntu
24.04 (with Swift and the CLI), and `scripts/aarch64-sdk.sh` on aarch64 Linux (device SDK only;
needs `swift` and `stupid-app` on `PATH`).

## Daily workflows

### 1. Create a project

```bash
stupid-app new AcceptanceApp --bundle-id net.example.acceptance-app
cd AcceptanceApp
```

This scaffolds a SwiftPM package, `stupid-app.yml`, `Info.plist`,
`App.entitlements`, and SwiftUI sources. Pass `--icon <square-png>` to seed
`Resources/AppIcon.png` (and the `iconPath` config key) and
`--deployment-target` to set the minimum iOS version (default `17.0`). The
default scaffold has no icon, which is fine for building and running but not for
App Store Connect upload; create release projects with `--icon` or add a square
PNG and `iconPath` before archiving. New scaffolds declare
`ITSAppUsesNonExemptEncryption=false`; change it if the app uses non-exempt
encryption.

`stupid-app.yml` (project config, version 1; `iconPath` is present only when
`--icon` was given):

```yaml
version: 1
product: AcceptanceApp
bundleID: net.example.acceptance-app
deploymentTarget: "17.0"
infoPath: Info.plist
entitlementsPath: App.entitlements
iconPath: Resources/AppIcon.png
# Optional iOS device family written to UIDeviceFamily for the app and every
# bundled extension. Omit for `universal` (iPhone + iPad); use `iphone` for a
# phone-only app that presents the phone layout on iPad and Apple silicon Mac.
# deviceFamily: iphone
# Optional bundled app extensions (each becomes a PlugIns/<product>.appex):
# extensions:
#   - product: MyWidgetExtension
#     bundleID: net.example.acceptance-app.widget
#     infoPath: WidgetExtension-Info.plist
#     entitlementsPath: WidgetExtension.entitlements
#     appIntentsMetadata: WidgetMetadata/Metadata.appintents
# appIntentsMetadata (on an extension as above, or at the top level for the app) is
# only for checked-in metadata. When a target declares App Intents or App Shortcuts,
# the packer generates Metadata.appintents automatically. Without Xcode it covers
# intents with literal titles and entity parameters, entities, plain EntityQuery types
# and App Shortcuts; anything else fails the build by name, and then needs a
# Metadata.appintents made on a Mac with Xcode.
# appIntentsMetadata: AppMetadata/Metadata.appintents
# App Store Connect capabilities to enable on a bundle ID. Each entry maps a
# source entitlement key to the portal capability type that authorizes it; add an
# entry here for every entitlement that needs portal provisioning (no code
# change). Example — push notifications on the app and App Groups on the app plus
# each extension:
# capabilities:
#   - entitlementKey: aps-environment
#     type: PUSH_NOTIFICATIONS
#   - entitlementKey: com.apple.security.application-groups
#     type: APP_GROUPS
```

`platform: tvos` (default `ios`) builds an Apple TV app: AppleTVOS/AppleTVSimulator SDKs,
`UIDeviceFamily` 3, a layered tvOS icon and top shelf images compiled from `iconPath` with
Xcode's `actool`, and tvOS (`TVOS_APP_DEVELOPMENT`/`TVOS_APP_STORE`) profiles from
`signing setup` (`--platform tvos` outside a project). tvOS needs an Xcode-present macOS
host; it cannot also set `deviceFamily`. Pair the Apple TV with `device pair --network`,
deploy with `run --network` (open the app on the TV yourself until disk-image mounting
lands) or `run --simulator` with the tvOS simulator runtime installed.

`deviceFamily` selects the iOS device families the app and its bundled extensions
declare (`UIDeviceFamily`): `iphone`, `ipad`, or `universal` (the default). An
iPhone-only app omits the iPad orientation key, so iPadOS and Apple silicon Mac
present the phone layout instead of a resizable iPad layout.

Extensions share the app's signing identity per kind, are provisioned as their own
bundle IDs (`signing setup --bundle-id` per bundle, or read all from `stupid-app.yml`),
and are signed leaf-first during `run`/`release archive` with their own profiles and
entitlements. Entitlements are profile-gated pass-through: every source entitlement is
signed it exists, and anything the profile does not authorize fails loudly, so the
supported-capability set stays open without per-capability code. A project with no
entitlements file needs no placeholder — when `entitlementsPath` is unset and
`App.entitlements` is absent, signing treats the source as empty.
Capability *enablement* is declared per bundle in `stupid-app.yml` under `capabilities:`
(the app and each extension may each list entries): `signing setup` enables each declared
capability via the API on that bundle ID. Declaring a capability is required — there is no
implicit App Groups/AutoFill/Push enablement — so a capability whose source entitlement is
signed without a matching `capabilities:` entry fails loudly at the profile-authorization
gate. Concrete resources such as App
Group identifiers or the sandbox APNs environment are one-time Developer Portal
associations that signing enforces loudly until the downloaded profile authorizes them.

### 2. Build an unsigned app

```bash
stupid-app build                 # debug
stupid-app build --configuration release
```

Produces an unsigned `.app` with a native `Assets.car` and the real SDK version
in `LC_BUILD_VERSION`. On Xcode-present macOS hosts the build runs against
Xcode's SDK in place instead of an imported bundle. Use `--sdk-id` to select an
imported SDK (default `stupid-app-ios`) and `--swift` to point at a specific
`swift` executable.

### 3. Development run over USB

```bash
stupid-app run --usb [--udid <udid>] [--usbmux /var/run/usbmuxd]
```

Builds a debug app (`--configuration release` for an optimized one, still
development-signed), derives development entitlements (`get-task-allow=true`),
signs once with the stored Apple Development identity, packages, installs, and
launches. Before building, `run` resolves the target device and preflights every
development profile (app + extensions) against that device's UDID, team, and
bundle ID, so a stale or wrong profile fails loudly with re-provisioning
instructions instead of after an expensive build. Prefer `--usbmux` explicitly
when the socket is non-standard. Under
WSL USBIP the MTU-patched `usbmuxd` service must be running or large installs
stall. The device must be unlocked during install.

### 4. Pair once, then run wirelessly

```bash
# Inspect what the host knows about its devices (USB + saved network pairings):
stupid-app device list

# Requires USB. Confirm the on-device Trust dialog; raise --timeout if it
# expires (e.g. --timeout 180) before the dialog is answered.
stupid-app device pair --usb [--timeout 180]

# Then, with the phone off USB and on the same LAN:
stupid-app run --network --udid <udid>
```

Pairing stores owner-only records under the credential directory. Wireless runs
use the process-local IPv6/TCP transport on macOS and Linux. The GUI's wireless Run
uses the same command. Keep the phone unlocked on the deployment host's network.
Consult `device pair --help` for initial pairing requirements on the selected host.
`--replace-lockdown-record` regenerates the lockdown trust during pairing.

### 5. Simulator (macOS with Xcode, or Linux with x86Sim)

```bash
stupid-app simulators
stupid-app run --simulator [--udid <udid or x86Sim device name>]
```

With Xcode (macOS): lists runtimes/devices and builds for the simulator SDK, ad-hoc
signs, boots, installs, and launches via `simctl`.

On Linux the simulator is x86Sim's, set up by stupid simulator's `stupidsim-linux`
(`stupidsim` then reads and drives the screen). It builds with the imported
`stupid-app-ios-simulator` SDK, ad-hoc signs natively, boots the device through
`stupidsim-linux boot` when it is not running, and installs and launches through x86Sim.
An edit-and-run cycle on a booted device takes seconds. A fresh Ubuntu 24.04 machine or
Claude Code cloud session gets everything with one command:

```bash
curl -fsSL -o cloud-setup.sh https://raw.githubusercontent.com/stephancill/stupid-app-cli/main/scripts/cloud-setup.sh && bash cloud-setup.sh   # download, then run: piping into bash may be refused
stupidsim-linux boot                # each session
stupid-app run --simulator          # from the app's directory
```

Simulator ad-hoc
signing embeds a sanitized entitlement override: `keychain-access-groups`,
`aps-environment`, and all `com.apple.developer.*` capabilities are dropped
(they make SpringBoard reject the team-less launch), while
`com.apple.security.application-groups` is preserved for the shared container.
Simulator Keychain access groups are unavailable by design without a
development identity.

### 6. Apple Silicon Mac compatibility run

```bash
# Obtain the local provisioning UDID from System Information, then provision once:
stupid-app signing setup --kind development --udid <mac-provisioning-udid>
stupid-app run --mac
```

This builds and signs the ordinary iOS device binary, creates macOS's
`Wrapper/<app>.app` plus `WrappedBundle` compatibility layout in a wrapper named after
the app's display name (`.MacInstall/<display name>.app`, so macOS shows that name in the
Dock and app switcher), registers it with
LaunchServices, registers each nested `.appex` with PlugInKit (`pluginkit -a`), and
launches it through UIKitSystem. A nested Safari Web Extension's web content runs in
Safari, but native messaging does not (Safari cannot spawn the iOS appex plugin without
the entitled installer's launchd registration).

### 7. Distribution release

```bash
stupid-app release preflight            # local gates: versions in lockstep + export compliance
stupid-app release bump                 # increment build across app + extensions
stupid-app release bump --marketing     # bump the marketing version (patch) instead
stupid-app release archive
stupid-app release new-build            # suggest the next build number
stupid-app release upload --wait
stupid-app release status [--live]
stupid-app release external-beta   # external TestFlight (group + submit + poll to readiness)
stupid-app release beta-group list      # list beta groups
stupid-app release beta-group create --name <name>
stupid-app release beta-group add-build --group <id> --build-id <id>
stupid-app release beta-group add-tester --group <id> --email <addr>
stupid-app release beta-notes --whats-new "<note>"
```

`release preflight` hard-gates a release locally (no App Store Connect call): it requires
the app's `CFBundleShortVersionString`/`CFBundleVersion` to match every bundled
extension in lockstep and an `ITSAppUsesNonExemptEncryption` Boolean to be declared.
`release upload` runs the same gate before uploading, so the Invalid-bundle
(`ITMS-90062`) and `MISSING_EXPORT_COMPLIANCE` rejection classes fail fast.

`release bump` increments `CFBundleVersion` in `Info.plist` and every bundled
extension's plist in lockstep (or sets a value with `--build-number`; `--shallow`
bumps only the app; `--marketing` bumps `CFBundleShortVersionString` instead). Build
numbers may be dotted (`1.12.3 -> 1.12.4`) as well as plain integers.
`release archive` produces `./.release/<product>.ipa` signed
once with the
Apple Distribution identity and App Store profile, timestamps disabled, with a
native `Assets.car` and build-system Info.plist keys. `release upload --wait`
resolves the exact build by bundle ID + marketing version + build number,
uploads through the public Build Upload APIs, and polls until the build is
internally TestFlight-ready. It writes a public-safe release manifest
(`./.release/release-manifest.json`) with artifact hash, bundle ID, versions,
resource IDs, and states — never secrets. `release status --live` queries App
Store Connect for the current processing/beta state.

`release external-beta` takes an already-uploaded build and makes it externally
testable: it resolves an external beta group (by `--group` id or by name, creating
one as needed), adds the build to it, optionally sets the "What to Test" note, and
submits an external beta review submission, then (by default) waits until external
`IN_BETA_TESTING` — pass `--no-wait` to only create the submission. Apple's review
often takes longer than the five-minute wait: the time-out records the submission,
and re-running `release external-beta` resumes it rather than resubmitting. `release beta-group list/create/add-build/add-tester` manage
external groups and their testers, and `release beta-notes` sets the per-build
"What to Test" note alone. Manual prerequisites the API cannot perform (`create the
App Store Connect app record before the first upload`, and complete the app's Beta
App Description before external review) remain explicit. A missing description is
reported by Apple as `MISSING_BETA_APP_DESCRIPTION`. External beta requires
`DTPlatformBuild`/`DTSDKBuild`/canonical `DTXcode` (packaged since 0.0.10) or App
Store Connect rejects with `BUILD_SDK_NOT_ALLOWED_FOR_EXTERNAL_TESTING`.

#### Releasing through a release session (CI without keys)

A CI host can archive and upload without the App Store Connect key or the distribution
private key. A signing broker holds both, and an approved release session's URL goes in
`STUPID_APP_RELEASE_SESSION` (it carries the session's secret: keep it out of logs).
With it set, every App Store Connect call goes through the session and `release archive`
asks the session for one signature per bundle:

```bash
export STUPID_APP_RELEASE_SESSION=<session URL from the broker>
stupid-app signing fetch      # distribution certificate + App Store profiles (read-only)
stupid-app release new-build
stupid-app release archive    # signs through the session; only the certificate is stored
stupid-app release upload --wait
```

`signing fetch` never creates certificates or profiles: run `signing setup --kind
distribution` where the key is (after expiry, a certificate renewal or a new
capability), and the next fetch picks the new profile up. The session allows only its
approved bundles, so commands outside a release (devices, profile creation) are refused.

## Command reference

The complete command and option reference lives in
[`references/commands.md`](references/commands.md): read it when you need exact
flags, defaults, or help text. Key invariants to remember:

- `release archive` and `run`/`device pair` each need the matching identity and
  profile already provisioned (`signing setup`) and real credentials; otherwise
  they fail loudly.
- `release upload` requires the ASC-keyed store; an `--from-xcode`-imported
  identity without an ASC key is sufficient for archive/run but not upload.
- `doctor` is the first diagnostic for any failure: run it before assuming a
  code or environment bug.

## Troubleshooting and recovery

When a workflow fails, in order:

1. Run `stupid-app doctor` and fix every failure it reports.
2. Confirm the prerequisite that phase needs: imported SDK, provisioned
   identity/profile, credentials, pairing record, MTU-patched
   usbmuxd for WSL USB installs, unlocked device.
3. For wireless install discovery failures, confirm the phone is unlocked, on
   the same LAN, and still has its saved pairing.
4. If the pairing record is missing or stale, re-run `device pair --usb`.
5. Check the release manifest and `release status --live` before re-uploading;
   do not reuse a build number that already exists.
6. If App Store Connect rejects an external TestFlight submission with
   `MISSING_BETA_APP_DESCRIPTION`, complete the app's Beta App Description in App
   Store Connect, then rerun `release external-beta`; the existing upload and beta
   group assignment can be reused.
7. If App Store Connect rejects an external TestFlight submission with
   `BUILD_SDK_NOT_ALLOWED_FOR_EXTERNAL_TESTING` or shows "beta version of Xcode",
   inspect the packaged IPA's build-system keys before blaming the toolchain:
   `unzip -p <ipa> Payload/<App>.app/Info.plist | plutil -p -` and check that
   `DTXcode`, `DTXcodeBuild`, `DTPlatformBuild`, `DTSDKBuild`, and `DTSDKName` are
   present and canonical. Since 0.0.10 the packer emits `DTPlatformBuild`/`DTSDKBuild`
   from the SDK's `SystemVersion.plist` build number and encodes `DTXcode` as
   `major*100 + minor*10 + patch`. Older output omitted those keys or encoded
   `DTXcode` incorrectly (e.g. `266` for Xcode 26.6 instead of `2660`), which made
   Apple classify an otherwise valid build as unsupported/beta. Re-export stale
   imported iOS SDK bundles so their `sdk-manifest.json` records `iphoneosSDKBuild`.
8. Inspect a device crash report with `stupid-app device crash` — pass a local
   `--path <file>.ips` or `--udid <phone-udid>` to pull the newest matching
   report directly from the phone over USB (no host tool), optionally `--json`.
   It prints the termination
   namespace/reason, exception, and app-specific detail in one pass, and flags
   watchdog/CPU/resource terminations (e.g. `SIGKILL` from excessive logging).

Detailed clean-host setup and recovery procedures live in
`docs/clean-host-setup.md` (Linux/WSL) and `docs/macos-clean-host-setup.md`
(macOS) in the source tree. When the docs and CLI behavior disagree, investigate
and correct the docs rather than silently trusting either side.
