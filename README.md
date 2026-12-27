# stupid-app

A CLI for creating, building, signing, wirelessly deploying, and releasing iOS
applications without requiring Xcode or macOS at runtime.

`stupid-app` produces real Apple-signed apps with a native signing engine, installs
them over USB or the network onto a physical iPhone, and uploads distribution IPAs to
App Store Connect through the public API. It runs on macOS and Linux.

## Installation

### macOS (Apple Silicon)

Download the `stupid-app-macos-arm64` and `stupid-app-gui-macos-arm64` binaries
from the [releases page](https://github.com/stephancill/stupid-app-cli/releases) and
put them on your `PATH` (keep them in the same directory):

```bash
mkdir -p ~/.local/bin
curl -fsSL -o ~/.local/bin/stupid-app \
  https://github.com/stephancill/stupid-app-cli/releases/latest/download/stupid-app-macos-arm64
curl -fsSL -o ~/.local/bin/stupid-app-gui \
  https://github.com/stephancill/stupid-app-cli/releases/latest/download/stupid-app-gui-macos-arm64
chmod +x ~/.local/bin/stupid-app ~/.local/bin/stupid-app-gui
export PATH="$HOME/.local/bin:$PATH"
stupid-app --version
```

Ensure `~/.local/bin` is on your `PATH`.

`stupid-app gui` (macOS-only) launches the desktop GUI; it discovers the companion
`stupid-app-gui` binary next to the `stupid-app` executable, so keep the two files in
the same directory.

### Linux

Download the prebuilt package for your machine, `stupid-app-linux-x86_64.tar.gz` or
`stupid-app-linux-aarch64.tar.gz` (arm64). Both are for Ubuntu 24.04 LTS, with Swift's standard
library linked in, and `stupid-app-macros` must stay beside `stupid-app`. `uname -m` picks the
right one:

```bash
mkdir -p ~/.local/bin
curl -fL "https://stupidsim-store.stupidtech.net/packages/stupid-app-linux-$(uname -m).tar.gz" \
  | tar -xz -C ~/.local/bin stupid-app stupid-app-macros
stupid-app --version
```

Building an iOS app on an arm64 host needs an SDK for it: run `scripts/aarch64-sdk.sh`, which
downloads the device SDK, or export one with `sdk export --host aarch64-unknown-linux-gnu`. And iOS simulators on Linux need x86_64.

Building still needs a Swift toolchain whose major.minor matches the imported SDK's (6.4 for
Xcode 27 exports). Or build from source:

```bash
git clone https://github.com/stephancill/stupid-app-cli.git
cd stupid-app-cli
swift build -c release
mkdir -p ~/.local/bin
install -m 755 .build/release/stupid-app ~/.local/bin/stupid-app
export PATH="$HOME/.local/bin:$PATH"
stupid-app --version
```

#### Alpine Linux (aarch64, experimental)

Alpine uses musl, so the Ubuntu package doesn't run there. A fully static package does:

```sh
apk add curl tar zstd zip unzip   # zstd and GNU tar unpack SDK bundles; zip and unzip package IPAs
mkdir -p ~/.local/bin
curl -fL https://stupidsim-store.stupidtech.net/packages/stupid-app-linux-aarch64-musl.tar.gz \
  | tar -xz -C ~/.local/bin stupid-app stupid-app-macros
export PATH="$HOME/.local/bin:$PATH"
stupid-app --version
```

Building apps also needs Swift, which nobody publishes for musl. This script, run as root, installs
swift.org's Ubuntu 24.04 toolchain in `/opt` and Ubuntu's glibc and libraries beside Alpine's own
(about 4 GB, and 5 GB free while it installs). It doesn't work beside `musl-dev` or `build-base`:

```sh
curl -fsSL -o alpine-setup.sh https://raw.githubusercontent.com/stephancill/stupid-app-cli/main/scripts/alpine-setup.sh
sh alpine-setup.sh
```

Then get the iOS device SDK. This downloads the one `scripts/cloud-setup.sh` uses, which was exported
for x86-64 hosts, swaps in the aarch64 linker tools, and imports it (about 2 GB free while it runs):

```sh
curl -fsSL -o aarch64-sdk.sh https://raw.githubusercontent.com/stephancill/stupid-app-cli/main/scripts/aarch64-sdk.sh
sh aarch64-sdk.sh
```

An SDK you exported on a Mac with `--host aarch64-unknown-linux-gnu` works with `sdk import` too.
`stupid-app new` and an unsigned debug `stupid-app build` are verified this way in an Alpine 3.24
chroot; signing, installing and release builds aren't yet. Give a VM at least two CPUs: some device
transport tests stall with one.

