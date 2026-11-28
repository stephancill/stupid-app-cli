## Wireless development

Pair the phone once with `device pair --usb`, then use
`run --network --udid <udid>` for daily development on macOS or Linux. Keep the
phone unlocked and connected to the same network as the deployment host.
The GUI's wireless Run invokes this command.

Consult command help for host-specific initial-pairing and USB requirements.

## Command reference

Common command forms for `stupid-app`. Run `stupid-app --help` or
`stupid-app help <command>` for the authoritative version; this reference tracks
the current build.

## Top level

```text
stupid-app --version   # -v: print the product version + host Swift compiler line
stupid-app <subcommand>
```

Subcommands: `doctor`, `gui`, `new`, `sdk`, `build`, `credentials`, `signing`,
`devices`, `device`, `run`, `simulators`, `release`, `coredevice-helper`.

`coredevice-helper` is an internal implementation command. Use the public
workflow commands below. `gui` is macOS-only.

## gui

```text
stupid-app gui
```

Opens the native macOS desktop GUI. A macOS-only SwiftUI app (the `stupid-app-gui`
executable, launched next to `stupid-app`) exposes a native menu bar and toolbar that
execute the CLI commands (Doctor, Build, and the selected device's Run) by spawning the
CLI as a subprocess and streaming stdout/stderr into a live log pane. A device-selection
dropdown (with a refresh button beside it) picks the run target across simulators,
USB-attached, and network-paired devices; transport mode and UDID are derived from the
chosen device. Wireless Run uses the process-local transport. Includes a project
directory picker and a Stop control; on non-macOS hosts the subcommand is not registered.

## doctor

```text
stupid-app doctor [--project <dir>] [--home <cred-dir>] [--sdk-id <id>] [--swift <path>]
```

Checks the host toolchain, imported SDK compatibility, native signing trust,
OpenSSL 3.x, CoreDevice helper, credential/identity/pairing presence and
permissions, device prerequisites, and project config. Required
failures exit unsuccessfully; incomplete workflow state is a warning. Never
reads or prints secret values. `--project` defaults to `.` and is used to
validate a `stupid-app.yml` project.

## new

```text
stupid-app new <name> [--bundle-id <id>] [--deployment-target <ver>] [--icon <png>] [--output <dir>]
```

Scaffolds a SwiftPM/SwiftUI iOS project. `<name>` is the project/product name.
`--bundle-id` is the exact identifier (e.g. `net.example.acceptance-app`);
`--deployment-target` defaults to `17.0`; `--icon` copies a square source PNG to
`Resources/AppIcon.png`; `--output` defaults to the current directory. An icon is
optional for local build/run but required by App Store Connect. New scaffolds set
`ITSAppUsesNonExemptEncryption=false`; change it when that declaration is not true.

## sdk

```text
stupid-app sdk export --host <triple> [--xcode <path>] [--target arm64-apple-ios|arm64-apple-ios-simulator] [--output <dir>] [--scratch <dir>]
stupid-app sdk import <archive> [--expected-sha256 <sha256>] [--swift <path>]
```

- `export` (macOS only) writes a checksummed bundle for one platform:
  `stupid-app-ios-arm64-apple-ios-<host>.artifactbundle.tar.zst` (Swift SDK
  `stupid-app-ios`), or with `--target arm64-apple-ios-simulator`
  `stupid-app-ios-simulator-arm64-apple-ios-simulator-<host>.artifactbundle.tar.zst`
  (Swift SDK `stupid-app-ios-simulator`, for `run --simulator` on Linux). `--xcode` defaults to
  `/Applications/Xcode.app`. Linux host triples download the pinned Linux
  darwin-tools; macOS host triples stage pinned Homebrew LLVM tools for the
  Xcode-absent path.
- `import` verifies the archive SHA-256 (when given) and every declared file
  checksum, rejects unsafe paths, checks host triple and Swift compatibility,
  then registers the bundle with `swift sdk install` under artifact ID
  `stupid-app-ios`.

## build

```text
stupid-app build [--configuration debug|release] [--sdk-id <id>] [--sdk-version <ver>] [--swift <path>]
```

Builds an unsigned `.app` (Xcode SDK in place on Xcode-present macOS, otherwise
the imported bundle). `--configuration` defaults to `debug`. `--sdk-version`
overrides the SDK version reported in `LC_BUILD_VERSION`. Uses the `stupid-app-ios`
artifact by default.

## credentials

```text
stupid-app credentials add [--key-id <id>] [--issuer-id <id>] [--p8 <path>] [--team-id <TEAM>] [--home <dir>]
```

Stores the App Store Connect API key and developer team identity. Default home
is `~/.stupid-app/credentials`. Files are owner-only (`0600`) in a `0700`
directory. Equivalent options accepted by `signing setup`.

## signing

```text
stupid-app signing setup <options>
```

The single provisioning command. Options:

- `--kind <distribution|development>` — repeatable; defaults to both kinds.
- `--bundle-id <id>` — repeatable; defaults to the bundle ID in `stupid-app.yml`
  when run in a project directory.
- `--profile-name <prefix>` — profile display-name prefix; the full profile name is
  `<prefix> <bundle-id> <Development|AppStore>`, so app and extension profiles never
  collide on a shared name. Omit it and the derived `<bundle-id> Development|AppStore`
  name is used.
- `--udid <udid>` — physical device UDID; development setup runs only when given.
- `--device-name <name>` — device display name for registration.
- `--platform <ios|tvos>` — profile platform (`IOS_*` or `TVOS_*` profile types);
  defaults to `stupid-app.yml`'s `platform`, else `ios`. Devices and bundle IDs stay `IOS`
  in App Store Connect for both.
- `--import-key <pem>` / `--import-cert <pem>` / `--cert-id <id>` — import an
  existing identity and its App Store Connect certificate resource ID instead of
  minting one.
- `--from-xcode` — macOS only; reuse a Keychain identity and Xcode-managed
  provisioning profile for the exact bundle.
- `--key-id`, `--issuer-id`, `--p8`, `--team-id` — store ASC credentials when
  provided (skips a separate `credentials add`).
- `--home <dir>` — credential store directory.

```text
stupid-app signing fetch [--bundle-id <id> ...] [--certificate-id <id>] [--home <dir>]
```

Read-only: downloads the distribution certificate (stored without a private key) and,
for each bundle (default: the app and extensions in `stupid-app.yml`), the active,
unexpired App Store profile that includes it and expires last. The certificate ID
defaults to the release session's, then the stored one. Refuses to replace a different
certificate while a distribution key is stored. Never creates certificates or profiles:
when none fits, run `signing setup --kind distribution` where the App Store Connect key is.

### Release sessions

`STUPID_APP_RELEASE_SESSION=<url>` routes every App Store Connect call through a signing
broker's approved release session and makes `release archive` sign through it, so the
host needs neither the App Store Connect key nor the distribution private key. The URL
carries the session's secret; it must be https (http only for localhost). The session
provides `GET info` (`teamId`, `distributionCertificateId`, `bundleIds`), the App Store
Connect proxy under `asc/v1/`, and `POST sign` (one RSA signature per signed bundle).

## devices

```text
stupid-app devices          # alias for `list`
stupid-app devices list     [--home <dir>]
stupid-app devices add --udid <udid> [--name <name>] [--home <dir>]
```

Lists or registers App Store Connect devices. `--name` defaults to `iPhone`.

## device

```text
stupid-app device list [--usbmux <addr>] [--home <dir>] [--json]
stupid-app device pair --usb [--udid <udid>] [--usbmux <addr>] [--timeout <sec>] [--replace-lockdown-record] [--home <dir>]
stupid-app device pair --network [--host <ip> --port <port>] [--pin <pin> | --pin-file <path>] [--timeout <sec>] [--home <dir>]
stupid-app device container --udid <udid> --bundle-id <id> (--ls <dir> | --pull <file> [--output <path>]) [--home <dir>]
stupid-app device crash [--path <file>] [--udid <udid>] [--filter <name>] [--network] [--json] [--home <dir>]
```

`device list` prints the locally known devices: USB-attached UDIDs (best-effort via
usbmuxd) and each saved network pairing record with its device UDID when a mapping
exists, surfacing unmapped records that still need a fresh `device pair --usb`.
`--json` emits `{"usbDevices":[...],"usbError":"…","networkPairings":[{"identifier":"…","udid":"…"}]}`
for machine consumption (used by the GUI device list).

`device pair` bootstraps lockdown trust natively and then CoreDevice remote pairing over
USB. `--usbmux` accepts a Unix socket or `HOST:PORT`. `--timeout` defaults to 30
seconds — raise it (e.g. `180`) when the on-device Trust dialog needs time.
`--replace-lockdown-record` writes a fresh lockdown trust record instead of
reusing the existing one. Consult `device pair --help` for host-specific setup.

`device pair --network` pairs a device with no USB trust path, such as an Apple TV.
Open Settings > Remotes and Devices > Remote App and Devices on the TV; the command
discovers its `_remotepairing-manual-pairing._tcp` advertisement (macOS DNS-SD; pass
`--host`/`--port` elsewhere), runs Pair-Setup with the PIN the TV then shows (prompted
for, `--pin`, or read from `--pin-file` once it appears, for non-interactive runs), stores
the record, then reads the device UDID over the paired tunnel and maps it. It prints the
UDID for `signing setup --udid` and `run --network --udid`.

`device container` reads an installed development app's data container on a
network-paired device (iPhone or Apple TV) through `house_arrest` over the CoreDevice
tunnel: `--ls Library/Caches` lists a directory, `--pull Library/Caches/app.log` prints a
file or writes it to `--output`. Useful for app-written logs, since live device logs are
not streamed over the network yet.

`device crash` parses an iOS crash report and prints a human-readable summary
(termination namespace/code/reason, exception, application-specific detail) or,
with `--json`, machine-readable fields. It classifies watchdog/resource-limit
terminations (jetsam, `cpu usage`, memory/exc_resource) so a launch crash such as
a `SIGKILL` from excessive logging is surfaced directly.

- With `--path <file>` it parses a local `.ips` file.
- With `--udid <udid>` (a usbmux serial/UDID) it pulls the newest matching report
  from the device's crash-report service over USB using native lockdown and AFC,
  then parses it. `--filter <name>` is a substring against
  report file names (e.g. `CrashTester`); the newest by embedded timestamp is
  chosen.
- `--home` points at the credential store (default `~/.stupid-app/credentials`).

## run

```text
stupid-app run [--usb|--network|--simulator|--mac] [--udid <udid>] [--configuration debug|release] [--sdk-id <id>] [--swift <path>] [--usbmux <addr>] [--home <dir>]
```

Builds, signs once (Apple Development), packages, installs, and launches.

- `--configuration` — `debug` (default) or `release`. A release build is optimized
  (SwiftPM `-c release`) but still development-signed with `get-task-allow=true`; use it
  to check performance or device CPU limits. Its `.app`, `.ipa` and `--mac` install live
  under `.build/<triple>/release/`, separate from the debug ones.

- `--usb` — install over a USB-connected device.
- `--network` — discover over mDNS, open a process-local CoreDevice tunnel,
  install and launch on macOS and Linux. Pair via
  `device pair --usb` (or `--network` for Apple TV) beforehand. tvOS launch needs the
  developer disk image mounted, which stupid-app does not do yet: the app installs and
  the command then fails at launch; open the app from the Apple TV home screen.
  Supports one tunnel per process and 16 service
  streams, with MTU capped at 1500 and bounded buffers.
- `--simulator` — builds for the simulator SDK, ad-hoc signs, boots, installs and
  launches: via `simctl` with Xcode (macOS), or on Linux with the imported
  `stupid-app-ios-simulator` SDK, a native ad-hoc signature and x86Sim (booting through
  stupid simulator's `stupidsim-linux`). `--udid` there takes an x86Sim device name or
  UDID; `--sdk-id` defaults to `stupid-app-ios-simulator`.
- `--mac` — Apple Silicon macOS only; builds the ordinary `arm64-apple-ios`
  app, development-signs it for this Mac's provisioning UDID, creates the
  `Wrapper/<app>.app` + `WrappedBundle` compatibility layout inside
  `.MacInstall/<display name>.app` (an earlier `<product>.app` install is removed), registers it with
  LaunchServices, registers each nested `.appex` with PlugInKit (`pluginkit -a`),
  and launches it. No Xcode project or TestFlight upload is used. A nested Safari
  Web Extension's web content runs in Safari, but native messaging is not available.
- `--udid` is required for network runs. USB selects the sole attached device
  when omitted; simulator selects a booted device or the first available device.

## simulators

```text
stupid-app simulators [--json]
```

Lists simulator runtimes and devices: Xcode's (macOS), or x86Sim's devices on Linux
(runtime `x86sim`, state `Booted` or `Shutdown`). `--json` prints a
machine-readable object (`{"runtimes":[...],"devices":[...]}`) with each device's
`name`, `udid`, `state`, and `runtimeIdentifier`; the GUI uses this for its refreshed
device list.

## release

```text
stupid-app release preflight [--home <dir>]
stupid-app release archive [--sdk-id <id>] [--swift <path>] [--sdk-version <ver>] [--home <dir>] [--output <dir>]
stupid-app release upload [--wait] [--ipa <path>] [--app-bundle-id <id>] [--home <dir>] [--output <dir>] [--poll-interval <sec>] [--sdk-id <id>] [--swift <path>]
stupid-app release status [--live] [--home <dir>] [--output <dir>]
stupid-app release new-build [--home <dir>] [--bundle-id <id>] [--build-number <n>]
stupid-app release bump [--build-number <n>] [--shallow] [--marketing]
stupid-app release external-beta [--build-id <id>] [--group <id>] [--group-name <name>] [--whats-new <text>] [--no-wait] [--home <dir>] [--output <dir>] [--poll-interval <sec>]
stupid-app release beta-group list [--home <dir>] [--bundle-id <id>]
stupid-app release beta-group create [--name <name>] [--home <dir>] [--bundle-id <id>]
stupid-app release beta-group add-build --group <id> --build-id <id>
stupid-app release beta-group add-tester --group <id> --email <addr> [--first-name <n>] [--last-name <n>]
stupid-app release beta-notes --whats-new <text> [--build-id <id>] [--home <dir>] [--output <dir>]
```

- `preflight` — local (no ASC call) gate: app and every extension must share
  `CFBundleShortVersionString`/`CFBundleVersion` in lockstep and the app must declare
  an `ITSAppUsesNonExemptEncryption` Boolean. Fails fast on the drift/export-compliance
  mistakes that would otherwise become post-upload rejections.
- `archive` — release-configure build, one real Apple Distribution signing pass
  (no timestamps), native `Assets.car`, App Store profile embedded, IPA packaged
  to `./.release/<product>.ipa` (override with `--output`). With
  `STUPID_APP_RELEASE_SESSION` set it signs through the session and needs only the
  stored certificate (`signing fetch`).
- `upload` — resolves the exact app by bundle ID and version/build number,
  rejects duplicate build numbers, runs `preflight` first, uploads via the
  Build Upload APIs, and with `--wait` polls until internally TestFlight-ready
  (`VALID` / `READY_FOR_BETA_TESTING`). Writes the public-safe release manifest.
  `--ipa` and `--output` default to `./.release`. A build number that already
  exists (e.g. from a killed earlier run) is reported as an already-uploaded
  state pointing at `release status --live`, not a packaging failure.
- `status` — reports the recorded last release; `--live` queries App Store
  Connect for the current processing/beta state of the resolved build. An upload
  without `--wait` records no build, so `--live` looks it up by app, version and
  build number and saves it to the manifest; until App Store Connect creates it (a
  few minutes after upload) it says to try again. Also reports the recorded
  external-beta submission and group ids.
- `new-build` — suggests the next integer build number based on the latest
  uploaded build, or increments `--build-number` when given.
- `bump` — increments `CFBundleVersion` in `Info.plist` and every bundled
  extension's plist in lockstep (a deep release shares one build), or sets it to
  `--build-number`. `--shallow` bumps only the app plist; `--marketing` bumps
  `CFBundleShortVersionString` instead. Build numbers may be dotted rather than
  plain integers.
- `external-beta` — makes an already-uploaded build externally testable. Resolves an
  external beta group (`--group` id, or by `--group-name`, creating one as needed),
  adds the build to it, optionally sets the `--whats-new` note, creates an external
  beta review submission (a re-run resumes the build's existing one unless it was
  rejected), and polls until external `IN_BETA_TESTING` by default; `--no-wait` exits
  after creating the submission. Each wait gives up after five minutes: Apple's review
  can take hours, so a time-out records the submission in the manifest and a later
  re-run resumes waiting without resubmitting. A `--whats-new` note may start with `-`
  (e.g. a bulleted list). The app's portal-managed Beta App
  Description must exist or Apple returns `MISSING_BETA_APP_DESCRIPTION`. Writes the
  submission/group ids and external state into the release manifest.
- `beta-group` — `list` shows the app's beta groups; `create` makes an external group
  (default name "External Testers"); `add-build` attaches a build to a group;
  `add-tester` enrolls a tester by email (internal groups cannot be assigned builds by
  hand — internal testers see all builds automatically).
- `beta-notes` — sets the per-build "What to Test" note without submitting.
  Without `--build-id` it uses the last release's build, looked up the same way as
  `status --live` when the upload recorded none. The note may start with `-`.