To build the package yourself, on aarch64 Ubuntu 24.04 with Swift 6.4.2 on `PATH` (it installs
Swift's Static Linux SDK, and builds a static OpenSSL):

```bash
sudo apt-get install -y binutils curl git linux-libc-dev make perl pkg-config
bash scripts/build-linux-musl.sh   # dist/stupid-app-linux-aarch64-musl.tar.gz
```

Verify the installation with `stupid-app doctor` once you have imported an iOS SDK
bundle or Xcode installed.

### Optional: install the agent skill (recommended)

The repository ships an agent-facing usage skill at `skills/stupid-app-cli/`. Install it for
your AI tooling so agents can consult it whenever they operate the CLI:

```bash
npx skills add stephancill/stupid-app-cli
```

Without this step the CLI works identically; the skill only adds agent guidance.

## Supported platforms

- **Linux:** x86_64 Ubuntu 24.04 LTS — the primary deployment host for building,
  signing, and releasing iOS apps, and, with [x86Sim](https://github.com/x86sim/x86sim)
  through [stupid simulator](https://github.com/stephancill/stupid-simulator), for running
  them in an iOS simulator. A prebuilt package is also published for aarch64 (arm64) Ubuntu
  24.04 LTS, without simulators; it is not yet qualified for the full build, sign and release
  workflow.
- **Alpine Linux (experimental):** aarch64, from a static package, with Swift's Ubuntu
  toolchain installed by `scripts/alpine-setup.sh`. See [Alpine Linux](#alpine-linux-aarch64-experimental).
- **macOS:** Apple Silicon macOS 14+ — build against Xcode's SDK in place, or from an
  imported SDK bundle (Xcode-absent mode), including a simulator run loop.

## Commands

```text
stupid-app --version              Print the product and toolchain version
stupid-app doctor                  Check toolchain, SDK, signer, credentials, and device dependencies
stupid-app gui                     (macOS) open the native desktop GUI (toolbar + menus)
stupid-app new <name>              Scaffold a SwiftPM/SwiftUI iOS project
stupid-app sdk export ...          (macOS) export a device or simulator Swift SDK bundle
stupid-app sdk import <archive>    (Linux) validate and install an SDK bundle
stupid-app build                   Build an unsigned iOS .app with the imported SDK
stupid-app credentials add         Store ASC API key + team ID (0600 files)
stupid-app signing setup [...]     Bootstrap credentials + provision identities/profiles (see below)
stupid-app signing fetch            Download the distribution certificate and App Store profiles (read-only)
stupid-app devices                  List App Store Connect devices
stupid-app device pair --usb        Pair lockdown natively, then bootstrap CoreDevice pairing
stupid-app device pair --network    Pair an Apple TV over the network with its on-screen PIN
stupid-app device container ...     List or pull files from a dev app's container over the network
stupid-app run --usb                Build, sign, install, and launch over USB
stupid-app run --network --udid ... Build, sign, install, and launch over the network
stupid-app run --simulator [--udid] Build, ad-hoc sign, install, and launch in a simulator
stupid-app run --mac                Build, sign, install, and launch an iOS app on this Mac
stupid-app run ... --configuration release
                                    Same, with an optimized build (still development-signed)
stupid-app simulators               List simulator runtimes and devices (x86Sim's on Linux)
stupid-app release preflight         Local gates before upload (versions + export compliance)
stupid-app release archive          Build, sign (once, no timestamps), package the IPA
stupid-app release upload --wait    Upload the IPA and wait for internal TestFlight
stupid-app release new-build        Suggest the next build number from the latest uploaded build
stupid-app release status           Report the last release's recorded or live state
stupid-app release external-beta    Submit the build for external TestFlight
stupid-app release beta-group ...   Manage external beta groups and testers
stupid-app release beta-notes       Set the "What to Test" note on a build
```

Use `stupid-app new ... --icon <square-png>` for projects that will be uploaded;
the icon is optional for local build/run but required by App Store Connect. New
scaffolds declare `ITSAppUsesNonExemptEncryption=false`; change that value when it
is not true. External TestFlight submission also requires the app's Beta App
Description to be completed in App Store Connect; Apple reports
`MISSING_BETA_APP_DESCRIPTION` when it is absent.

`stupid-app signing setup` is the one-stop provisioning command:

```bash
# Fresh user: single ASC key bundles credentials + distribution + development provisioning
stupid-app signing setup --key-id <id> --issuer-id <id> --p8 <key.p8> --team-id <TEAM> \
  --bundle-id net.example.app --udid <device-udid>

# From a project directory, the bundle ID is read from stupid-app.yml (--bundle-id optional)
stupid-app signing setup --kind distribution --udid <device-udid>

# Reuse an identity/profile Xcode already manages (macOS)
stupid-app signing setup --kind distribution --from-xcode
```

- `--kind` is repeatable and defaults to both `distribution` and `development` when
  omitted; `--bundle-id` is repeatable and, when omitted, is read from `stupid-app.yml`
  in the current directory.
- Credential options (`--key-id`, `--issuer-id`, `--p8`, `--team-id`) store the App Store
  Connect key and team ID when supplied, so a fresh user may skip a separate
  `credentials add`.
- Development provisioning runs only when `--udid` is provided (a physical device must
  be registered); otherwise it is skipped with a note.
- `run --mac` uses the Apple Silicon Mac's provisioning UDID, then creates the iOS
  compatibility wrapper named after the app's display name, as an App Store install is
  (`.MacInstall/<display name>.app/Wrapper/<product>.app` beside the build), registers it with LaunchServices, registers each nested `.appex` with
  PlugInKit (`pluginkit -a`), and launches it. A nested Safari Web Extension's web content runs
  in Safari, but native messaging does not (Safari cannot spawn the iOS appex plugin without the
  entitled installer's launchd registration).
- `--from-xcode` (macOS only) imports an existing Keychain identity and the exact
  Xcode-managed provisioning profile for the bundle instead of minting new credentials.

A CI host can release without the App Store Connect key or the distribution private key:
a signing broker holds them, and `STUPID_APP_RELEASE_SESSION=<approved session URL>`
sends every App Store Connect call through the broker's release session and has
`release archive` ask it for one signature per bundle. `signing fetch` downloads the
certificate and App Store profiles there; it never creates them. See the skill's
command reference for the session contract.

GitHub Actions can do this with the composite action `.github/actions/testflight`: on an
Ubuntu runner it installs the toolchain, stupid-app and the device SDK
(`scripts/cloud-setup.sh --device-only`), builds, asks the broker for a release session with
the run's GitHub OIDC token, waits for the owner's approval, then runs `signing fetch`, bumps
and commits the build number, and archives and uploads through the session:

```yaml
on: workflow_dispatch
permissions: { contents: write, id-token: write }
jobs:
  testflight:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      - uses: stephancill/stupid-app-cli/.github/actions/testflight@<commit>
```

`stupid-app doctor` exits unsuccessfully when a required host dependency is invalid
and reports incomplete credentials, signing identities, pairing, or project context as
warnings. It checks the installed SDK against the current host triple and Swift
major/minor version, validates the bundled Apple WWDR/root trust, OpenSSL 3.x, and the
native CoreDevice helper, checks owner-only credential and pairing-record modes without
reading or printing their contents, and validates project configuration plus referenced
files when run in a project directory.

Wireless deployment uses `stupid-app run --network --udid <udid>` on macOS and
Linux. Pair the phone once, keep it unlocked on the same network, and use that
command for daily development. The GUI's wireless Run uses the same workflow.
`run` builds debug by default; add `--configuration release` to install an optimized
build, for example to check performance or CPU limits on a device. It is still
development-signed (`get-task-allow=true`), not a TestFlight build.

Device pairing and USB commands have host-specific setup requirements. Consult
`stupid-app device pair --help` and `stupid-app run --help` when setting them up.

Pairing records are stored under the permission-hardened credential directory.

The release includes [third-party notices](THIRD_PARTY_NOTICES.md), including the
lwIP BSD-3-Clause license.

## Package layout

- `Sources/SDKCore` — cross-platform primitives: SHA-256 wrapper (`swift-crypto`),
  the SDK export manifest model, host triple / Swift version probing, and safe archive
  listing/validation.
- `Sources/ProjectCore` — the typed `stupid-app.yml` schema and project generator.
- `Sources/BuildCore` — SwiftPM planning, unsigned `.app` assembly (including
  `PlugIns/*.appex` extensions from the `extensions:` config), SDK-version
  discovery, native app-icon generation and `Assets.car` writing (`swift-png`), and
  Mach-O inspection.
- `Sources/CLZFSE` — Apple's pinned BSD-3-Clause LZFSE reference implementation used
  for compressed native asset-catalog payloads.
- `Sources/ASCKit` — App Store Connect ES256 JWT, HTTP client, and bundle-ID /
  certificate / profile / Build Upload operations; permission-hardened credential
  storage; the release manifest.
- `Sources/SigningKit` — provisioning-profile CMS parsing, entitlement derivation
  (including App Groups), native shallow and deep (extension) signing and
  verification, pinned public Apple signing trust, and IPA packaging.
- `Sources/DeviceKit` — native usbmux discovery, pair-record access, lockdown session
  TLS, AFC staging, installation proxy, bounded native USB installation, mDNS DNS-SD,
  remote-pairing Pair-Verify, the SRP-3072 Pair-Setup bootstrap, CoreDevice
  tunnel/run integration, and the native cancellable OpenSSL 3
  TLS-PSK/`CDTunnel` connection.
- `Sources/ProductCore` — product-level environment diagnostics used by `doctor`.
- `Sources/stupid-app` — the cross-platform CLI.
- `docs/sdk-export-format.md` — the SDK bundle archive and manifest specification.
- `docs/engineering-handover.md` — the maintained engineering source of truth.
- `docs/implementation-notes.md` — the chronological engineering log.
- `docs/clean-host-setup.md` — clean-host setup and recovery procedures.
- `docs/macos-clean-host-setup.md` — macOS setup and recovery.
- `skills/stupid-app-cli/` — agent-facing CLI usage skill distributed with the binary.

## Export (macOS)

```bash
swift run stupid-app sdk export \
  --xcode /Applications/Xcode.app \
  --host x86_64-unknown-linux-gnu \
  --target arm64-apple-ios \
  --output .
```

Produces `stupid-app-ios-arm64-apple-ios-x86_64-unknown-linux-gnu.artifactbundle.tar.zst`
and prints its SHA-256. The export holds one platform (no macOS content) and pins
the Linux-hosted Darwin toolset (`ld64.lld`, `libtool`, `dsymutil`) by version and
checksum.

`--target arm64-apple-ios-simulator` exports the simulator instead, as the Swift SDK
`stupid-app-ios-simulator`
(`stupid-app-ios-simulator-arm64-apple-ios-simulator-x86_64-unknown-linux-gnu.artifactbundle.tar.zst`).
Import it beside the device SDK; `run --simulator` on Linux builds with it.

## Simulators on Linux

On Linux the simulator is [x86Sim](https://github.com/x86sim/x86sim)'s, set up by
[stupid simulator](https://github.com/stephancill/stupid-simulator)'s `stupidsim-linux`.
`stupid-app simulators` lists its devices, and `stupid-app run --simulator [--udid <name or
UDID>]` builds with the imported simulator SDK, ad-hoc signs natively (the signature
`codesign -s -` makes; simulator output only), boots the device if needed, and installs and
launches the app. `stupidsim` then reads and drives the screen. Verified on Ubuntu 24.04
(Swift 6.4.2, Xcode 27 SDKs): a new app built and launched, and an edit rebuilt and
relaunched in 17 s.

## Claude Code cloud sessions and CI

One command sets up a fresh x86-64 Ubuntu 24.04 machine with no Mac: the Swift toolchain,
`stupid-app`, both SDKs, and an iOS simulator with `stupidsim`:

```bash
# downloaded, then run: an agent's permission check may refuse piping a download into bash
curl -fsSL -o cloud-setup.sh https://raw.githubusercontent.com/stephancill/stupid-app-cli/main/scripts/cloud-setup.sh && bash cloud-setup.sh
stupidsim-linux boot                       # each session; waits for the home screen
cd MyApp && stupid-app run --simulator     # build, install and launch; then stupidsim
```

Everything comes from stupid simulator's public store. That includes the device and
simulator SDKs exported from Xcode (Apple's SDK files, published there by the maintainer's
decision) and the Swift toolchain, mirrored because cloud sessions cannot reach swift.org.

## Import (Linux)

```bash
swift build
.build/debug/stupid-app sdk import stupid-app-ios-arm64-apple-ios-x86_64-unknown-linux-gnu.artifactbundle.tar.zst \
  --expected-sha256 <sha256>
```

Verifies the archive checksum, rejects unsafe archive entries, verifies every declared
file checksum, checks host triple and Swift compiler compatibility, then registers the
bundle with `swift sdk install`.

## Cross-compile (Linux)

```bash
swift sdk list          # -> stupid-app-ios
swift build --swift-sdk stupid-app-ios
```

## Tests

```bash
swift test
```

Building `DeviceKit` requires OpenSSL 3.x (`libssl-dev` on Ubuntu or `openssl@3` via
Homebrew). USB auto-discovery, existing pair-record loading, lockdown session TLS, and
USB installation use the native usbmux, AFC, and installation-proxy clients. Fresh
pairing, remote pairing, network tunneling, RSD, and AppService are also native; no
Python stack is required.

## License and provenance

Adapts design concepts from xtool (MIT). The vendored LZFSE encoder is BSD-3-Clause
(see `THIRD_PARTY_NOTICES.md`). The native signer bundles only Apple's public WWDR G3
intermediate and Apple Inc. root certificates, pinned by DER SHA-256. See
`docs/implementation-notes.md` for provenance and the engineering handover for the
current architecture.
