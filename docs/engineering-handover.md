# Engineering Handover

## Document Purpose

This document is the current engineering source of truth for the project. Read it before planning or changing code. Update it whenever implementation changes the scope, architecture, command surface, compatibility matrix, security model, acceptance criteria, known risks, or recommended next work.

Historical work belongs in `docs/implementation-notes.md`. This document should describe the project as it exists now, not preserve obsolete plans.

## Current Status

**Linux arm64 package (2026-12-27).** `release-linux.yml` builds and publishes
`stupid-app-linux-aarch64.tar.gz` beside the x86_64 package, for Ubuntu 24.04. x86_64 remains
the production Linux host: on aarch64 `scripts/aarch64-sdk.sh` imports the device SDK and a debug
iOS app builds, but signing and device paths are not yet qualified, x86Sim's simulators need x86_64, and
`scripts/cloud-setup.sh` stays x86_64 only.

**Dynamic frameworks (2026-11-28).** Binary targets may now be dynamic-framework
XCFrameworks, local or remote zipped, and remote binary targets are accepted for static
archives too. The packer embeds the platform slice under `App.app/Frameworks/` (headers and
old signature stripped, executable thinned to arm64) and every signing path signs each
framework as a leaf before sealing the app in deep mode. See "Supported Project Model".
Qualified locally (simulator run, `codesign --verify --strict --deep` of a distribution
IPA); App Store processing, TestFlight and physical-device installs remain open.

**tvOS apps (2026-11-24).** `stupid-app.yml` takes `platform: tvos` (default `ios`).
`TargetPlatform` is now an OS (`ios`/`tvos`) plus environment (`device`/`simulator`), and
every SDK, triple, linker platform, `DT*` key and `CFBundleSupportedPlatforms` value derives
from it. tvOS builds need Xcode in place (imported SDK bundles stay iOS-only and fail
loudly): the Info.plist declares `UIDeviceFamily` 3, and the icon is a brand-assets catalog
(layered app icon, App Store icon, top shelf images generated from `iconPath`) compiled by
`actool` (`TVOSIconCatalog`), whose partial Info.plist is merged. `signing setup` creates
`TVOS_APP_DEVELOPMENT`/`TVOS_APP_STORE` profiles for tvOS projects (`--platform` overrides);
devices and bundle IDs remain `IOS` in App Store Connect. `device pair --network` pairs an
Apple TV over the network (`NetworkManualPairer`): it browses
`_remotepairing-manual-pairing._tcp`, runs the shared CoreDevice Pair-Setup with the
on-screen PIN in RPPairing JSON frames (an unpaired TV reports no identifier or UDID, so
the advertised identifier names the record; `createRemoteUnlockKey` has no host key on
tvOS and is optional there), then reads the UDID through the paired tunnel and maps it.
`run --network` installs on the Apple TV. Verified on an Apple TV HD (tvOS 26): pair,
development profile, install. Open: launching needs `com.apple.coredevice.appservice`,
which a tvOS device only offers once the personalized developer disk image is mounted; a
native DDI mount (TSS personalization + mobile_image_mounter) is the next step, so tvOS
apps are opened from the home screen meanwhile. `device container` lists and pulls files from a
development app's container over the network (`house_arrest`), the supported way to read
app-written logs; live log streaming over the userspace tunnel is not working yet. `release archive`/`upload` are not yet
tvOS-aware (App Store profile kind and `TV_OS` build platform).

**Release sessions (2026-11-21).** A host can archive and upload without the App Store
Connect key or the distribution private key. With `STUPID_APP_RELEASE_SESSION` set to an
approved session URL from a signing broker, `ASCContext` sends every App Store Connect
request through the session (no JWT is created locally) and `release archive` signs
through it with a `CMSSigner`; `signing fetch` downloads the distribution certificate and
App Store profiles read-only. The broker side is planned in the permissions-broker
repository (`docs/APPLE_RELEASE_SESSIONS.md`) for TestFlight uploads from GitHub Actions.
See "Certificate And Credential Storage" and "Signing Engine". The composite action
`.github/actions/testflight` runs this in GitHub Actions (OIDC to the broker, then `signing
fetch`, build-number bump, `release archive`, `release upload --wait`), after
`scripts/cloud-setup.sh --device-only`, which skips the simulator and its SDK.

**Linux simulators and cloud sessions (2026-11-18).** Without Xcode, `run --simulator`
builds with the imported `stupid-app-ios-simulator` SDK (`sdk export --target
arm64-apple-ios-simulator`), ad-hoc signs natively, and installs and launches in x86Sim's
simulator (set up by stupid simulator's `stupidsim-linux`), then checks the app reached the
front. Imported-SDK builds need `stupid-app-macros` (`Tools/StupidAppMacros`) because
Xcode 27's SDK expands `@State`, `@Entry`, `@Model` and `#Preview` through macOS-only
plugins, and refuse a Swift whose major.minor differs from the SDK's.
`scripts/cloud-setup.sh` sets up a fresh Ubuntu 24.04 machine (toolchain, stupid-app,
SDKs, simulator) from stupid simulator's public store. After apt, the simulator's setup and the
SDK downloads run in the background while the toolchain installs (about 105 s in a cloud session).

macOS host support is scoped in `docs/macos-host-support-scope.md` as an additive
initiative with confirmed design decisions: two host modes selected by Xcode presence
(the Xcode-present mode builds against Xcode's iPhoneOS SDK, linker, and bundled `swift`
in place with no artifact-bundle copy; the imported-bundle mode uses the device-only
bundle and a swift.org toolchain), simulator support via `xcrun simctl` in the
Xcode-present mode, and the Xcode-present path proven before the Xcode-absent path. The
Xcode-present build path is implemented (Gate M0 work area 1): `XcodeLocator` resolves
the selected developer directory like `xcode-select` without `xcrun`, `doctor` reports
the active host SDK mode, and `build`/`run --usb`/`run --network`/`release archive`
build through Xcode's SDK in place with the real `LC_BUILD_VERSION` SDK value. The
simulator run loop is also implemented (Gate M1): `stupid-app simulators` lists
runtimes/devices and `stupid-app run --simulator [--udid <id>]` builds for
`arm64-apple-ios-simulator` in place, ad-hoc signs the app, and boots/installs/launches
through `simctl`. The shared DeviceKit stack supports macOS device deployment
(Gate M3), with platform-aware process cleanup and `doctor` checks. Wireless
deployment uses the process-local lwIP transport on macOS and Linux as of 0.0.20.
The GUI's wireless Run invokes the same CLI command.

Apple Silicon local compatibility execution uses `stupid-app run --mac`. It
retains the device build and development profile, creates the
`Wrapper/<app>.app` plus `WrappedBundle` layout inside an outer bundle named after the
app's display name (`.MacInstall/<display name>.app`, the App Store install shape; macOS
names the app after it), removes an earlier `<product>.app` install, registers the app and nested
extensions, and launches through UIKitSystem. Safari Web Extension web content
runs in Safari. Native messaging requires the plugin registration created by an
Apple installer, so use TestFlight or an Xcode-installed build for that flow.

`device pair --usb` and `run --usb` are physically qualified on a connected
iPhone. Wireless discovery uses the system DNS-SD API. The process-local
transport caps the MTU at 1500 and uses the advertised RSD service ports.
The Xcode-present release path (Gate M2) is now
qualified: a macOS-produced distribution IPA passed `codesign --verify --strict`,
processed to `VALID`/internal `IN_BETA_TESTING`, and installed and launched through
TestFlight on the physical device (it had to reuse the WSL-provisioned distribution
identity and App Store profile because Apple's distribution-certificate limit blocks
minting a new one). The Xcode-absent
macOS path (M4) remains. Linux remains the validated reference host and macOS must pass
its own clean-host proof gates (Gate M0: Xcode-present build; M1: simulator run loop; M2:
macOS-produced release; M3: Xcode-present device deployment; M4: Xcode-absent path; M5:
productization).

The project is in technical validation. Gate 0 (SDK and compiler proof) is complete: a
device-only, checksummed iPhoneOS Swift SDK bundle is exported on macOS by
`stupid-app sdk export`, validated and imported on the isolated `iosdev-ubuntu` WSL host
by `stupid-app sdk import`, and a minimal SwiftUI app compiles and links to an ARM64
Mach-O using the imported SDK.

Gate 1 (distribution signing proof) is complete on the isolated WSL host. The CLI now
scaffolds projects (`stupid-app new` + `stupid-app.yml`), plans and assembles an
unsigned `.app` with the imported SDK (`stupid-app build`), manages permission-hardened
App Store Connect credentials and a distribution identity (`stupid-app credentials add`,
`stupid-app signing setup --kind distribution`), and produces a real Apple
Distribution-signed IPA with `stupid-app release archive`. The project-owned native
Swift signer signs once with timestamps disabled; output is independently checked by the
native verifier and was qualified with macOS `codesign --verify --strict`, App Store
processing, and TestFlight installation. The retired `rcodesign` qualification pin
remains in `docs/rcodesign-pin.md` as historical provenance.

The project-owned native shallow-app signer is also fully qualified. A native-only
development IPA installed and remained running on a physical iPhone; the exact native
distribution IPA passed macOS `codesign --verify --strict`, App Store processing reported
`VALID` and `IN_BETA_TESTING`, and the TestFlight build installed and remained running.
Native signing is the only command path. The product bundles Apple's public WWDR G3
intermediate and Apple Inc. root certificates, pins their DER SHA-256 values, validates
their signatures and validity, and uses them only when the stored signing leaf chains to
WWDR G3. An unsupported issuer or Apple chain rotation fails loudly and requires a tool
update; there is no network retrieval, caller-supplied chain, or signer fallback.
The cut-over command was rebuilt on the isolated WSL host and produced a distribution
IPA from the existing real identity/profile using only the bundled trust selector and
native post-sign verifier.

Gate 2 (Linux Build Upload proof) is complete on the isolated WSL host. The App Store
Connect Build Upload client (`POST /v1/buildUploads`, `POST /v1/buildUploadFiles`,
execution of returned `DeliveryFileUploadOperation`s, `PATCH` commit with source
checksums), exact-build resolution by app + marketing version + build number, and
processing/internal-beta polling live in `ASCKit`; `stupid-app release upload --wait`
uploads a distribution IPA and writes the release manifest. The accepted Linux-built
IPA uses the native `Assets.car` writer with pinned Apple LZFSE compression and nested
`CFBundleIconName` metadata matching `actool`; App Store Connect reported the build
`VALID` and `READY_FOR_BETA_TESTING`. The build installed through TestFlight and
launched successfully. See "Live Gate 2 Upload Findings" below.

Gate 3 (development signing proof) is complete on the isolated WSL host. Device
registration, development certificate/profile creation, entitlement reconciliation,
one-pass signing, IPA packaging, USB installation, and launch were exercised on a
physical iPhone. WSL USBIP required a qualified `usbmuxd` 1.1.1 build using 16,383-byte
short-packet transfers; the stock 49,152-byte transfer size is corrupted by USBIP.
Launch on iOS 26.6 uses the native CoreDevice USB services because the legacy DVT
lockdown service returns `InvalidService`. The lifecycle is integrated into `run --usb`.

Gate 4 (wireless transport proof) is complete on the isolated WSL host. The CLI
bootstraps CoreDevice remote pairing through `stupid-app device pair --usb` and
stores the record under the permission-hardened credential directory. Wireless
installation and launch use `stupid-app run --network --udid <udid>`. Version 0.0.20
uses the process-local lwIP transport; current qualification is recorded below.

Gate 5 (product CLI) is in progress. `stupid-app doctor` now performs structured
pass/warning/failure checks for the host Swift and imported SDK compatibility pair,
native signing trust, the native CoreDevice TLS and helper availability,
credential/signing/pairing presence and permissions, host-specific device prerequisites,
and project configuration. It exits unsuccessfully for required-environment failures
without reading or printing secret contents. The proposed command surface is complete
including `release status`. The temporary debug environment was removed and `doctor`
passes on the isolated WSL host; the host now registers the SDK under the single
`stupid-app-ios` artifact ID (the legacy `ios-dev` registration was removed), and the
Linux-facing defect the re-sync surfaced was fixed so the full suite passes on Linux.
The final clean-host acceptance run remains open. See `docs/clean-host-setup.md` for
repeatable setup and recovery.

The promoted SwiftNIO SSL CoreDevice connection spike produced a **no-go** result. A live
Python 3.13 control proved that the iPhone listener requires TLS 1.2
`PSK-AES128-GCM-SHA256` with an empty identity and completed the bounded `CDTunnel`
exchange. NIOSSL's vendored BoringSSL does not implement that cipher, and NIOSSL rejects
an empty PSK identity before BoringSSL. The phone also rejected the CBC-PSK suite that
NIOSSL does support. The experimental NIOSSL client and dependencies were removed.
A revised system-OpenSSL 3 implementation now lives in `DeviceKit` and has completed the
exact physical TLS and `CDTunnel` exchange from Swift-owned orchestration after promotion.
It owns copied PSK material and the socket through a cancellable handle, uses one total
deadline and nonblocking OpenSSL I/O, and passed hermetic timeout/cancellation cleanup on
macOS and Linux plus a repeated physical exchange on the isolated WSL host. OpenSSL 3.x
is now a product build/runtime dependency and is checked by `doctor`. `DeviceKit` also
contains a native plist-protocol usbmux client for `ReadBUID`, `ListDevices`, pair-record
read/write, `Connect`, and lockdown `QueryType`/`GetValue`/`SetValue` framing. It now also
decodes existing pair records, performs in-place client-certificate lockdown session TLS,
starts services, opens their usbmux ports with optional service TLS, and stops sessions.
The native AFC and installation-proxy clients stream a development IPA to a unique
`/PublicStaging` path, install it as a developer package, verify the exact bundle ID, and
remove the staged file on success or failure. `run --usb` now uses the native stack for
discovery and installation. Native lockdown pairing now generates the exact OpenSSL 3
root/host/device RSA certificate chain, handles the Trust response, stores the record in
the owner-only CoreDevice pairing cache, establishes session TLS, and enables and verifies
wireless lockdown. A native RemoteXPC/RSD slice now implements the XPC binary dictionary
codec (verified byte-for-byte against the pinned pymobiledevice3 reference), the
RemoteXPC HTTP/2-derived framing and handshake, an RSD client that resolves device UDID
and advertised services, and a CoreDevice AppService launch client.

The network run path is now fully native: a Swift mDNS DNS-SD browser discovers
`_remotepairing._tcp.local.` advertisements, a native remote-pairing client reads the
saved remote pairing record and performs the X25519/HKDF-SHA512/ChaCha20-Poly1305
Pair-Verify over the advertised listener, and a persistent OpenSSL TLS-PSK tunnel
(added to `CCoreDeviceTLS`) relays IPv6 packets to the process-local lwIP stack
for installs as of 0.0.20. `device pair --usb` performs native lockdown pairing, then
establishes the CoreDevice USB tunnel, runs the SRP-3072 Pair-Setup exchange over the RSD
`com.apple.internal.dt.coredevice.untrusted.tunnelservice` service, and writes the
`remote_<identifier>.plist` record. The pinned Python stack (`CoreDeviceRunner`, the
bundled helper, and `Tools/pymobiledevice3`) has been removed; no product command invokes
Python.

**Native `run --network` is now end-to-end qualified** on the isolated WSL host. The
previous blocker (the device appeared to close the tunnel after its RSD SETTINGS frame,
so the peer-info never arrived) was a defect in the persistent network relay: it treated
any `SSL_read_ex` return of `0` as a peer close, but on the non-blocking OpenSSL socket
that return also means `SSL_ERROR_WANT_READ`. The device kept sending the peer-info; the
relay had simply exited, so the RSD client never received it. The fix calls
`SSL_get_error` and treats only `SSL_ERROR_ZERO_RETURN` as a close, and drains all
available decrypted bytes regardless of poll state. The same latent fix was applied to the
USB lockdown relay. Three consecutive physically unplugged `run --network` runs now each
build, sign once, package, discover, tunnel, install, verify, and launch the development
app with no residual processes or interfaces. See `docs/implementation-notes.md` for the
full investigation, ruled-out hypotheses, and verification.

Product and executable naming is decided: the CLI and package are `stupid-app`, the
project-level configuration file is `stupid-app.yml`, the SDK artifact ID is
`stupid-app-ios`, and the SDK exporter is the `sdk export` subcommand of the same tool
rather than a standalone executable. The WSL distribution name `iosdev-ubuntu` remains
unchanged.

## Next Priority: One-Step Credential Bootstrap And Xcode Credential Reuse

Status: **implemented** (`stupid-app signing setup` as the single provisioning command,
including `--from-xcode`), with a clean-host macOS proof still open. See the
"Implementation Notes" subsection and `docs/implementation-notes.md`. This is the next
implementation priority after the current productization work. It reduces the credential
setup burden and reuses signing credentials the user has already configured in Xcode.

### Motivation

Xcode bootstraps signing from a single sign-in: with an Apple ID session and
"Automatically manage signing", every signing credential is derived and persisted in
well-known locations — certificates and private keys as codesigning identities in the
login Keychain (item CN `Apple Development:` / `Apple Distribution:`), provisioning
profiles in `~/Library/MobileDevice/Provisioning Profiles/*.mobileprovision`, and App
IDs/capabilities/devices in the Developer portal.

`stupid-app` cannot replicate the Apple-ID sign-in because the product invariant forbids
private Apple authentication and mandates App Store Connect team API keys plus public
APIs. One credential is therefore irreducible: the user must generate a single ASC team
API key (`.p8`) once. Everything else is derived automatically by
`stupid-app signing setup`, which is now the single provisioning command (the separate
`setup` bootstrap was collapsed into it).

### Command Surface

```text
stupid-app signing setup [--key-id --issuer-id --p8 --team-id] [--bundle-id ...] [--kind ...]
                         [--udid ...] [--from-xcode]
```

- `signing setup` is the one-stop credential and signing bootstrap. When ASC credential
  options are provided (`--key-id`, `--issuer-id`, `--p8`, `--team-id`), it stores them
  first (no separate `credentials add` needed); otherwise it uses the already-stored App
  Store Connect key. It then provisions the requested `--kind`(s) (default both
  distribution and development) for each `--bundle-id` (repeatable).
- `--bundle-id` may be omitted when the command is run from a project directory
  containing `stupid-app.yml`; the bundle ID is then read from that configuration file.
- Development setup runs only when `--udid` is provided (as a device must be
  registered); otherwise it is skipped with a note.
- The only manual input a fresh user creates is the single ASC `.p8` plus its IDs; every
  certificate, profile, and device registration step derives from it through the public
  API. Team ID is normally a flag but auto-derives from an imported Xcode profile when
  combined with `--from-xcode`.

  **Where to obtain each credential (fresh user):**

  1. **App Store Connect API key (`.p8`, plus its Key ID and Issuer ID)** — the one
     manual credential. Sign in to App Store Connect and open
     <https://appstoreconnect.apple.com/access/api> (Users and Access → Integrations →
     App Store Connect API → Generate API Key). Create a key with App Manager or Admin
     (Admin covers all operations; the minimum required role is narrowed empirically).
     After generation, App Store Connect shows the **Key ID** and **Issuer ID** and
     offers a one-time download of the `.p8` file. Download and keep the `.p8` private;
     it cannot be downloaded again. Requires a paid Apple Developer Program membership.
  2. **Developer Team ID (10-character, e.g. `AB12CD34EF`)** — sign in to
     <https://developer.apple.com/account> and open **Membership Details**; the Team ID
     is shown there. On macOS with Xcode configured, `signing setup --from-xcode`
     derives it automatically instead.
  3. **Bundle IDs** — supplied by the user as `--bundle-id`, or read from `stupid-app.yml`.

  Feed these to `stupid-app signing setup` as `--key-id`, `--issuer-id`, `--p8 <path>`,
  and `--team-id` (or via the `ASC_API_KEY_ID`, `ASC_API_ISSUER_ID`, `ASC_API_KEY_PATH`,
  and `DEVELOPER_TEAM_ID` environment variables).
- `signing setup --from-xcode` is macOS/Xcode-present-only. It:
  1. Enumerates codesigning identities via `security find-identity -v -p codesigning`,
     matches by purpose (CN prefix), and prefers the identity whose CN team matches the
     target.
  2. Extracts the identity to PEM (certificate via `security find-certificate -c`; private
     key via `security export -t identities -f pkcs12` split through `openssl pkcs12`).
     Keychain export policy: try a non-interactive export first so an already-authorized
     export succeeds; invoke the interactive Keychain authorization dialog
     when the item is access-restricted. Temp p12 lives in a `0700` temp directory and is
     deleted; credential material is never logged.
  3. Stores key and certificate via the existing `IdentityManager`
     `storeDevelopment`/`storeDistribution` (atomic, `0600`). Signing continues to use the
     project-owned native signer from the permission-hardened store; the Keychain is never
     a signing-time dependency.
  4. Derives the team ID from the certificate or the matched profile's `TeamIdentifier`.
  5. Selects the exact `--bundle-id` provisioning profile from
     `~/Library/MobileDevice/Provisioning Profiles` using `MobileProvisionParser`
     (application-identifier equals the bundle ID, kind matches, and certificate
     fingerprint matches the identity) and stores it in `profiles/`.
  6. When an ASC key is present, resolves the identity's App Store Connect
     `certificateID` by fingerprint via `GET /v1/certificates`; otherwise stores nil
     (sufficient for local build/run/release-archive; `release upload` requires an
     ASC-keyed step and fails loudly otherwise).
  7. Fails loudly on non-macOS or Xcode-absent hosts and when the exact bundle ID has no
     matching profile.

### Scope Boundaries

- Xcode reuse is a one-time import of the user's own existing identities via the public
  `security` and `openssl` tools and the public ASC API. It adds no private Apple
  authentication.
- This deliberately extends the macOS non-goal in
  `docs/macos-host-support-scope.md` (which excludes Keychain identities as a *signing
  kernel* at runtime). The Keychain is consulted only to import material once; the native
  signer remains the only signing engine and the hardened credential store remains the
  only persisted credential location.
- Exported material is written atomically with mode `0600`; temporary p12 files are
  cleaned up and never appear in logs, manifests, or commits.

### Implementation Notes

- New `Sources/SigningKit/XcodeCredentialImporter.swift` for keychain enumeration,
  export, and exact profile selection; reuse `MobileProvisionParser`, `IdentityManager`,
  and `CredentialStore`.
- `Sources/stupid-app/SigningSetupCommand.swift` is the single provisioning command: it
  stores credentials when supplied, provisions multiple `--kind`s and `--bundle-id`s,
  defaults the bundle ID from `stupid-app.yml` when omitted, and supports `--from-xcode`.
  The short-lived separate `Sources/stupid-app/SetupCommand.swift` was folded into it and
  removed.
- `IdentityManager.storeDevelopment`/`storeDistribution` accept an optional
  `certificateID` so an imported identity without an App Store Connect key is
  representable.
- `ASCOperations.listCertificates(certificateType:)` resolves an imported identity's App
  Store Connect certificate ID by content fingerprint.

### Verified Behavior And Environment Findings

- Keychain identities are enumerated with `security find-identity` (default search list,
  not a single keychain, which would return a different subset) and must not be exported
  through `SecKeyCopyExternalRepresentation` (returns empty for Keychain keys). The
  private key is recovered by exporting identities from every accessible search-list
  Keychain as PKCS#12 and matching the chosen certificate by RSA modulus, tolerating
  non-RSA keys and locked/password-protected Keychains (skipped, with an actionable
  error when no key matches).
- Xcode-managed `.mobileprovision` files omit `ProfileType` (they carry
  `IsXcodeManaged`); the signing kind is inferred from the profile's `get-task-allow`
  entitlement, falling back to the provisioned-device list.
- On this Mac, `--from-xcode --kind distribution` correctly fails loudly: the matching
  distribution private key lives in a password-protected project `build.keychain` and
  cannot be extracted, and no development profile for the development identity exists in
  `~/Library/MobileDevice/Provisioning Profiles`. Both are environment-specific, not
  code defects. A clean-host macOS proof (identity in an unlocked Keychain plus a
  matching Xcode-managed profile) is still required.
- Regression tests cover identity-line parsing, team-ID derivation, and exact profile
  selection with sanitized fixtures and no credentials (`XcodeCredentialImporterTests`,
  7 tests).

## Product Goal

Create a CLI that supports a complete iOS application workflow without requiring Xcode or a Mac during normal development and release operations:

1. Create a new iOS project from scratch on a supported non-macOS host.
2. Cross-compile and package a SwiftPM/SwiftUI application for a physical iPhone.
3. Provision and sign it with a real Apple Development certificate.
4. Install and launch it wirelessly on an iPhone after one USB trust and pairing bootstrap.
5. Produce a real Apple Distribution-signed IPA.
6. Upload the IPA without `xcrun`, `altool`, or Transporter.
7. Wait until App Store Connect reports a valid build ready for internal TestFlight.

Successful TestFlight processing and installation are the release correctness proof. Creating a ZIP named `.ipa` or completing an upload request is not sufficient.

## Locked Product Decisions

- A paid Apple Developer Program membership is required.
- Authentication uses an App Store Connect team API key and public APIs. Apple ID password, anisette, GrandSlam, and other private authentication APIs are out of scope.
- Version 1 supports CLI-owned SwiftPM applications with code-based SwiftUI interfaces.
- Version 1 targets physical ARM64 iPhones for release. Simulator execution is for
  development only: `simctl` with Xcode on macOS, and x86Sim on Linux (2026-11-18), with
  ad-hoc signing scoped to simulator output.
- One USB connection to the deployment host is acceptable for initial iPhone trust and pairing. Subsequent development runs must work over the local network.
- Device and release builds must use real Apple certificates. The pipeline must not pseudo-sign or ad-hoc sign an application as an intermediate step.
- The exact configured bundle identifier is retained. Do not add xtool-style `XTL-*` prefixes.
- The release artifact is a distribution-signed IPA plus a release manifest. An `.xcarchive` is not required for App Store Connect upload.
- App extensions and App Groups are now supported in an initial cut: `stupid-app.yml`
  may declare an `extensions:` list, each planned/built into `PlugIns/*.appex`, signed
  leaf-first by `DeepSigningPipeline` with per-file nested sealing, and provisioned with
  the `APP_GROUPS` capability. Design basis and remaining validation in
  `docs/app-extensions-app-groups-scope.md`.
- An isolated x86_64 Ubuntu 24.04 WSL 2 distribution is the initial Gate 0 build host. Renting a VPS and integrating the existing low-resource Raspberry Pi are deferred until a concrete need remains after WSL validation.
- No timeline estimates belong in planning documents. Use ordered gates and, only when useful, relative point estimates.

## Acceptance Criteria

### Project Creation And Build

On a clean supported Linux host:

```bash
stupid-app sdk import ios-sdk.tar.zst
stupid-app new AcceptanceApp
cd AcceptanceApp
stupid-app build
```

Acceptance conditions:

- Project creation does not invoke Xcode.
- The generated package builds with the imported Swift SDK.
- The application executable is ARM64 Mach-O, not ELF.
- The bundle contains a valid `Info.plist`, executable, resources, and expected minimum iOS version.
- Unsupported project inputs fail during planning with a clear diagnostic.

### Development Signing And Wireless Run

On a supported Linux deployment host on the same LAN as the iPhone:

```bash
stupid-app device pair --usb
stupid-app run --network --udid <udid>
```

Acceptance conditions:

- The iPhone is disconnected from USB before the run command.
- The IPA uses an Apple Development certificate and an iOS development provisioning profile.
- The signed entitlements agree with the embedded profile and include `get-task-allow=true`.
- Installation reaches 100 percent and the app launches.
- Three consecutive clean runs succeed without killing stale helper processes manually.
- No pseudo-signing or ad-hoc signing operation occurs.

### Distribution And TestFlight

```bash
stupid-app release archive
stupid-app release upload --wait
```

Acceptance conditions:

- The IPA uses an Apple Distribution certificate and an iOS App Store profile.
- The profile has no provisioned-device list.
- Signed entitlements include `get-task-allow=false` and are authorized by the profile.
- The exact IPA version and build number have not previously been uploaded.
- App Store Connect Build Upload completes.
- App Store Connect reports the resulting build as `VALID` and ready for internal beta testing.
- The build installs and launches through TestFlight.
- A release manifest records artifact hash, bundle ID, versions, upload resource ID, build resource ID, and processing state.

#### TestFlight Control-Plane Scope (external)

The Build Upload path above proves upload, processing, and internal-beta readiness. The
TestFlight **control-plane** APIs are implemented:

- `release external-beta` — resolves an external beta group (by `--group` id or by name,
  creating one as the build needs), adds the build, creates an external beta review
  submission (or resumes the build's existing one that isn't `REJECTED`; a build takes
  one), and unless `--no-wait` polls until the build reaches external `IN_BETA_TESTING`.
  Review state is the submission's `betaReviewState` (`WAITING_FOR_REVIEW`, `IN_REVIEW`,
  `APPROVED`, `REJECTED`); a missing or other value fails rather than polling. The build's
  `externalBuildState` passes through `WAITING_FOR_BETA_REVIEW`, `IN_BETA_REVIEW` and
  `BETA_APPROVED` while polling. Each wait gives up after five minutes; Apple's review can
  take hours, so a time-out records the submission in the manifest and a re-run resumes it.
  `--whats-new` takes a note starting with `-` (it is parsed unconditionally).
- `release beta-group [list|create|add-build|add-tester]` — manages external beta groups
  and external testers. Internal groups cannot be assigned builds via the API.
- `release beta-notes` — sets the per-build “What to Test” note.
- `release preflight` — a local, credential-free gate that fails loudly before an upload
  when the app and bundled extensions drift in marketing/build version or export
  compliance is missing/declared true. `release upload` runs the same gate first, so
  `ITMS-90062`-style and `MISSING_EXPORT_COMPLIANCE` failures happen locally.
- `release bump` handles dotted build numbers and safely bumps the marketing version with
  `--marketing`.

Out of scope (App Store delivery, not TestFlight):

- App Store review/versions/submissions, In-App Purchase, analytics/metrics, A/B
  experiments, and localized beta review notes (these stay portal-managed metadata).
- Creating the App Store Connect app record, associating App Group identifiers, and
  filling App Privacy data usage labels are manual prerequisites the public API cannot
  do. External review also requires the app's portal-managed Beta App Description;
  `release external-beta` surfaces Apple's `MISSING_BETA_APP_DESCRIPTION` response when
  it is absent.

## Supported Project Model

The first generated project should resemble:

```text
AcceptanceApp/
|-- Package.swift
|-- stupid-app.yml
|-- Info.plist
|-- App.entitlements
|-- Resources/
|   `-- AppIcon.png
`-- Sources/
    `-- AcceptanceApp/
        |-- AcceptanceApp.swift
        `-- ContentView.swift
```

Example `stupid-app.yml`:

```yaml
version: 1
product: AcceptanceApp
bundleID: net.example.acceptance-app
deploymentTarget: "17.0"
infoPath: Info.plist
entitlementsPath: App.entitlements
iconPath: Resources/AppIcon.png
# Optional; defaults to `universal` (iPhone + iPad). Use `iphone` for a phone-only
# app that should present the phone layout on iPad and Apple silicon Mac.
# deviceFamily: iphone
capabilities:
  - entitlementKey: aps-environment
    type: PUSH_NOTIFICATIONS
  - entitlementKey: com.apple.security.application-groups
    type: APP_GROUPS
```

`deviceFamily` (`iphone`, `ipad`, or `universal`) selects the `UIDeviceFamily`
written into the synthesized `Info.plist` for the app and every bundled extension;
an iPhone-only app also omits the iPad orientation key. Omitted means `universal`,
which preserves the historical iPhone-and-iPad default.

Initial supported inputs:

- One SwiftPM library product representing the application.
- Swift, Foundation, and SwiftUI source.
- SwiftPM resource bundles.
- Explicit raw resources.
- PNG app icons generated from one square source image.
- Pure Swift dependencies that cross-compile successfully, from the root package or from
  package dependencies (`.package(url:)`, `.package(path:)`). When the manifest declares
  dependencies, the planner runs `swift package show-dependencies --format json` (which
  resolves like `swift build`, honoring and writing the project's `Package.resolved`),
  describes each dependency package at its checkout, and follows product dependencies into
  them for resource bundles, dynamic library products and binary targets. The packer copies
  the project's `Package.resolved` into each synthetic builder package, because SwiftPM
  ignores a path dependency's pins; builds keep `--disable-automatic-resolution`, so they
  use exactly the project's pinned versions. Covered by `PackageDependencyTests` (local
  `file://` git fixtures, two levels, resources, a pin older than the newest tag).
  Verified on the Xcode-present macOS path; the imported-bundle Linux path is not yet
  qualified. Macros and build-tool plugins in dependencies are not validated.
- App Intents and App Shortcuts declared in the app or an extension target. On
  Xcode-present hosts the packer emits the compiler const-values and runs
  `appintentsmetadataprocessor`, packaging `Metadata.appintents` at the bundle root so
  Siri and the Shortcuts app can discover the declarations. Imported-SDK builds emit the
  same const-values and write the metadata themselves (`AppIntentsMetadataWriter`), in the
  format of Xcode 26's processor (`17B100`), for: intents with literal titles and
  descriptions, entity parameters, `openAppWhenRun` and `isDiscoverable`, that return no
  value; `WidgetConfigurationIntent`, `LiveActivityIntent` and `AudioRecordingIntent`;
  entities without `@Property`; plain `EntityQuery` types; and App Shortcuts whose phrases
  have no parameters. The app or an extension that declares an explicit
  `appIntentsMetadata` path keeps its checked-in directory instead.
- Binary targets that are XCFrameworks with an arm64 library for the build's platform,
  local (`.binaryTarget(path:)`) or remote zipped (`.binaryTarget(url:checksum:)`), of
  either kind (every library in one XCFramework must be the same kind):
  - Static libraries (`.a`): SwiftPM links the archive into the executable, so nothing is
    embedded or signed beyond the app binary.
  - Dynamic iOS frameworks: the planner records a `.framework` resource (a remote one is
    resolved after the build from `<scratch>/artifacts/<package>/<target>/`). The packer
    copies the slice's `<Name>.framework` to `App.app/Frameworks/` without `Headers`,
    `PrivateHeaders`, `Modules` and `_CodeSignature`, thins a universal executable to
    arm64 (`MachOThinner`), and requires an `MH_DYLIB`; versioned (macOS-layout)
    frameworks and two binary targets embedding the same framework name fail loudly. The
    app's existing `@executable_path/Frameworks` rpath loads them. Signing signs each
    embedded framework as its own leaf (the bundle's identity and team, no profile, no
    entitlement slots, no main-binary exec-segment flag) and then the app in deep mode, on
    device, release and simulator (ad-hoc) paths alike (`EmbeddedFrameworks`). An app
    extension that links a dynamic framework fails loudly; only the app embeds them so far.
  The planner validates a local XCFramework's `Info.plist` up front. Covered by
  `XCFrameworkTests` (planning, embedding, thinning, plus an Xcode-present end-to-end build
  that links a real static archive) and the embedded-framework signing test in
  `NativeSigningSerializationTests`. Dynamic frameworks were verified on the Xcode-present
  macOS path with the NativeScript runtime (three remote dynamic frameworks): `run
  --simulator` launched and ran the app, and a `release archive` IPA passed `codesign
  --verify --strict --deep`. App Store processing, TestFlight, physical-device install, and
  the imported-bundle Linux path are not yet qualified for dynamic frameworks.
- Other C-family dependencies only after explicit fixture coverage exists.

Inputs that must initially fail loudly:

- Xcode projects and workspaces as build inputs.
- Storyboards and XIB files.
- Asset catalogs requiring `actool` compilation.
- Core Data models requiring `momc`.
- Metal source requiring Apple tooling.
- Arbitrary Xcode build phases.
- Build tool plugins or macros not validated on the host and target pair. Imported-SDK
  builds load `stupid-app-macros` for the SDK's own macOS-only macro plugins
  (SwiftUIMacros, SwiftDataMacros, PreviewsMacros); a macro it does not implement fails by
  name (see the 2026-11-18 implementation notes).
- App Intents declarations the packer can't write without an Xcode toolchain (app enums,
  parameters of other types, returned values, `@available` declarations and others not
  listed above): the build fails and names the declaration, rather than producing a bundle
  the system silently cannot discover. A checked-in `appIntentsMetadata` made on a Mac
  gets past it.
- Other Apple build-tool outputs not handled by automatic generation or the declared
  `appIntentsMetadata` extension path (e.g. unrecognized catalogs that still require
  Apple tooling).
- ExtensionKit products.
- Binary targets that are artifact bundles, XCFrameworks mixing static archives and
  frameworks, XCFrameworks lacking an arm64 slice for the platform, macOS-layout
  (versioned) frameworks, and dynamic frameworks linked by an app extension.
- Loose dynamic libraries (`.dylib`, e.g. SwiftPM dynamic library products) in a bundle to
  be signed: the native signer signs `.framework` bundles only.

## Proposed Command Surface

```text
stupid-app doctor
stupid-app sdk export <host-triple>   (macOS only)
stupid-app sdk import <archive>
stupid-app new <name>
stupid-app build [--configuration debug|release]
stupid-app credentials add
stupid-app signing setup --kind distribution
stupid-app signing setup --kind development
stupid-app devices
stupid-app device pair --usb
stupid-app run --usb [--udid <udid>] [--configuration debug|release]
stupid-app run --network --udid <udid> [--configuration debug|release]
stupid-app release archive
stupid-app release upload [--wait]
stupid-app release new-build
stupid-app release status
```

implemented so far: `new`, `sdk export`, `sdk import`, `build`, `credentials add`,
`signing setup --kind distribution|development`, `devices`, `device list`, `run --usb`,
`device pair --usb`, `run --network`, `run --simulator`, `run --mac`, `simulators`,
`release archive`, `release upload --wait`, `release new-build`, `release bump`,
`release status`, and
`doctor`. A native macOS desktop GUI (`stupid-app gui`) is also implemented. It is
macOS-only: the `gui` subcommand resolves the CLI's real path, launches a standalone
SwiftUI executable (`stupid-app-gui`, target in this package) as a subprocess, and forwards
the CLI binary path via `STUPID_APP_BIN`; the GUI then runs Doctor/Build/Run by re-invoking
its binary at a live-output log pane. The GUI lists runnable devices (simulators, USB,
and network-paired) with a Refresh button; `simulators --json` and `device list --json`
supply the machine-readable data. `release new-build` queries App Store Connect for the most recently uploaded
build number (or takes an explicit `--build-number` base) and suggests the next integer.
`release bump` increments (or sets with `--build-number`) `CFBundleVersion` across the
app's `Info.plist` and every bundled extension's plist in lockstep, so a deep release
carries one shared build number; `--shallow` restricts the bump to the app plist.

The command surface is provisional until the proof gates complete. Keep build, signing, install, launch, upload, and status as separable operations even if convenience commands compose them.

## Recommended Architecture

### CLI And Process Model

The current recommendation is a Swift CLI because the supported host already needs a Swift toolchain and xtool's planner and packer can be extracted with less translation risk. Use Swift Argument Parser or the repository's selected equivalent.

Do not copy xtool's large development command wholesale. Keep these concerns as independent modules:

- Configuration and project schema. (`ProjectCore`)
- SDK import and compatibility checks. (`SDKCore`)
- SwiftPM graph planning. (`BuildCore`)
- Compilation and unsigned bundle assembly. (`BuildCore`)
- App Store Connect authentication and APIs. (`ASCKit`)
- Certificate and provisioning profile management. (`SigningKit` + `ASCKit`)
- Entitlement derivation and validation. (`SigningKit`)
- Native code signer and independent verifier. (`SigningKit`)
- IPA packaging and verification. (`SigningKit`)
- Device listing and native USB installation. (`DeviceKit`, native USB install proven;
  CoreDevice launch integration remains)
- Build Upload and TestFlight processing. (`ASCKit`, transport proven)

### SDK Export And Import

Normal Linux use depends on a pre-exported, checksummed, device-only Swift SDK bundle. Xcode is needed only to prepare this bundle.

Preferred preparation flow on a Mac:

```bash
stupid-app sdk export \
  --xcode /Applications/Xcode.app \
  --host <linux-host-triple> \
  --target arm64-apple-ios \
  --output <output-directory>
```

The Linux CLI then validates and imports it:

```bash
stupid-app sdk import ios-sdk.tar.zst
stupid-app doctor
```

The bundle should contain only what the physical-device target requires:

- The selected iPhoneOS SDK.
- Swift runtime and static runtime resource libraries.
- Clang resource files.
- Required iPhoneOS platform frameworks, private frameworks, and platform libraries.
- Linux-hosted `ld64.lld`, `libtool`, and `dsymutil`.
- Swift SDK `info.json`, `swift-sdk.json`, and `toolset.json`.
- A canonical content checksum manifest.
- Generator version, source Xcode version and build, iPhoneOS SDK version, Swift compiler compatibility, host triple, and target triple metadata.

Import requirements:

- Verify the archive and every declared file before installation.
- Reject absolute paths, path traversal, and escaping symlinks.
- Reject a host triple or architecture mismatch.
- Reject an unsupported host Swift/Xcode SDK pairing.
- Install into a temporary sibling directory and activate with an atomic rename.
- Keep the prior working SDK until the replacement passes a smoke compilation.
- Allow multiple versioned SDKs to coexist.
- Do not distribute Apple SDK payloads in repository releases.

The first compatibility pair should be explicitly pinned after the SDK/build proof succeeds. Xcode 26 and Swift 6.2 are the current research baseline, not yet a validated project guarantee.

### Build And Bundle Assembly

Adapt the design in xtool's `Sources/PackLib`:

1. Ask SwiftPM for machine-readable package description and dependency data: `describe`
   for the root, and when it declares dependencies, `show-dependencies` for the resolved
   graph plus `describe` for each dependency checkout. These reads keep up to 64 MiB of
   output (`Planner.packageJSONOutputBytes`), not the process runner's default 20 KB: a
   package with many targets, such as swift-nio, describes itself in about 60 KB.
2. Select the configured application library product.
3. Create a synthetic executable target that depends on that product.
4. Build it with the imported `arm64-apple-ios` Swift SDK.
5. Assemble an unsigned `.app` with the executable, merged `Info.plist`, SwiftPM resource bundles, supported raw resources, frameworks, and libraries. Resource bundles keep SwiftPM's `<Package>_<Target>.bundle` name at the app (or appex) root, where the generated `Bundle.module` accessor looks for them; a target that declares resources but produced no bundle fails the build.
6. Validate architecture, load commands, deployment target, paths, and bundle metadata.

Correct known xtool weaknesses while extracting this design:

- Use the actual SDK version in linker platform metadata, not the deployment target.
- Record complete compiler and SDK build identifiers.
- Resolve tools through injected configuration rather than hard-coded macOS paths.
- Reject unsupported resources instead of copying them as if compiled.
- Keep generated and persistent release files in separate directories.
- Preserve SwiftPM incremental state across CLI invocations: generated synthetic packages
  live at stable, project-keyed paths in the user cache (outside the root package tree),
  while their scratch directories live under `.build/stupid-app/scratch/`. Generated
  manifests and stubs are rewritten only when their content changes; UUID temporary
  directories are limited to unsigned bundle assembly and are removed afterward. Each
  product scratch records a hash of the current SwiftPM target/source/resource/dependency
  layout (of every package in the graph, plus the project's `Package.resolved` when it has
  dependencies, so a pin change rebuilds cleanly). A changed layout (including added, removed, or renamed source files) invalidates
  only that product scratch before building; unchanged layouts retain the warm cache. A
  legacy scratch without a layout marker is invalidated once rather than trusted.
- Emit the App Store-required build-system Info.plist keys (`DTPlatformName`,
  `DTPlatformVersion`, `DTSDKName`, `DTXcode`, `DTXcodeBuild`, `DTCompiler`) from the
  SDK export manifest, and never emit `BuildMachineOSBuild` on Linux.
- Generate the app icon set natively with `swift-png` (`IconGenerator`), and generate
  a compiled `Assets.car` with the native writer (`AssetCatalogWriter`) so builds
  always embed a real asset catalog.

### Authentication And Apple APIs

Required user inputs:

- App Store Connect team API key ID.
- App Store Connect issuer ID.
- App Store Connect `.p8` private key.
- Apple Developer team ID.
- Paid Apple Developer Program membership.

A team key with App Manager or Admin access is the recommended initial setup. Validate the minimum role empirically and narrow the requirement if possible.

The API key should authorize:

- Bundle ID registration.
- Device registration.
- Development and distribution certificate creation.
- Development and App Store profile creation.
- Build Upload creation and completion.
- Build and TestFlight status queries.

An App Store Connect app record remains a one-time manual prerequisite because the public API does not create app records.

Do not implement Apple ID password login or private authentication as a fallback.

### Certificate And Credential Storage

The CLI should support generating and importing separate identities for development and distribution.

Generated identity flow:

1. Generate an RSA-2048 private key.
2. Generate a CSR.
3. Request the appropriate certificate through App Store Connect.
4. Download and verify the certificate.
5. Verify that the certificate matches the private key.
6. Store the PEM identity in the permission-hardened credential directory.

Storage requirements:

- Credential directories use mode `0700`.
- Secret files use mode `0600`.
- Writes are atomic.
- Secret files are plaintext and protected by owner-only filesystem permissions.
- No credential passphrase or `STUPID_APP_CREDENTIAL_PASSWORD` is used.
- Credential reads fail loudly; they do not fall back to legacy ASC environment
  variables after a store error.
- Secrets never appear in command output, logs, manifests, shell history, repository files, or crash reports.
- The App Store Connect API key and Apple signing identities remain separate credentials.
- Imported profiles and certificate metadata may be cached, but private key material must never be copied into release artifacts.

**Release sessions (explicit security-design change, 2026-11-21).** Signing keys may live
outside the host instead: an approved release session on a signing broker
(`STUPID_APP_RELEASE_SESSION`, the session's base URL including its secret) holds the App
Store Connect key and the distribution private key. The host stores only the
distribution certificate, its ID, the team ID and the App Store profiles (`signing
fetch`, `IdentityManager.storeDistributionCertificate`). This is not an environment
fallback for stored credentials: when the variable is set the session is the only access
path, and no stored key is read. Contract (relative to the session URL):

- `GET info` returns `teamId`, `distributionCertificateId` and `bundleIds`.
- `asc/v1/...` is App Store Connect with the broker's authorization. The CLI sends no
  `Authorization` header there, and `ASCClient` logs request paths only, never the base URL.
- `POST sign` takes `codeDirectory` and `signedAttributes` (base64; the DER SET the
  signature covers) and returns `signature` (base64 RSA PKCS#1 v1.5 SHA-256). The broker
  is expected to check the CodeDirectory's identifier and team and that the attributes
  name exactly its digests.

Only https session URLs are accepted (http for localhost only). `signing fetch` never
creates certificates or profiles; it refuses to replace a different certificate while a
distribution key is stored.

### Provisioning And Entitlements

Requested entitlements come directly from `App.entitlements`. They must never be recovered from a temporary pseudo-signature.

Before signing, validate at least:

- Certificate and private key match.
- Certificate is active, currently valid, and of the correct development or distribution type.
- Profile is active, unexpired, and of the expected type.
- Profile contains the selected certificate.
- Profile application identifier permits the exact bundle ID.
- Team identifiers agree across profile, certificate, and generated entitlements.
- Requested entitlements are authorized by the profile.
- Keychain groups and application groups are profile-authorized when present.
- Development mode produces `get-task-allow=true`.
- Distribution mode produces `get-task-allow=false`.
- App Store profiles have no device list.

The public API can enable several capabilities but cannot associate every concrete resource, including App Group identifiers. Complex capabilities are therefore deferred from the initial application fixture. When added, any required Developer portal web step must be explicit and profile output must be verified afterward.

**Entitlement scope (resolved: profile-gated pass-through):** entitlement derivation is
generalized so supported capabilities are not a hardcoded list. `EntitlementDeriver` passes
every source entitlement through and the selected provisioning profile's authorized set is
the authoritative gate: `get-task-allow`, `application-identifier`, and
`com.apple.developer.team-identifier` are derived, and any entitlement the profile does not
authorize fails loudly with an actionable message. This keeps the supported-capability set
open with no per-capability code. Capability *enablement* on bundle creation is configured
per bundle in `stupid-app.yml` under `capabilities:` (a `capabilities:` list on the app and on
each extension): each entry maps a source entitlement key to the App Store Connect capability
type to enable on that bundle ID, so the enablement set stays open with no code change — the
profile is still the gate, and enablement is per-bundle, not a union across the app and
extensions. A capability whose source entitlement is signed without being declared (or
enabled) fails loudly at the profile-authorization gate, so the config is required rather than
defaulted. App Groups are supported: the `APP_GROUPS` capability is enabled per bundle and the
requested group is reconciled against the profile on max-array-subset
semantics; the one-time Developer Portal association remains a manual prerequisite the
profile-authorization gate enforces. AutoFill Credential Provider is enabled for the app and
its credential-provider extension via the `AUTOFILL_CREDENTIAL_PROVIDER` capability, driving the
`com.apple.developer.authentication-services.autofill-credential-provider` entitlement. Push
Notifications is enabled per bundle via the `aps-environment` -> `PUSH_NOTIFICATIONS` capability,
and `EntitlementDeriver` reconciles `aps-environment` to `development` for development builds and
`production` for distribution/App Store builds regardless of the source value.

**Profile storage and reconciliation (resolved):** provisioning profiles are stored at a
canonical content-addressed path, `profiles/<development|distribution>/<bundle-id>.mobileprovision`,
and located by decoded content (bundle ID + kind) rather than by display name
(`SigningKit.ProfileStore`). `locate` also scans the legacy flat `profiles/*.mobileprovision`
layout and accepts any file whose decoded content matches, so the filename-only collisions and
the manual delete-and-recopy dance are gone. `signing setup --kind development` reconciles the
profile set for the requested `--udid`: it reuses a candidate that already provisions the device,
otherwise it creates a replacement that also provisions every previously provisioned device
(union), validates it locally, stores it, and only then retires the stale remote profiles.
Both kinds also reuse a profile only while it authorizes the bundle's source entitlements by the
same `EntitlementDeriver` gate signing applies: Apple doesn't add a capability enabled later to an
existing profile, so a profile made before it is replaced (named `<base> <n>`), the replacement is
checked and stored, and the stale profile is retired. Candidates are the bundle's profiles named
`<base>` or `<base> <n>`, listed with their `bundleId` relationship (it must be in the sparse
fieldset) and up to 200 per page.
`--profile-name` is a display prefix, not the full name, so app and extension profiles
never collide. `run` resolves the target device and preflights every development profile
(app + extensions) against that UDID, team, bundle, and profile kind before the SwiftPM build
(`SigningKit.ProfilePreflight`), so stale or mismatched profiles fail fast with re-provisioning
instructions instead of after a build.

### Signing Engine

The project-owned native Swift signer is the production signing engine for the supported
shallow-app shape. It owns bundle classification, resource sealing, Mach-O mutation,
CodeDirectory and requirement serialization, XML/DER entitlements, detached RSA-SHA256
CMS, public Apple chain embedding, and independent post-sign verification. It emits no
timestamp and has no external signer fallback.

The private-key operation is a `CMSSigner`: the stored key (`.privateKey(pem:)`) or a
release session's `sign` endpoint, which holds the key. Either way `NativeCMS.sign`
verifies the returned signature against the leaf certificate and fails loudly otherwise,
and `NativeSigner` settles the embedded-signature size with a zero placeholder signature
of the key's length before signing the final CodeDirectory once, so each bundle needs
exactly one signature. A release session is a remote key holder, not an alternative
signer: the CodeDirectory, CMS and verification are this project's.

**Sourcing decision (Gate 1):** provision `rcodesign` per target host as a pinned
**prebuilt release binary**, not a source compile. Upstream publishes statically linked
`musl` binaries per architecture for every release, so no Rust toolchain is required on
any supported host. The pinned source checkout lives in the ignored
`third-party/apple-platform-rs` directory for auditability only. The exact pin,
license (MPL-2.0), per-architecture checksums, and the macOS reproduction build are
recorded in `docs/rcodesign-pin.md`.

Treat it as a signing kernel, not an iOS workflow solution. The project must implement:

- Mobile provisioning profile parsing and validation.
- Profile embedding.
- Final entitlement derivation.
- Per-bundle signing configuration when extensions are introduced.
- IPA construction.
- iOS-specific post-sign validation.

Gate 1 implemented: profile CMS plist extraction (`MobileProvisionParser`), final
entitlement derivation and profile reconciliation (`EntitlementDeriver`), profile
embedding, one-signing-pass distribution signing with timestamps disabled
(`NativeSigner`), and IPA packaging/verification (`IPAPacker`).

Requirements for the proof:

- Disable signing timestamps for iOS distribution signing. Timestamped distribution
  signatures have caused App Store rejection. (Implemented: `--timestamp-url none`.)
- Pin the exact validated binary or source revision and its checksum. (Recorded in
  `docs/rcodesign-pin.md`.)
- Compare signature structure against known-good Xcode-produced artifacts.
- Run independent CMS, CodeDirectory, entitlement, and resource-seal checks.
- Use completed App Store Connect processing and TestFlight installation as the final
  authority.

Gate 1 used the project's own Mach-O/signature inspection plus macOS
`codesign --verify --strict` as independent checks. App Store processing and TestFlight
installation are the Gate 2 proof.

Do not add a Zupersign fallback. Fail loudly if the validated signer is unavailable or
its output fails verification.

### Signing Pipelines

Development:

```text
SwiftPM build
-> unsigned app assembly
-> device registration
-> Apple Development certificate and profile selection
-> requested entitlement and profile reconciliation
-> embedded.mobileprovision
-> one real signing pass
-> verification
-> IPA
-> wireless install and launch
```

Distribution:

```text
SwiftPM release build
-> unsigned app assembly
-> Apple Distribution certificate and App Store profile selection
-> distribution entitlement and profile reconciliation
-> embedded.mobileprovision
-> one real signing pass with timestamps disabled
-> verification
-> Payload/App.app IPA
-> immutable release manifest
-> Build Upload API
-> processing and TestFlight status polling
```

Neither pipeline may include an ad-hoc or pseudo-signing pass.

### Device Pairing And Wireless Deployment

Initial direction:

- Use `usbmuxd` and libimobiledevice-compatible tooling for initial USB trust and pairing.
- Store pairing records as credentials.
- The transport is fully native in `DeviceKit`; `pymobiledevice3` is no longer a
  runtime dependency and is consulted only as a reference. The native usbmux plist
  client owns USB auto-discovery, pair-record access, `Connect`, fresh lockdown
  pairing, lockdown session TLS, wireless enablement, service startup, AFC staging,
  installation proxy, and exact installed-bundle verification. The native
  OpenSSL 3 TLS-PSK/`CDTunnel` connection is also implemented independently in
  `DeviceKit`; native runners own launch and network orchestration.
- Diagnostic features (crash/`.ips` reports, live syslog/consle, installed-build
  lookup, app-container file copy) are built on the same native lockdown services
  that the install/launch path already uses, so they behave identically on macOS and
  Linux. No host tool (`devicectl`/Xcode) is required; `devicectl` is only an optional
  macOS accelerator. An indexed `lldb` attach is best-effort on Linux rather than a
  first-class parity target.
- Include timeout, cancellation, and process cleanup inside the CLI rather than requiring operator scripts.
- Do not require LLDB attachment for a successful run.
- Make the deployment transport replaceable so a future Raspberry Pi or LAN agent can receive a development-signed IPA from the WSL or another Linux build host.
- Keep a native in-process USB transport as deferred, non-blocking work. It is not a
  prerequisite for Gate 4 or Gate 5 while the qualified external transport remains the
  supported path.

DeviceKit owns the device protocols. Initial device pairing runs over USB;
wireless deployment reads its saved pairing record and discovers the phone on the
host's network. The external `usbmuxd` daemon supports USB operations.

The WSL proof host uses mirrored networking on the phone's LAN. USB pass-through,
initial pairing, development installation, and launch have been physically
validated there. Current wireless qualification is described below.

### Userspace Wireless Transport (promoted in 0.0.20)

`run --network --udid <udid>` is the daily wireless deployment command on macOS
and Linux. The GUI's wireless Run uses this command. A separate
`userspace-tunnel-spike` executable supports deeper transfer and repeat checks.

Native Pair-Verify establishes the TLS-PSK/CDTunnel session. The pinned lwIP 2.2.1
stack handles IPv6/TCP on a joined worker, and the RSD socket factory connects the
advertised service ports. Pair the phone once, then keep it unlocked on the
host's network during deployment.

macOS ordinary-user, unplugged RSD/AFC, physical 12 MiB AFC round-trip, and an
extension-bearing development IPA install/verification/launch have passed. The
current Mac uses Swift 6.4; this does not qualify the minimum supported macOS host.
The experiment permits one active stack per process and at most 16 concurrent
streams, with serialized dial setup and joined workers. It is the default
wireless install transport as of 0.0.20. The repeated-install second-RSD reset was traced to a stale thread-local
OpenSSL error retained after relay cancellation and consumed when Dispatch reused
that worker. CoreDevice TLS now clears the error queue immediately before each
handshake, read, and write. A deterministic same-thread regression failed before
and passes after this fix on both hosts. Three consecutive macOS runs now pass,
each including the 12 MiB AFC byte comparison, extension-bearing IPA installation,
bundle verification, remote staging cleanup, launch, and joined-worker teardown.
The macOS full suite passes 317 tests. Automated checks cover transport selection
and preserve the separate USB workflow. The published macOS 0.0.20 binary
subsequently passed three consecutive ordinary-user wireless install/verification/
staging-cleanup/launch runs using the existing signed IPA via its `coredevice-helper
run-network` entrypoint, which invokes the same `NativeNetworkRunner` as `run
--network`. USB inventory before and after reported zero devices
with no error. The normal build-and-run attempt stopped before transport: Swift
6.4 rejects the test app's non-Sendable JavaScriptCore callback result. Build
failures now report both streams (`ProcessRunner.Result.failureOutput`, and
`Packer.swiftBuildFailure` without progress lines), so compiler errors on stdout
are no longer masked by a stderr warning. Full build-sign-install-launch qualification
for that app remains pending its source fix. See
`docs/userspace-tunnel-spike.md` for reproducible commands, precise proof scope,
limits, and ordered promotion gates.

Linux validation revealed that a macOS-only GUI executable with empty compiled
sources fails to link. The package now excludes that target on other hosts rather
than attempting to link an empty binary. Swift 6.2.4 also rejected the existing
substring-concatenation expression in `ReleaseBumper`; replacing its matched
range directly preserves the same plist bytes and compiles on both toolchains.
The CLI and transport targets remain available on Linux. The full Linux suite
passed all 309 tests after CLI promotion as an ordinary user with effective capabilities zero.
Linux physical follow-up uses an explicitly authorized temporary mapped pairing.
Copying a legacy key alone failed Pair-Verify because the client derives its
identity from the new hostname. The spike now accepts `--pairing-host-id` to sign
with the explicitly supplied original host identity, with a cryptographic test
on both hosts. The existing persisted credential format and production defaults
are unchanged; persisting the original identity alongside its key remains a
portable-credential follow-up. With the correct original identity, Linux passed three consecutive
ordinary-user wireless runs, each including a 12 MiB AFC byte-verified round trip,
extension-bearing IPA install, bundle verification, staging cleanup, launch, and
joined-worker teardown. Independent cleanup verification confirmed zero attached
USB devices and deletion of all temporary proof credentials. The fixed macOS
three-run proof also confirmed zero USB-attached devices with no discovery error.
Repeated-install parity is established for this workload; minimum macOS/toolchain,
larger-IPA, lock/network-loss, and failure-cleanup qualification remain open.

### App Store Connect Upload

Use the public Build Upload resources instead of `altool` (implemented in `ASCKit`):

1. Create a build upload for the app, platform, marketing version, and build number.
2. Create the IPA build-upload file.
3. Execute every returned upload operation with the exact URL, method, headers, byte range, and checksum requirements.
4. Mark the file uploaded with source checksums.
5. Poll the build upload until complete or failed.
6. Resolve the exact resulting build by app, marketing version, and build number.
7. Poll build processing and beta details until the selected readiness state is reached.

`BuildUploader` in `Sources/ASCKit/BuildUploader.swift` orchestrates the full flow:
create Build Upload, reserve the file, execute `DeliveryFileUploadOperation`s, commit
with source checksums, poll to a terminal upload state, resolve the exact build by
app + marketing version + build number, and poll processing plus `buildBetaDetail` to
internal TestFlight readiness. Checksum verification and beta-readiness state
transitions are pure functions with unit tests. Delivery uploads run through
`ASCClient.rawRequest` so presigned URLs that carry their capability are never logged.

Do not identify builds using a generic "latest" query when an upload-specific identifier is available.

The release manifest (`Sources/ASCKit/ReleaseManifest.swift`) is public-safe and
written by `stupid-app release upload` to `.release/release-manifest.json`. It
contains:

- Bundle ID.
- Marketing version.
- Build number.
- IPA path relative to the project where possible.
- IPA SHA-256.
- Build Upload resource ID.
- App Store Connect build resource ID.
- Upload and processing state.
- Tool, signer, SDK, and compiler versions.

It must not contain API credentials, private keys, profile content, personal contact data, or certificate private material.

## Hosting Baseline

### Active WSL Test Host

The active Gate 0 environment is a dedicated WSL distribution named `iosdev-ubuntu`. It does not modify or depend on the machine's pre-existing Ubuntu or Docker WSL distributions.

Validated baseline:

- WSL 2 version 2.7.11.0.
- WSL kernel 6.18.33.2.
- Ubuntu 24.04.4 LTS.
- x86_64 host triple.
- Swift 6.2.4 installed with Swiftly 1.1.2.
- Swiftly archive verified with the swift.org PGP key set before installation.
- Swift toolchain signature verification completed during installation.
- Approximately 31 GB RAM and 8 GB swap exposed to WSL.
- Mirrored WSL networking enabled through the Windows `.wslconfig`.
- Approximately 955 GB free in the new sparse WSL filesystem at creation time.
- Native build prerequisites installed, including Clang, CMake, Ninja, Git, Curl, OpenSSL development files, ICU development files, XML, SQLite, Python 3, ZIP tools, and standard build-essential packages.

Useful commands from Windows:

```powershell
wsl.exe --distribution iosdev-ubuntu --user iosdev
wsl.exe --distribution iosdev-ubuntu --user iosdev --exec bash -lc ". ~/.local/share/swiftly/env.sh && swift --version"
wsl.exe --terminate iosdev-ubuntu
```

The prepared reusable image is stored outside the repository:

```text
C:\WSL\images\iosdev-ubuntu-base-20260816.tar.gz
SHA-256: 5EB146BDF52F27C22881C5F61D544836571F02EB1A0E001534CAE27E69428ED8
Compressed size: approximately 2 GB
```

Example isolated restore:

```powershell
wsl.exe --import iosdev-ubuntu-clone C:\WSL\iosdev-ubuntu-clone C:\WSL\images\iosdev-ubuntu-base-20260816.tar.gz --version 2
wsl.exe --manage iosdev-ubuntu-clone --set-default-user iosdev
```

The image contains no project signing credentials or Apple SDK payload. Re-export and update the checksum after intentionally changing the base image.

Current WSL limitations and follow-up:

- `usbipd-win` is installed; a physical iPhone was passed through to WSL and its
  existing pairing record validated successfully.
- USB installation and launch are proven. Stock `usbmuxd` 1.1.1 uses a 49,152-byte
  transfer unit whose ZLP boundaries are lost through WSL USBIP, causing the device to
  reject coalesced frames. A qualified 1.1.1 build with `USB_MTU=16383` forces a short
  packet boundary and completed installation. This patch is not yet provisioned by the
  CLI and its GPL-3.0 distribution implications must be handled explicitly.
- Mirrored networking is configured; iPhone mDNS discovery and remote pairing,
  network installation, launch, and three-run cleanup are verified.
- The iOS Swift SDK has been exported and imported under the `stupid-app-ios` artifact
  ID from Xcode 26.3 (build 17C529) with iPhoneOS SDK 26.2 and toolchain Swift 6.2.4;
  the legacy `ios-dev` registration was removed and a minimal SwiftUI app builds and
  links for `arm64-apple-ios` with the real `26.2` SDK version in `LC_BUILD_VERSION`.
- The host Swift compiler is proven for both native Linux compilation and iOS cross-compilation.
- WSL is x86_64, so the SDK bundle must include x86_64 Linux Darwin tools and declare only the actual host triple.
- The WSL host requires the `zstd` package as a build prerequisite for `tar --zstd` archives.

Operational controls:

- Keep signing credentials in the `0700` credential directory as owner-only `0600`
  files and outside project directories.
- Treat WSL exports, virtual disks, Windows backups, and snapshots as secret-bearing once credentials are added.
- Do not place Apple SDK exports in this repository or reusable public images.
- Keep sufficient free space for multiple SDKs, Swift module caches, dependency checkouts, and release artifacts.
- Keep the existing Ubuntu and Docker distributions unchanged; run project experiments only in `iosdev-ubuntu` or a clone of its base image.

A VPS remains an optional later host for unattended build and release work. If introduced, start with at least 4 vCPUs, 8 GB RAM, and 80 GB SSD, and validate a separate host-triple SDK bundle.

## Implementation Reference Index

This section is intended to save implementation engineers from repeating the initial repository survey. Read the referenced source before adapting it; do not treat line references as a substitute for understanding the complete symbol and its dependencies.

### Reference Snapshot

The line ranges below were verified against these local snapshots:

- xtool commit `ee31b666bb1dc324c26183b92d11bab96d0af355` at `~/environments/external/xtool`.
- App Store Connect OpenAPI specification commit `7ca338b02ceba330ba3dbe40b350f6ef1459da5c` at `~/environments/external/App-Store-Connect-OpenAPI-Spec`.
- `pymobiledevice3` revision `8.2.1` (readable reference only) at `~/environments/external/pymobiledevice3`.

The native transport in `DeviceKit` is the source of truth for device protocol behavior;
`pymobiledevice3` is consulted only when a wire behavior is otherwise ambiguous. No product
command depends on Python at runtime. `apple-platform-rs` is not currently checked out
locally; fetch a pinned revision into an ignored `third-party/` directory as needed and
record its revision and license obligations.

When external source moves, prefer the named type or function over the recorded line range and update this index after validating the new revision.

### Gate-To-Source Map

| Gate | Read first | Expected implementation output |
| --- | --- | --- |
| Gate 0: SDK and compiler | `SDKBuilder.swift`, `SDKCommand.swift`, `PackLib/BuildSettings.swift`, `PackLib/Packer.swift` | Versioned SDK export manifest, safe importer, smoke-build harness |
| Gate 1: distribution signing | `ASCKey.swift`, certificate/profile operations, release script certificate/profile functions, `apple-codesign` source | Distribution identity/profile manager, entitlement reconciliation, signed IPA |
| Gate 2: Build Upload | OpenAPI `buildUploads` schemas, release script build-number/polling/manifest functions | Direct upload client, exact-build resolver, release manifest |
| Gate 3: development signing | xtool device/certificate/profile provisioning operations | Development identity/profile flow and USB-installable IPA |
| Gate 4: wireless transport | native `DeviceKit` CoreDevice tunnel, remote pairing, SRP, mDNS, install, launch | Pair, discover, tunnel, install, launch with bounded cleanup |
| Gate 5: product CLI | `XTool.swift`, `NewCommand.swift`, `PackSchema.swift`, process helpers | Stable command surface, typed config, diagnostics, tests and docs |

### xtool Package Boundaries And Dependencies

Start with `~/environments/external/xtool/Package.swift`:

- Lines 22-52 declare external dependencies. Candidate reusable Swift packages include Argument Parser, Swift System, Swift HTTP Types, Swift Certificates, Swift Crypto, Swift OpenAPI Runtime, Swift OpenAPI URLSession, Swift NIO, Async HTTP Client, Swift Dependencies, Concurrency Extras, Version, and Yams.
- Lines 23-25 declare `xtool-core`, `SwiftyMobileDevice`, and `zsign`. Do not inherit these automatically. In particular, do not bring the Zupersign signing path into the new package.
- Lines 64-99 show XKit's dependency concentration. This is a warning against importing XKit wholesale: it combines public APIs, private Apple authentication, native device libraries, signing, OpenSSL shims, and Linux anisette support.
- Lines 135-147 define `DeveloperAPI` and `XKit`; lines 169-180 define `XToolSupport` and `PackLib`. Extract narrow source into new targets rather than making the new CLI depend on the entire xtool package.
- Lines 175-180 show that `PackLib` itself has a small portable core: `XUtils`, Yams, and a macOS-only XcodeGen dependency. Omit XcodeGen from the new package.

xtool is MIT licensed. If source is copied or substantially adapted, preserve the relevant notice from `~/environments/external/xtool/LICENSE.md` and record provenance in implementation notes and repository notices.

### CLI Registration And Cancellation

| Reference | Adapt | Avoid or correct |
| --- | --- | --- |
| `Sources/XToolSupport/XTool.swift:26-59` | Argument Parser command registration and grouped command organization | Do not mirror commands that expose private Developer Services authentication |
| `Sources/XToolSupport/XTool.swift:66-130` | `cancellableMain` signal handling that maps `SIGINT` and `SIGTERM` to Swift task cancellation | Ensure child processes also receive bounded termination and cannot survive cancellation |
| `Sources/PackLib/Process+Helpers.swift:3-63` | `Process.runUntilExit(onCancel:)`, exit-status handling, and explicit interrupt/terminate policy | Add timeout support, bounded stdout/stderr capture, escalation from interrupt to terminate/kill, and process-group cleanup |
| `Sources/PackLib/ToolRegistry.swift:15-59` | PATH-based tool lookup as a replaceable abstraction | Its shell lookup warns about quote injection; accept only fixed validated tool names or avoid shell evaluation |

Keep command implementations thin. The new CLI should call independently testable SDK, planner, build, signing, device, and upload operations rather than grow a replacement for xtool's approximately 1,700-line `DevCommand.swift`.

### SDK Export And Linux Import

Primary source: `~/environments/external/xtool/Sources/XToolSupport/SDKBuilder.swift`.

| Symbol or range | Useful behavior | Required change |
| --- | --- | --- |
| `SDKBuilder.Input`, lines 16-62 | Validates an extracted `Xcode.app` through `Contents/Developer` | Keep the `.app` path; do not make Linux XIP extraction part of the supported flow |
| XIP branches, lines 41-59 and 368-439 | Documents the former XIP path and its hardlink/extraction concerns | The dependency is disabled in this checkout. Do not restore it for normal Linux setup |
| `buildSDK()`, lines 69-185 | Creates a Swift SDK artifact bundle and writes `info.json`, `toolset.json`, and `swift-sdk.json` | Replace hard-coded `develop`/`0.0.1`, include one actual host triple, include only `arm64-apple-ios`, and record full Xcode/SDK/Swift metadata |
| SDK discovery, lines 89-115 | Finds platform SDK directories and creates relative SDK paths | Sort and require exactly one supported numeric SDK rather than choosing the first directory returned by the filesystem |
| `toolset.json`, lines 145-163 | Configures `ld64.lld`, cross-import overlays, and LLD | Also configure and validate `libtool` and `dsymutil` when required by the tested toolchain |
| `installToolset`, lines 187-233 | Selects x86_64 or aarch64 Linux Darwin tools and streams a tar archive | Pin source revision and SHA-256; verify before extraction; never pipe unverified bytes directly into `tar` |
| `installDeveloper`, lines 236-366 | Traverses Xcode and copies only selected files | Preserve symlinks deliberately, reject escaping links, normalize metadata, and make the selection device-only |
| `SDKEntry.wanted`, lines 441-526 | Compact allow-list tree for Swift/Clang resources and platform contents | Remove MacOSX and iPhoneSimulator entries; audit the TODO about over-including dylibs |

Related import source: `~/environments/external/xtool/Sources/XToolSupport/SDKCommand.swift`.

- `DarwinSDK`, lines 126-201, models installed SDK state.
- `DarwinSDK.install(from:)`, lines 142-155, delegates registration to `swift sdk install`. Keep this boundary because SwiftPM owns the SDK installation layout.
- `DarwinSDK.current()`, lines 157-192, parses `swift sdk configure ... --show-configuration`. Treat this as a compatibility probe, not a robust source of installation metadata.
- `isUpToDate()`, lines 194-196, currently always returns true. Replace it with manifest and toolchain compatibility checks.
- `InstallSDKOperation`, lines 239-265, provides a small orchestration reference for building and registering an SDK.

The exporter should read version information from Xcode's own metadata and SDK settings rather than inferring it from directory names alone. The importer must validate archive paths before extraction, verify every manifest digest, install to a temporary sibling directory, smoke compile, and atomically activate only on success.

### Project Generation And Configuration

Primary sources:

- `Sources/XToolSupport/NewCommand.swift:31-66` validates SwiftPM-compatible project names and derives a module name.
- `NewCommand.swift:68-168` writes a minimal package, config, SourceKit-LSP config, and SwiftUI app. Reuse the small template concept, not the implicit call to xtool setup at lines 25-29.
- `NewCommand.swift:70-96` demonstrates the one-library-product package shape required by the packer.
- `NewCommand.swift:123-131` configures SourceKit-LSP with the `arm64-apple-ios` Swift SDK.
- `NewCommand.swift:134-167` is a suitable minimal code-based SwiftUI fixture.
- `Sources/PackLib/PackSchema.swift:5-35` defines xtool's YAML schema fields.
- `PackSchema.swift:56-78` validates schema version, bundle-ID source, and PNG icon extension.
- `PackSchema.swift:86-90` decodes YAML with Yams.

The new schema should use an exact required bundle ID instead of xtool's optional `orgID` derivation. Validate all source paths relative to the project root, reject path escape, and reject unsupported resource extensions before invoking SwiftPM. Do not inherit extension fields until app extensions enter supported scope.

### SwiftPM Graph Planner

Primary source: `~/environments/external/xtool/Sources/PackLib/Planner.swift`.

| Symbol or range | Adapt | Caveat |
| --- | --- | --- |
| `buildGraph()`, lines 26-72 | Concurrently describes the root and dependency packages and constructs product ownership lookup | Product names are used as global keys; add ambiguity handling if dependencies expose duplicate names |
| `createPlan()`, lines 74-116 | Converts schema and graph information into application and extension plans | Version 1 should build only the application branch and reject extension configuration |
| Resource traversal, lines 130-162 | Walks target/product dependencies and records SwiftPM bundles, binary targets, dynamic libraries, and declared root resources | Add cycle-safe package-qualified target identity; the current visited set uses only target name |
| Info.plist synthesis, lines 164-205 | Derives deployment target, creates baseline bundle keys, and overlays a source plist | Replace the iOS 13 fallback at line 24 with the project's validated minimum; validate version and release-required metadata explicitly |
| `dumpDependencies()`, lines 220-236 | Uses `swift package show-dependencies --format json -o` to avoid noisy stdout | Preserve this workaround and test it against the pinned SwiftPM version |
| `dumpPackage()`, lines 238-247 | Uses `swift package describe --type json` and skips leading non-JSON output | Keep the recovery only for known SwiftPM noise; report malformed output with the command and bounded stderr |
| `selectLibrary`, lines 262-293 | Fails on zero, ambiguous, or mismatched app products | Retain this fail-loud behavior |
| `Plan`, lines 296 onward | Separates planning data from bundle construction | Simplify to one application in version 1 while keeping types extensible for future nested bundles |

Tests should include packages with one library, multiple libraries, a dynamic dependency, a binary XCFramework, SwiftPM resources, duplicate target names across packages, unsupported plugins, and paths containing spaces.

### Build Invocation And Unsigned Bundle Assembly

Primary sources:

- `Sources/PackLib/BuildSettings.swift:16-33` captures configuration, triple, package path, and `--swift-sdk` selection.
- `BuildSettings.swift:52-87` builds SwiftPM process invocations, locates `swift`, strips inherited `SDKROOT`, and adds package/configuration arguments.
- `Sources/PackLib/Packer.swift:13-86` creates a synthetic package whose executable target depends on the app library product. This is the central cross-platform packaging technique.
- `Packer.swift:64-68` adds an empty C source so SwiftPM emits the wrapper executable target.
- `Packer.swift:70-85` builds the synthetic package with a shared scratch path and disabled automatic resolution.
- `Packer.swift:88-126` builds into a temporary app directory and persists the assembled bundle.
- `Packer.swift:144-227` copies SwiftPM resource bundles, dynamic frameworks, dylibs, raw resources, the executable, icon, and generated `Info.plist`.
- `Packer.swift:175-190` distinguishes static archive frameworks from dynamic frameworks before embedding.
- `Packer.swift:205-226` adds physical-device metadata such as ARM64 capability and `CFBundleSupportedPlatforms`.
- `Packer.swift:230-263` emits `-platform_version` and runtime search paths.

Correct these issues during extraction:

- `Packer.activeSDKVersion()`, lines 128-142, returns the deployment target as the SDK version on non-macOS. Pass the actual SDK version from the imported manifest.
- Output is hard-coded under `xtool/` at lines 14-15 and 122-124. Define separate ephemeral build, credential, and persistent release roots.
- The packer copies declared root paths without classifying unsupported Apple resource formats. The new planner must reject these first.
- Build process output is redirected without a bounded diagnostic model. Capture a concise public-safe error plus a private diagnostic path.
- Preserve executable modes and symlinks and test both explicitly.

Do not adapt `Sources/PackLib/XcodePacker.swift`; it generates Xcode projects and is outside the non-macOS runtime architecture.

### App Store Connect JWT And HTTP Client

Primary public-auth source: `~/environments/external/xtool/Sources/XKit/DeveloperServices/OpenAPI/ASCKey.swift`.

- `ASCKey`, lines 4-14, is the minimal key ID, issuer ID, and PEM model.
- `ASCJWTGenerator`, lines 16-91, generates ES256 JWTs, uses a 15-minute TTL, renews with a two-minute tolerance, and emits the required raw P-256 signature representation.
- `ASCJWTGenerator.generate()`, lines 69-90, is a strong direct adaptation candidate after moving PEM storage behind the permission-hardened credential store.
- `Data.base64URLEncodedString()`, lines 93-100, implements unpadded base64url.

Cross-check against `~/.config/opencode/skills/appstore-release/scripts/release.sh:151-180`, whose `jwt()` helper independently demonstrates the required `aud=appstoreconnect-v1` payload and raw 64-byte `r || s` signature.

Use only the App Store Connect branch in `Sources/XKit/DeveloperServices/OpenAPI/DeveloperServices+OpenAPI.swift`. The password/Xcode-auth branches and `Sources/XKit/GrandSlam/` rely on private Apple protocols and are prohibited. Generate or hand-write only the API operations needed by this project and make HTTP status/error decoding explicit.

`Sources/XKit/DeveloperServices/OpenAPI/LoggingMiddleware.swift` is a warning rather than a ready logging layer: it can log complete API bodies. The new client must redact authorization headers, JWTs, `.p8` material, certificate content, profiles, upload URLs containing credentials, and personal identifiers.

### Key, Certificate, And Identity Management

| Reference | Adapt | Correct or replace |
| --- | --- | --- |
| `Sources/XKit/Model/Keypair.swift:31-61` | RSA-2048 generation and CSR construction using Swift Crypto and Swift Certificates | Replace hard-coded CSR subject values; verify whether the SHA-1 CSR signature at line 58 remains necessary or accepted before copying it |
| `Sources/XKit/Model/Certificate.swift:14-78` | DER certificate parsing, common-name/team extraction, serial normalization, validity comparison, and DER serialization | Add key-match, extended-key-usage, issuer-chain, certificate-type, and current-validity checks |
| `DeveloperServices/Certificates/DeveloperServicesFetchCertificateOperation.swift:60-82` | Generate key/CSR, create certificate through the public API, decode returned DER | It hard-codes `.development` at line 70; make certificate purpose explicit |
| `DeveloperServicesFetchCertificateOperation.swift:109-185` | Shows PKCS#12 reuse and server certificate matching concepts | The entire load path is guarded by Security.framework and returns nil on Linux. Replace it with portable PEM handling in the permission-hardened store |
| `DeveloperServicesFetchCertificateOperation.swift:230-264` | Detect missing or expired remote certificate state | Do not automatically revoke unrelated team certificates; select by stored certificate ID and fingerprint and require explicit destructive confirmation |
| `appstore-release/scripts/release.sh:649-707` | Distribution RSA key/CSR, `DISTRIBUTION` certificate creation, API response checks, and reuse intent | Replace macOS Keychain operations with the Linux permission-hardened credential store |
| `release.sh:423-459` | Match local identity fingerprint to an active App Store Connect certificate and verify profile certificate membership | Replace `security` CMS decoding with the project's portable profile/CMS parser |

`Sources/XKit/Utilities/KeyValueStorage.swift` provides a useful protocol boundary but not a secure Linux implementation. Its directory store does not enforce this project's mode and atomic-write requirements; its Keychain store is macOS-only.

### Bundle IDs, Capabilities, Profiles, And Entitlements

Development provisioning references:

- `DeveloperServices/DeveloperServicesProvisioningOperation.swift:40-59` sequences device registration, certificate selection, App ID/profile creation, and result assembly.
- `DeveloperServices/Devices/DeveloperServicesAddDeviceOperation.swift:10-35` registers a device and treats an existing-device conflict as recoverable.
- `DeveloperServices/App IDs/DeveloperServicesAddAppOperation.swift:41-154` gets or creates the exact bundle-ID resource and reconciles capabilities.
- `DeveloperServicesAddAppOperation.swift:159-233` reads bundle metadata, derives entitlements, creates the profile, and returns per-bundle provisioning information.
- `DeveloperServices/Profiles/DeveloperServicesFetchProfileOperation.swift:30-107` finds the exact bundle-ID resource, finds the certificate, attaches iOS devices, creates an `IOS_APP_DEVELOPMENT` profile, and decodes profile content.

Do not copy these behaviors:

- `DeveloperServicesAddAppOperation.swift:172-189` extracts requested entitlements by analyzing an already signed executable. Pass the source entitlement model into provisioning instead.
- `DeveloperServicesAddAppOperation.swift:197-204` always forces `get-task-allow=true`; distribution must force false.
- `DeveloperServicesFetchProfileOperation.swift:72-95` attaches every registered iOS-capable device. Version 1 should include only the selected development device; App Store profiles include no devices.
- `DeveloperServicesFetchProfileOperation.swift:52-61` may delete an existing profile before proving a replacement. Use the probe-first replacement pattern from the release script.
- `Sources/XKit/Utilities/ProvisioningIdentifiers.swift:15-27` adds the `XTL-*` prefix. Do not use any part that rewrites bundle identifiers.

Distribution profile references in `~/.config/opencode/skills/appstore-release/scripts/release.sh`:

- `register_bundle()`, lines 629-647, performs exact matching after the API's substring/prefix-like filter behavior.
- `ensure_app_groups_capability()`, lines 614-627, enables the capability but cannot associate concrete group identifiers.
- `create_profile_id()`, lines 709-719, creates `IOS_APP_STORE` profiles tied to one bundle-ID resource and certificate.
- `download_profile()`, lines 721-724, decodes `profileContent`.
- `profile()`, lines 731-801, exact-matches profile names, removes inactive profiles, validates a temporary replacement before deleting a usable profile, and handles one profile per bundle ID.
- `verify_profile_certificate()`, lines 445-459, and `verify_profile_app_groups()`, lines 462-476, demonstrate two required validation checks.

Profile parsing references:

- `Sources/XKit/Model/Mobileprovision.swift:12-73` wraps profile data and extracts a plist through native C helpers. Use its model shape only; the new project needs a portable CMS decoder and independent signature validation.
- `Sources/XKit/Model/Entitlements/` contains typed models for application identifier, team identifier, keychain groups, app groups, `get-task-allow`, push environment, and related capability mappings.
- `DeveloperServices/App IDs/Entitlements/DeveloperServicesCapability.swift` maps entitlement requests to App Store Connect capability types. Limit version 1 to a proven subset and fail on unknown requested entitlements.

Build one validation operation that enforces the full checklist in this handover before any signer is invoked. Do not spread profile authorization checks across API, packaging, and signing code paths.

### Pseudo-Signing Code To Exclude

The exact xtool pseudo-signing dependency chain is:

1. `Sources/XToolSupport/DevCommand.swift:80-102` loads source entitlements and invokes the signer with `.adhoc`, printing `Pseudo-signing...`.
2. `Sources/XKit/DeveloperServices/App IDs/DeveloperServicesAddAppOperation.swift:172-189` later calls `signer.analyze(executable:)` to recover those entitlements.
3. `Sources/XKit/Signer/AutoSigner.swift:45-97` provisions, rewrites bundle IDs, embeds profiles, and invokes the real signer.
4. `Sources/XKit/Signer/SignerImpl.swift:94-111` represents ad-hoc signing with zero-length certificate/key input.

The replacement is explicit data flow:

```text
source entitlement plist
-> typed requested-entitlement model
-> capability/profile reconciliation
-> final entitlement model
-> one real signing operation
```

Also exclude the current Zupersign adapter:

- `SignerImpl.swift:149-163` deliberately filters the entitlement map to the root app due to an acknowledged signer limitation.
- The checked-out dependency bridge at `.build/checkouts/zsign/Sources/Zupersign/signer.cpp:22-80` ignores per-path mappings and applies one entitlement payload broadly.
- `Package.swift:25` and lines 71-72 connect the zsign and `SignerSupport` dependencies.

Do not preserve Zupersign as a compatibility fallback. A missing or failed validated signing kernel is a fatal, actionable error.

### `apple-codesign` And `rcodesign`

Primary upstream references:

- Repository: <https://github.com/indygreg/apple-platform-rs>
- Crate source: <https://github.com/indygreg/apple-platform-rs/tree/main/apple-codesign>
- Rust API documentation: <https://docs.rs/apple-codesign/latest/apple_codesign/>
- End-user documentation: <https://gregoryszorc.com/docs/apple-codesign/main/>
- Known quirks: <https://gregoryszorc.com/docs/apple-codesign/main/apple_codesign_quirks.html>
- IPA support tracking: <https://github.com/indygreg/apple-platform-rs/issues/30>
- Distribution timestamp rejection context: <https://github.com/indygreg/apple-platform-rs/issues/56>

Source areas to inspect after pinning a revision:

- `apple-codesign/src/bundle_signing.rs` for nested bundle discovery, scoped settings, signing order, and resource sealing.
- `apple-codesign/src/code_resources.rs` for `CodeResources` rule generation and nested-code seals.
- `apple-codesign/src/macho_signing.rs` and `macho_universal.rs` for signature allocation and thin/fat Mach-O handling.
- `apple-codesign/src/embedded_signature_builder.rs` for CodeDirectory, special slots, CMS, and signature sizing.
- `apple-codesign/src/entitlements.rs` and `plist_der.rs` for XML and DER entitlement slots.
- `apple-codesign/src/cryptography.rs` and `apple_certificates.rs` for CMS and Apple certificate-chain handling.
- `apple-codesign/src/verify.rs` for available checks and explicit verification gaps.
- `apple-codesign/src/cli/config.rs` for scoped signing settings and timestamp control.

The project must supply all iOS-specific policy around this kernel: provisioning-profile parsing and embedding, entitlement authorization, per-bundle profile selection, IPA layout, distribution timestamp disabling, and post-sign validation. `rcodesign verify` is not equivalent to Apple's execution or App Store validation policy.

Before adopting a revision:

1. Record source commit, crate version, license, binary checksum, Rust toolchain, and enabled features.
2. Sign the minimal app and inspect every signature slot.
3. Compare against a known-good Xcode distribution artifact.
4. Verify on macOS with `codesign --verify --strict` during qualification.
5. Upload the exact artifact and wait for completed App Store processing.
6. Install it through TestFlight.

### IPA Packaging And Release Manifest

xtool's IPA output is only a layout reference:

- `Sources/XToolSupport/DevCommand.swift:142-171` places the built app under `Payload` and invokes a ZIP compressor.
- `Sources/XToolSupport/ProcessZIPCompressor.swift:9-30` wraps system `zip` and `unzip` tools.
- `Sources/XKit/Utilities/ZIPCompressor.swift` defines the injectable compression boundary.

The new packer must additionally preserve executable modes and symlinks, reject paths outside `Payload`, generate deterministic file ordering and normalized metadata where compatible, and verify the final ZIP by re-reading it. The distribution profile must already be embedded and all nested code must already be signed before ZIP creation.

Use `~/.config/opencode/skills/appstore-release/scripts/release.sh:1061-1081` as the initial manifest field reference. Its `write_release_manifest()` records the IPA checksum and resolved App Store Connect build. Improve it by using relative artifact paths where possible, recording Build Upload identity and complete toolchain provenance, and never relying on a stale absolute path.

### USB Pairing, Device Discovery, Installation, And Launch

Classic device-operation references:

- `Sources/XKit/Installation/Connection.swift:21-186` provides an actor-based connection and pooling model.
- `Sources/XKit/Installation/ConnectionManager.swift:48-346` merges usbmux and libimobiledevice discovery and caches wireless-lockdown hints.
- `Sources/XKit/Installation/IPAUploader.swift:19-85` uploads an IPA through AFC to `/PublicStaging`.
- `Sources/XKit/Installation/IPAInstaller.swift:12-27` invokes `installation_proxy` installation.
- `Sources/XKit/Installation/AppInstaller.swift:92-203` coordinates progress, timeout, retry, and post-install verification.
- `Sources/XKit/Installation/DDIMounter.swift` is compiled out and contains a Linux failure path. Do not make it a version 1 dependency.

The first modern wireless implementation used a temporary Python helper
(`Sources/XKit/Integration/PyMobileDevice3NetworkBridge.swift`) as a proof while the
native protocol stack was ported. That bridge and the pinned `pymobiledevice3`
distribution have been **removed**; no product command invokes Python. The transport is
fully native in `DeviceKit` (`NativeCoreDeviceRunner`, `NativeNetworkRunner`,
`CoreDeviceTunnelService`, `UserspaceCoreDeviceTunnel`, `USBMuxClient`, and
`LockdownPairer`/SRP). Consult the pymobiledevice3 source history only as a
readable reference when a wire behavior is ambiguous; keep the native implementation as
the source of truth.

Historical transport evidence is recorded in the implementation log. Use the
current DeviceKit implementation and bundled command reference for operations.
The command owns connection lifetime, worker shutdown, timeout, cancellation,
temporary files, and stale-state detection.

### App Store Connect Build Upload And TestFlight Polling

The authoritative local schema is `~/environments/external/App-Store-Connect-OpenAPI-Spec/specs/latest.json` at the snapshot recorded above.

Key path and schema ranges:

- `/v1/buildUploadFiles`, lines 28226-28316.
- `/v1/buildUploadFiles/{id}`, lines 28317-28523.
- `/v1/buildUploads`, lines 28524-28614.
- `/v1/buildUploads/{id}`, line 28615 onward.
- `/v1/buildUploads/{id}/buildUploadFiles`, line 112926 onward.
- `BuildUploadFile`, line 187972 onward, and `BuildUploadFileResponse`, line 188063 onward.
- `BuildUploadFileCreateRequest`, line 188079 onward, and `BuildUploadFileUpdateRequest`, line 188176 onward.
- `BuildUpload`, line 188216 onward, and `BuildUploadResponse`, line 188433 onward.
- `BuildUploadCreateRequest`, line 188469 onward.
- `BuildUploadState`, lines 236975 onward.
- `Checksums`, line 237128 onward.
- `DeliveryFileUploadOperation`, lines 237517 onward.

xtool's checked-in generated client is not sufficient for this phase. `~/environments/external/xtool/Sources/DeveloperAPI/openapi-generator-config.yaml:1-12` filters generation to provisioning-related tags and omits Build Upload operations. Generate a narrow project-owned client from the pinned full specification or implement these operations explicitly; do not assume the existing `DeveloperAPI` target exposes them. The current appstore-release API reference documents `altool`, so the pinned OpenAPI schema is authoritative for binary upload.

Gate 2 implemented this project-owned client in `ASCKit` (`Sources/ASCKit/BuildUpload.swift`,
`Sources/ASCKit/BuildUploader.swift`). The implementation sequence derived from those
schemas is now implemented as follows:

1. `POST /v1/buildUploads` with app relationship, platform, `cfBundleShortVersionString`, and `cfBundleVersion`.
2. `POST /v1/buildUploadFiles` with build-upload relationship, filename, file size, `assetType=ASSET`, and `uti=com.apple.ipa`.
3. Execute every returned `DeliveryFileUploadOperation` using its method, URL, required headers, offset, length, part number, and expiration.
4. Persist returned entity tags when the schema or operation requires them.
5. `PATCH /v1/buildUploadFiles/{id}` with source checksums and `uploaded=true`.
6. Poll the Build Upload state through `AWAITING_UPLOAD`, `PROCESSING`, and terminal `COMPLETE` or `FAILED`.
7. Resolve the exact resulting build by app, marketing version, and build number.
8. Poll build processing and `buildBetaDetail` until internal TestFlight readiness or a terminal failure.

Portable release-script references:

- `release.sh:478-499`, `release_build_number()`, computes the next integer build number.
- `release.sh:501-520`, exact number lookup and duplicate rejection, prevents re-uploading an existing build.
- `release.sh:522-610`, source and packaged build-number checks plus synchronized plist preparation.
- `release.sh:1022-1034`, local IPA version check before Apple's macOS-only validation command. Adapt the local check, not `xcrun altool`.
- `release.sh:1036-1059`, upload identity bookkeeping around `altool`. Replace transport completely with Build Upload resources.
- `release.sh:1061-1081`, release manifest writing.
- `release.sh:1083-1151`, bounded processing and beta-state polling.
- `~/.config/opencode/skills/appstore-release/references/asc-api.md:60-71` documents build lookup and beta-state semantics.

Do not adapt `release.sh:894-998` (`xcodebuild archive` and export) or its Keychain/Xcode profile-installation mechanics. The new bundle assembler, profile manager, signing kernel, and IPA packer replace those phases.

### Representative Existing Project Shapes

These local projects are useful private references for fixtures and failure modes. Do not copy credentials, profiles, release logs, operational identifiers, or production bundle IDs into this repository.

| Project | Useful reference | Lesson |
| --- | --- | --- |
| `~/environments/personal/pus/stupid-social` | `Package.swift`, `xtool.yml`, `Info.plist`, `.release/release-manifest.json` | Best simple extension-free project shape and release-manifest comparison candidate |
| `~/environments/personal/pus/stupid-authenticator` | `xtool.yml`, app/extension entitlements, `docs/implementation-notes.md:23-38` | Future per-bundle profile, capability, entitlement, and versioning requirements |
| `~/environments/personal/pus/stupid-widgets/stupid-widgets` | `xtool.yml`, widget entitlements, extension plist and metadata | Extension packaging and App Intents metadata; the packer now generates the metadata on Xcode-present hosts instead of requiring a checked-in directory |

Known-good Xcode-produced release artifacts may be used locally for differential signature inspection, but they are secret-bearing operational data. Never add them to fixtures. Create sanitized synthetic certificate/profile/signature fixtures for committed tests.

### Reuse Summary

Strong adaptation candidates:

- xtool's SwiftPM planner and synthetic executable packer.
- xtool's Xcode-app SDK selection logic and Swift SDK artifact structure.
- xtool's ASC JWT generator and generated public API models.
- xtool's RSA key and certificate parsing primitives after modern validation is added.
- The release script's distribution certificate/profile, exact build-number, polling, and manifest concepts.
- `apple-codesign` as a pinned signing kernel after the TestFlight proof gate.

Code paths to exclude:

- xtool's password, anisette, GrandSlam, and private Developer Services authentication.
- xtool's `XTL-*` identifier rewriting.
- xtool's pseudo-signing and Zupersign adapter.
- xtool's monolithic development command.
- Xcode project generation, `xcodebuild`, Keychain, `altool`, and Transporter flows.
- macOS simulator, `simctl`, `devicectl`, and LLDB paths.
- Silent copying of resource formats that require unavailable Apple compilers.

## Legal And Distribution Constraint

The current Xcode and Apple SDK agreement appears to restrict Apple SDK execution and use to Apple-branded hardware running macOS. User-provided SDK export avoids redistribution but does not necessarily authorize using the SDK on Linux hardware.

This is a project-level legal gate:

- Do not represent the approach as licensed or approved by Apple without qualified review.
- Do not distribute Apple SDK files or derived bundles.
- Keep the SDK exporter and importer separable from project releases.
- Document the relevant agreement version and user responsibility before any public release.

This document records an engineering concern, not legal advice.

## Ordered Implementation Gates

### Gate 0: SDK And Compiler Proof

- Define the SDK import manifest and archive format.
- Export a device-only SDK from Xcode.
- Import it on a clean Linux host.
- Compile and link minimal Swift, Foundation, and SwiftUI fixtures.
- Inspect Mach-O architecture, deployment target, SDK version, runtime paths, and absolute-path leakage.
- Record the validated host Swift and Xcode SDK pair.

Status: **complete** on the isolated WSL host. The exporter, import format, and importer
are implemented in this repository (`stupid-app sdk export`, `docs/sdk-export-format.md`,
`stupid-app sdk import`). A minimal SwiftUI app built and linked to `Mach-O 64-bit arm64`
with a valid `LC_BUILD_VERSION`. Details, archive checksum, and fixture commands are in
`docs/implementation-notes.md`.

Validated pair: Xcode 26.3 (build 17C529), iPhoneOS SDK 26.2, toolchain Swift 6.2.4,
host Swift 6.2.4 on x86_64 Ubuntu 24.04. The bundle registers under the `stupid-app-ios`
artifact ID; the preceding Xcode 26.1.1 (build 17B100) / iPhoneOS 26.1 / Swift 6.2.1
bundle remains historical.

Known link-time caveat: Linux clang defaults the SDK version in `LC_BUILD_VERSION` to the
deployment target because it does not read `SDKSettings.json`. The planner/packer must
inject the real SDK version via `-platform_version` linker flags (verified: explicit
`-platform_version ios 17.0 26.2` yields `sdk=26.2.0`).

Exit condition: a clean Linux host reproducibly builds an unsigned minimal SwiftUI app.

### Gate 1: Distribution Signing Proof

- Register a disposable explicit bundle ID through the public API.
- Create or import an Apple Distribution identity.
- Create and validate an iOS App Store profile.
- Assemble a minimal unsigned app.
- Sign it once with the candidate `rcodesign` revision and timestamps disabled.
- Package the IPA.
- Verify signature, resources, profile, and entitlements independently.

Status: **complete** on the isolated WSL host. `stupid-app new`, `stupid-app build`,
`stupid-app credentials add`, `stupid-app signing setup --kind distribution`, and
`stupid-app release archive` are implemented in this repository. The registered
disposable bundle ID `<disposable-bundle-id>` was provisioned with a real App
Store profile, an existing Apple Distribution identity was imported (the team already
had active distribution certificates, so minting was blocked by Apple's limit), and a
distribution IPA was built, signed once with the pinned `rcodesign` 0.29.0 binary
(timestamps disabled), and packaged. Independent checks confirmed the ARM64 Mach-O,
CodeDirectory/CMS/entitlements slots, zero provisioned devices, the embedded profile
matching the downloaded App Store profile, and `codesign --verify --strict` passing on
macOS for the Linux-produced signature. Details and exact commands are in
`docs/implementation-notes.md`.

Signer pin: `docs/rcodesign-pin.md`. The imported identity, profile, and bundle ID
remain live team resources; the bundle ID is disposable and can be removed after the
proof.

Exit condition: local checks pass and the exact signed artifact is ready for upload.

### Gate 2: Linux Build Upload Proof

- Implement the minimal JWT and Build Upload API client.
- Upload the distribution-signed proof IPA.
- Persist the public-safe upload/build outcome in the release manifest.
- Poll to a terminal Build Upload state.
- Resolve and poll the resulting build.
- Install the processed build through TestFlight.

Status: **complete** on the isolated WSL host. The Build Upload client and
`BuildUploader` orchestration live in `ASCKit` (`Sources/ASCKit/BuildUpload.swift`,
`Sources/ASCKit/BuildUploader.swift`, `Sources/ASCKit/ReleaseManifest.swift`), and
`stupid-app release upload [--wait]` is wired into the CLI
(`Sources/stupid-app/ReleaseUploadCommand.swift`). A live upload on the isolated WSL
host proved creation, file reservation, delivery, checksum commit, terminal-state
polling, exact-build resolution, and beta-state polling. The accepted build used a
native catalog with compressed `bvx2` payloads and `actool`-matching nested icon-name
metadata. App Store Connect reported `processing=VALID` and
`internal=READY_FOR_BETA_TESTING`; the release manifest was written, and the same build
installed and launched through TestFlight.

Exit condition: App Store Connect reports `VALID`, internal TestFlight becomes ready,
and the app launches from TestFlight.

### Live Gate 2 Upload Findings

A real distribution-signed IPA for a proof app was uploaded from the isolated WSL host
with `stupid-app release upload --wait`. The upload transport worked end-to-end; App
Store Connect's build-upload validation then rejected the app and emailed the
diagnostics below. Treat these as authoritative packaging requirements for Gate 2 and
Gate 5.

#### 1. Build-system Info.plist keys (resolved)

App Store validation requires the Xcode build-system keys that the Linux packer was not
emitting. The merged `Info.plist` in the IPA must carry, at minimum:

- `DTPlatformName` = `iphoneos`
- `DTPlatformVersion` = the real iPhoneOS SDK version (e.g. `26.2`)
- `DTSDKName` = `iphoneos26.2`
- `DTXcode` = numeric Xcode version (e.g. `2630` for 26.3)
- `DTXcodeBuild` = Xcode build (e.g. `17C529`)
- `DTCompiler` = `com.apple.compilers.llvm.clang.1_0`
- `BuildMachineOSBuild` must be absent (never invent a macOS build number on Linux)

These are now injected by the packer from the SDK export manifest
(`Packer.injectBuildSystemKeys`), and the `BuildMachineOSBuild` key is explicitly
removed. Without `DTPlatformName` the app is rejected with `ITMS-90507`; the SDK/Xcode
version rejection (`ITMS-90534`) followed from the missing platform identification.
Orientation keys were also corrected to the iPad-required set
(`UISupportedInterfaceOrientations~ipad`).

#### 2. App icon asset catalog (resolved)

The app icon was the remaining blocker. App Store validation for an iOS 11+ SDK build
rejects the old icon approach with:

- `ITMS-90022` / `ITMS-90023` — no 120x120 (iPhone) and 152x152 (iPad) app icon
  resolvable in the bundle.
- `ITMS-90713` — no `Assets.car` (compiled asset catalog); "apps built with iOS 11 or
  later SDK must supply app icons in an asset catalog and must also provide a value for
  this Info.plist key" (`CFBundleIconName`).

Key findings:

- **Concrete PNGs plus `CFBundleIconName`/`CFBundleIcons` are not enough.** The packer
  generates the full `Icon-*.png` set natively (pure-Swift `swift-png`, no external
  image tools) and sets `CFBundleIconName`, `CFBundleIcons`, and `CFBundleIcons~ipad`,
  but App Store Connect still cannot resolve an app icon because the icons must live in
  a compiled `Assets.car`.
- **The compiled catalog is normally produced only by `actool`**, which runs only on
  macOS (it depends on CoreUI). Xcode-produced IPAs embed `Assets.car` plus the loose
  PNGs; that is why they pass. xtool's Linux-built `.app` bundles contain the loose
  PNGs and an uncompiled `Assets.xcassets` but no `Assets.car`, and there is no
  evidence the xtool Linux icon path was ever App Store-validated.
- **The `.car` format is a `BOMStore` container** (NeXTSTEP bill-of-materials binary)
  holding CoreUI blocks (`CARHEADER`, `EXTENDED_METADATA`, `KEYFORMAT`) and B-tree
  databases (`FACETKEYS`, `RENDITIONS`, `APPEARANCEKEYS`, `BITMAPKEYS`), with
  per-rendition `csiheader`/TLV/pixel-rendition payloads. The format is documented by
  reverse-engineering work (dbg.re's `.car` deep dive, Timac's `.car` format
  write-up, `bomutils`' `bom.h`). No maintained cross-platform `.car` *writer* was
  found; readers exist.

**Current implementation:** a native `Assets.car` writer for the app-icon subset is implemented in
`Sources/BuildCore/AssetCatalogWriter.swift` (`AssetCatalogWriter`). It builds the
full BOMStore container and CoreUI blocks/trees from the format documentation
(clean-room, no GPL `darling` code), and the packer generates `Assets.car`
automatically during `stupid-app build` / `stupid-app release archive`. Pixel payloads
use Apple's BSD-3-Clause LZFSE reference implementation pinned at commit
`e634ca58b4821d9f3d560cdc6df5dec02ffc93fd`; the vendored source and license notice are
in `Sources/CLZFSE` and `THIRD_PARTY_NOTICES.md`.

Two additional live uploads establish that local CoreUI acceptance is not sufficient:

- An `MLEC` compression-type-0 catalog with raw ARGB pixels passed `assetutil --info`,
  `--validate-file`, and thinning, but App Store validation returned the same three
  icon errors.
- A type-4 `MLEC` catalog with the exact four `KCBC` row chunks used by `actool` and
  valid raw (`bvx-`) LZFSE streams reported `Compression: lzfse` in `assetutil` and
  passed all local validation, but App Store validation again returned the same errors.
- Differential inspection against the `actool` golden catalog shows matching named
  blocks, trees, rendition keys, facet metadata, phone/iPad multisize records, and
  `assetutil` output. The material payload difference is that `actool` emits genuinely
  compressed LZFSE v2 (`bvx2`) streams.

The accepted sequence established two additional requirements. Genuinely compressed
`bvx2` payloads alone still failed when only the top-level `CFBundleIconName` was
present. Matching `actool` by also writing `CFBundleIconName=AppIcon` inside both the
phone and iPad `CFBundlePrimaryIcon` dictionaries cleared icon validation. The exact
Linux-produced catalog passed macOS `assetutil --validate-file`, every generated KCBC
chunk round-trips to its source ARGB rows in tests, and App Store Connect accepted the
combined output. A proof build without `ITSAppUsesNonExemptEncryption` then reached
`MISSING_EXPORT_COMPLIANCE`; declaring `false` for the encryption-free fixture allowed
the next build to become internally TestFlight-ready.

### Gate 3: Development Signing Proof

- Register a physical device.
- Create or import an Apple Development identity.
- Create a device development profile.
- Reconcile development entitlements.
- Sign once, package, and install over USB.

Status: **complete** on the isolated WSL host. `devices`,
`signing setup --kind development`, `run --usb`, development identity/profile storage,
the reusable `SigningPipeline`, and the native `DeviceKit` USB installer are implemented.
A physical device was registered; a development identity/profile was
created; USB pass-through and pairing were validated; and the app was built, signed
once, packaged, installed, and launched. Installation required a qualified
`usbmuxd` 1.1.1 build with `USB_MTU=16383` to preserve frame boundaries through WSL
USBIP. iOS 26.6 launch returned a live process token; the current native launch
implementation is described below.

`run --usb` now uses native usbmux discovery, lockdown session TLS, AFC streaming,
installation proxy, exact bundle lookup, staged-file cleanup, and explicit install
timeouts. Gate 4 replaced the invalid direct DVT launch with the native CoreDevice USB
tunnel helper (`coredevice-helper launch-usb`); the launch is fully native and no Python
is involved.

The MTU-patched usbmuxd is now reproducible: the existing qualified `USB_MTU=16383`
build in the ignored `usbmuxd-1.1.1-patched` source tree links against the current
system libplist and is provisioned as a persistent `usbmuxd-mtu.service` systemd unit
on the WSL host (see `docs/clean-host-setup.md`). Three consecutive `run --usb`
install-and-launch runs pass through the fully native USB stack with zero residual
state, and a fresh `device pair --usb --replace-lockdown-record` completes the native
lockdown trust and SRP-3072 Pair-Setup bootstrap. The fresh pair requires confirming the
on-device Trust dialog; the command default timeout must be raised (e.g. `--timeout
180`) because the previous attempt timed out at 30 seconds before the dialog was
answered.

Exit condition: the app launches on the registered device with a valid development signature.

### Gate 4: Wireless Transport Proof

- Pair once over USB on a same-LAN Linux host.
- Discover the paired device over the network.
- Establish the required CoreDevice connection or tunnel.
- Install and launch the development-signed IPA.
- Repeat without stale helper cleanup.

Status: **complete** on the isolated WSL host. `device pair --usb` establishes
native lockdown trust, enables wireless connections, and completes the CoreDevice
remote-pair bootstrap. It persists the record with mode `0600` under the mode
`0700` credential directory.

`run --network --udid <udid>` discovers and deduplicates remote-pairing candidates,
forces a TCP tunnel, validates the selected device through RSD, installs and verifies
the exact bundle through InstallationProxy, launches through AppService, and tears the
stack down in one process lifetime. Pair time writes a `remote_udid.json` mapping in
the credential directory (identifier -> device UDID) so a wireless run resolves the
requested `--udid` to exactly the matching remote record instead of racing across
every Apple device advertising on the network; records created before the mapping
gracefully fall back to all saved identifiers. `stupid-app run` no longer exposes
`--discovery-timeout`/`--install-timeout`/`--launch-timeout` and uses the sensible
built-in defaults instead.

The remote-pair bootstrap is native: `device pair --usb` establishes the CoreDevice
USB connection and performs the SRP-3072 Pair-Setup exchange over the RSD tunnel service, writing the
`remote_<identifier>.plist` record directly. The Python helper runtime and
`Tools/pymobiledevice3` have been deleted; no CLI path invokes Python. Native signing
and the entire device stack are project-owned.

**Gate 4 re-qualification is complete.** A fresh native `device pair --usb` is proven, and
the native `run --network` now completes end to end. The earlier rejection was a relay
defect: it treated `SSL_read_ex` returning `0` for `SSL_ERROR_WANT_READ` as a peer close
and exited before the device's RSD peer-info arrived. The fix (also applied to the USB
lockdown relay) distinguishes `SSL_ERROR_ZERO_RETURN` from `WANT_READ`/`WANT_WRITE` and
drains buffered decrypted data. The three-consecutive-unplugged-runs acceptance proof has
been re-established with the native stack only (see the status paragraph above).

Three consecutive runs were performed after physical USB disconnection. Each rebuilt,
development-signed once, installed, verified, and launched the app. After each observed
run, the deployment had stopped and USB inventory was empty. The third launch was confirmed on-device after the controlling SSH
stream was interrupted; an immediate independent cleanup check found no surviving CLI,
deployment process or attached USB device.

Exit condition: three consecutive unplugged install-and-launch runs pass.

### Gate 5: Productize The CLI

- Create the package and command hierarchy.
- Implement project generation and typed configuration.
- Integrate the validated SDK, build, signing, device, and upload paths.
- Add structured diagnostics and secret redaction.
- Add compatibility and fixture tests.
- Document setup, SDK export, credentials, pairing, development, release, and recovery.

Status: **in progress**. `stupid-app doctor` is implemented through the testable
`ProductCore` module. Required checks fail the command; incomplete workflow state is a
warning. Checks cover host Swift and imported SDK host/Swift compatibility, bundled
native-signing trust, native CoreDevice TLS, helper availability,
owner-only credential/identity/pairing permissions, device prerequisites, and
project configuration plus referenced files. Diagnostics
do not load or print secret values. `stupid-app release status` reports the recorded
last release and, with `--live`, the current App Store Connect processing and beta state
of the resolved build, looking the build up by app, version and build number (and saving
it to the manifest) when an upload without `--wait` recorded none.

Clean-host verification on the isolated WSL host is current: the source builds and all
tests pass after a clean rebuild (the earlier stale `CLZFSE` module state is cleared),
`doctor` passes with zero failures, and three consecutive physically unplugged
`run --network` runs install and launch through the fully native stack with no residual
processes or interfaces. Temporary proof-host configuration was cleaned up. See
`docs/clean-host-setup.md` for repeatable setup and recovery.

Remaining productization includes broader compatibility coverage and the complete
acceptance run through stable CLI commands on clean supported hosts.

Exit condition: all acceptance criteria run through stable CLI commands on clean supported environments.

### macOS Host Support Gates

Status: **Gates M0, M1, and M2 implemented**; device (M3), Xcode-absent, and
productization paths as noted below. See `docs/macos-host-support-scope.md` for the
full scope, work areas,
acceptance criteria, and open decisions. Confirmed design decisions: Xcode-present mode
builds against Xcode's SDK/linker/`swift` in place (no space duplication); Xcode-absent
mode imports the device-only bundle carrying a pinned open-source LLVM Darwin toolset;
simulator support is an Xcode-present-only `simctl` run loop; the Xcode-present path is
proven first; the first supported matrix is Apple Silicon macOS 14+; and the clean-host
requirement is still open. Summary:

- **Gate M0: Xcode-present build proof.** Implemented: `XcodeLocator`
  (`Sources/SDKCore/XcodeLocator.swift`) resolves the selected developer directory the
  way `xcode-select` does without `xcrun` (`DEVELOPER_DIR`, the `/var/db`
  `xcode_select_link` symlink, the `xcode_dir_path` file, then
  `/Applications/Xcode.app`/`Xcode*.app`), reads Xcode/SDK metadata from Xcode's own
  files, and `doctor` reports the active host SDK mode
  (`Xcode SDK in place` vs `Imported artifact bundle`). The packer builds through
  Xcode's `swift` with `--sdk <iPhoneOS.sdk>`/`--triple` (no artifact bundle registered
  or materialized) and injects the App Store-required build-system keys from Xcode's
  metadata. `build`, `run`, and `release archive` share one mode-aware
  `BuildToolchain`. Verified on this Mac: `doctor` reports Xcode SDK in place, and
  `build` (debug/release) produces an ARM64 iOS Mach-O with `LC_BUILD_VERSION`
  sdk = the real 26.1 and the Xcode metadata Info.plist keys.
- **Gate M1: Simulator run loop.** Implemented: `TargetPlatform`
  (`arm64-apple-ios-simulator`) threads through the planner/packer, which builds
  against the in-place `iPhoneSimulator.sdk` with the real simulator SDK version and
  emits `IOSSIMULATOR` `LC_BUILD_VERSION` plus `iphonesimulator` build keys.
  `stupid-app simulators` lists runtimes/devices, and `stupid-app run --simulator
  [--udid <id>]` assembles, ad-hoc signs (`codesign --force --sign -`, the recorded
  scoped exception for simulator output, never a device/release artifact), and
  boots/installs/launches through `xcrun simctl`. Simulator signing embeds a sanitized
  entitlement override (`SimulatorEntitlements`): `$(AppIdentifierPrefix)` is removed,
  `keychain-access-groups`, `aps-environment`, and all `com.apple.developer.*`
  capabilities are dropped — a team-less keychain group or an
  unsatisfied profile-gated entitlement otherwise makes SpringBoard reject the launch
  with "Security policy issue" — while `com.apple.security.application-groups` is kept
  for the shared container. Verified on this Mac: the app built, signed, installed, and
  launched (pid returned) on both a booted device and a shutdown device that was booted
  on demand, with no residual processes.
- **Local iOS-on-Mac run.** `run --mac` reads the
  Apple Silicon Mac's provisioning UDID from `system_profiler`, preflights the app and extension
  development profiles against it, reuses the ordinary iOS build/sign/deep-signing pipeline, creates
  the compatibility wrapper, registers it with LaunchServices, registers each nested `.appex` with
  PlugInKit through the public `pluginkit -a`, and launches through UIKitSystem. Nested Safari Web
  Extension web content runs in Safari, but native messaging does not: Safari cannot spawn the iOS
  appex plugin for `sendNativeMessage` (`Launchd job spawn failed`) because the register path does
  not create the launchd/RBS plugin registration that only the entitled installer (Xcode/TestFlight)
  provides. Connect/approval/signing therefore require TestFlight (or an Xcode-installed build) on
  the Mac, or the iOS simulator/device. This is not a native macOS target or Catalyst.
- **Gate M2: macOS-produced release.** A distribution IPA built on macOS passes
  `codesign --verify --strict`, processes to `VALID`/TestFlight readiness, and installs
  through TestFlight. Qualified on this Mac (2026-08-18): `release archive` produced a
  distribution IPA (SHA-256 `723b4724231726d54004cf906cfe5b5c710d58cf0b1562eaa5f414108a0282d1`)
  that passed `codesign --verify --strict` ("valid on disk" / "satisfies its Designated
  Requirement") with the embedded App Store profile byte-identical to the stored
  profile; `release upload --wait` processed to `VALID` and internal `IN_BETA_TESTING`;
  and the build installed and launched through TestFlight on the physical device. The
  distribution identity and App Store profile provisioned on the WSL host were imported
  onto the Mac rather than minted anew (Apple's distribution-certificate limit). A
  clean-host macOS run is still required per the clean-host gate policy.
- **Gate M3: Xcode-present device deployment.** Device pairing and USB run are
  physically qualified on macOS through the shared DeviceKit services. Wireless
  deployment uses the process-local transport. Three consecutive runs of the
  published 0.0.20 binary installed and launched the existing signed IPA, with
  staging cleanup and empty USB inventory. Process cleanup and platform-aware
  doctor checks are implemented. A clean-host macOS run remains required.
- **Gate M4: Xcode-absent path.** Scouting complete and partial implementation landed:
  Homebrew's `lld`/`llvm` formulae publish the three Mode B Darwin tools (LLVM 20.1.8),
  and `sdk export --host arm64-apple-macosx` now stages those prebuilt binaries, rewrites
  their absolute Homebrew load paths to `@rpath`, and bundles them under `toolset/bin`
  and `toolset/lib` (`DarwinTools.macOSHosted*`, `Exporter.installMacOSToolset`). M4
  validation 1 (relocation: no residual Homebrew load dependencies) and validation 2 (the
  bundled `ld64.lld` links an arm64 iOS Mach-O with the correct `LC_BUILD_VERSION`) pass
  on this Mac. Remaining: resolve `-use-ld=lld` discovery through the swift.org host
  driver, then a full No-Xcode `build`/`release`/device acceptance on a clean Mac (some of
  which requires actually removing Xcode). See `docs/mode-b-darwin-tools.md`.
- **Gate M5: productization.** `doctor` macOS checks for both modes, the mode-aware SDK
  fallback, macOS clean-host setup docs, and the acceptance run. The remaining
  code items are complete: the `doctor` host-SDK-mode and in-place SDK checks landed with
  M0, the macOS device checks landed with M3, and the mode-aware
  `SDKVersion.resolve` fallback (Mode A reads Xcode's `SDKSettings.json` in place; Mode B
  reads the imported bundle manifest and fails loudly when absent) landed with M0. A
  macOS clean-host setup/recovery document was added (`docs/macos-clean-host-setup.md`)
  covering both modes. Open M5 work is the clean-host acceptance run (deferred with
  decision 9) and Mode B's executable path, which depends on Gate M4.

The DeviceKit platform integration and `ProcessRunner` process-group cleanup are
ported (Gate M3); `doctor`'s Linux-gated
device checks now have macOS equivalents; macOS-hosted Darwin-tool sourcing in the SDK
exporter and OpenSSL 3 rpath wiring remain (the Homebrew dylib already links and
`doctor` validates OpenSSL 3 on every host). The one-time `xcrun` fallback in
`SDKVersion` was replaced during M0 by a direct read of Xcode's `SDKSettings.json`;
`simctl` remains the single scoped product use of Apple runtime tooling.

## Test Strategy

Required automated coverage:

- Project schema validation and generated project fixtures.
- SDK archive checksum, traversal, symlink, architecture, and atomic-install tests.
- Host Swift and SDK compatibility checks.
- SwiftPM plan and bundle assembly golden tests.
- Mach-O architecture and load-command inspection.
- Profile CMS parsing and malformed, expired, wrong-team, wrong-certificate, and wrong-bundle fixtures.
- Development and distribution entitlement derivation.
- Certificate and private-key matching.
- Signed CodeDirectory, CMS, XML/DER entitlement, and resource-seal verification.
- IPA path, mode, symlink, and deterministic packaging checks.
- JWT construction and renewal.
- Build Upload multipart operations, retries, offsets, headers, checksums, expiration, and failure states.
- Release-manifest identity and stale-artifact detection.
- Process timeout, cancellation, and cleanup for device helpers.

Required recurring integration coverage:

- Clean WSL x86_64 SDK import and SwiftUI build.
- Clean native Linux ARM64 path if later declared supported.
- Development signing and USB install on a physical iPhone.
- Wireless install and launch on a physical iPhone.
- Distribution signing and real TestFlight processing using a disposable build number.
- Independent macOS `codesign --verify --strict` comparison during signer qualification, even though macOS is not a production runtime dependency.

## Primary Risks

1. Apple SDK licensing may prevent compliant use on non-Apple hardware.
2. Native signing compatibility may drift as Apple changes CodeDirectory, CMS, resource-envelope policy, or the WWDR chain.
3. The current trust bundle supports WWDR G3 only and must be updated and requalified before that intermediate expires or Apple issues supported identities from another chain.
4. Swift compiler and Xcode SDK interfaces must remain compatible as versions change.
5. Linux lacks Apple's resource compilers, limiting the supported project model unless replacements are built. The native app-icon `.car` subset is App Store-validated; other Apple resource compilers (e.g. `momc`) remain out of scope.
6. Modern iPhone wireless protocols and Developer Disk Image behavior change across iOS versions.
7. Wireless discovery requires LAN mDNS reachability through WSL mirrored networking. Network configuration can prevent the host from discovering the iPhone.
8. Apple Developer and App Store Connect API behavior, roles, certificate limits, and profile rules can change.
9. Signing keys inside WSL, virtual-disk exports, or a future VPS materially increase the credential-security burden.
10. macOS host support depends on a host Swift toolchain that may require Apple Command
    Line Tools in Xcode-absent mode, bundled/relocated pinned macOS `ld64.lld`/
    `dsymutil`/`llvm-libtool-darwin` binaries (from Homebrew's LLVM 20.1.8; see
    `docs/mode-b-darwin-tools.md`), Homebrew OpenSSL 3 as a runtime dependency, Apple
    Silicon-only qualification initially, Xcode-version coupling in Xcode-present mode,
    and scoped ad-hoc simulator signing; see `docs/macos-host-support-scope.md`.

## Open Decisions

- First officially supported Linux architecture and distribution (x86_64 Ubuntu 24.04 is the validated proof pair). **Resolved (2026-08-19):** x86_64 Ubuntu 24.04 LTS is the official production Linux host; the isolated `iosdev-ubuntu` WSL 2 environment is a proof/reference environment, not a supported production target. aarch64 Alpine Linux
  (musl) has an experimental static package (2026-12-27, `scripts/build-linux-musl.sh`): the CLI
  runs there, and `scripts/alpine-setup.sh` installs Swift's Ubuntu toolchain with Ubuntu's glibc
  beside musl. With the SDK from `scripts/aarch64-sdk.sh`, a debug iOS app builds there, in a chroot;
  signing, installing and a real Alpine VM are unproven. The CLI carries its own
  static OpenSSL 3.5.10, so OpenSSL security fixes need a version bump in that script and a release.
- How signing-trust updates are distributed and requalified before WWDR G3 expires or
  Apple moves supported identities to another intermediate.
- Whether owner-only plaintext credential storage remains acceptable beyond technical
  validation or is replaced by an OS keyring/HSM-backed design.
- Release directory layout and retention policy. **Resolved (2026-08-19):** keep
  `.release/` for the IPA and `release-manifest.json`; retention is documented and the
  next build number is provided by `release new-build`.
- Future local device gateway protocol and trust model.
- Minimum entitlement and capability set included in version 1. **Resolved (2026-08-19):**
  entitlement derivation is profile-gated pass-through — the supported set is whatever the
  selected provisioning profile authorizes, so capabilities are not a hardcoded list. Named
  capability *enablement* is configured per bundle under `capabilities:` in `stupid-app.yml`
  (a per-app and per-extension list mapping source entitlement keys to App Store Connect
  capability types); the profile remains the gate. See the
  "Entitlement scope" section above.
- Whether the initial WSL x86_64 environment becomes a supported production host or remains a proof environment alongside a future native Linux host. **Resolved (2026-08-19):** proof/reference only.
- Whether build and release environments are persistent or created ephemerally.
- macOS host support is confirmed as additive work with decided modes: Xcode-present in
  place; Xcode-absent via the imported bundle with a pinned open-source LLVM Darwin
  toolset; CLT accepted in Mode B if the swift.org toolchain empirically requires it;
  Homebrew `openssl@3` as the macOS runtime dependency; and Apple Silicon (macOS 14+)
  as the first supported matrix. Remaining macOS open questions are the clean-host
  requirement for proof gates, and Intel/x86_64 bundles when an Intel host appears. See
  `docs/macos-host-support-scope.md`.

## Active Technical Spikes

The native signing spike and product cutover are complete for the supported shallow-app
shape. The SwiftNIO SSL TLS-PSK spike is complete with a no-go result, and the revised
system-OpenSSL connection is promoted into `DeviceKit` and physically qualified. A native
usbmux plist client now handles USB discovery, pair-record credentials, fresh lockdown
pairing, lockdown framing, client-certificate session TLS, wireless enablement, service
startup, optional service TLS, AFC staging, installation proxy, exact bundle verification,
cleanup, and session shutdown. On the isolated WSL host it installed and verified the
development IPA in under one second without Python; fresh pairing and a subsequent cached
connection also passed using the qualified USBIP-compatible usbmuxd transport. The native
RemoteXPC/RSD slice now provides the XPC binary codec, the RemoteXPC HTTP/2 connection, an
RSD client, and a fully device-qualified CoreDevice AppService USB launch path: the native
USB `launch-usb` helper resolves the RSD peer, connects the appservice, invokes the launch
feature, and reports the returned process identifier. It opens the app on the physical
device and prints a clean JSON status across repeated runs. Native
signing is mandatory and uses the bundled qualified public certificate chain. The
remaining native device work — the SRP-3072 Pair-Setup bootstrap and the network run
path — is implemented and the Python device stack has been removed. Physical
qualification on the isolated WSL host is complete: the fresh native pair is proven and
three consecutive unplugged `run --network` runs install and launch the app. The earlier
network-run rejection was a relay defect (a `WANT_READ` misread as a peer close) that is
now fixed in both the network and USB lockdown relays.

### Native Signature Parser And Verifier

Status: **complete and externally qualified**. The verifier and
shallow signer now cover the bounded thin little-endian ARM64 `MH_EXECUTE` shape,
deterministic SHA-1/SHA-256 resource seals, canonical XML/DER entitlements, designated
requirements, CodeDirectory/SuperBlob generation, `LC_CODE_SIGNATURE` add/replace,
`__LINKEDIT` sizing, development/distribution executable-segment flags, detached
RSA-SHA256 CMS with both Apple cdhash attributes, explicit chain trust, timestamp absence,
and independent post-sign verification. Hermetic tests
use generated RSA leaf/intermediate/root certificates and a synthetic Mach-O app; they
also prove deterministic CMS and signature replacement.

Qualification used the real development and distribution identities with the matching
Apple WWDR G3 intermediate and Apple root. A native development artifact installed and
remained open on the registered physical device. The exact native distribution IPA
passed macOS `codesign --verify --strict`, App Store processing reached `VALID` and
`IN_BETA_TESTING`, and that build installed and remained open through TestFlight. A
same-source `rcodesign` control build was used to isolate and correct resource-rule,
`__TEXT` executable-boundary, and complete-CMS-chain differences. Details and artifact
hashes are recorded in `docs/implementation-notes.md`.

Implement a read-only Swift parser/verifier for the exact shallow ARM64 app signature
shape currently produced by Xcode and `rcodesign`. The spike must parse the Mach-O
embedded-signature SuperBlob, CodeDirectory, RequirementSet, XML and DER entitlements,
CMS, and `CodeResources`, then independently verify code-page hashes, special slots, the
CMS signature and certificate chain, entitlement equivalence, and resource seals.

Go criteria:

- Sanitized Xcode and `rcodesign` fixtures parse successfully.
- Mutating each code page, special slot, entitlement representation, or sealed resource
  produces a deterministic verification failure.
- CMS and certificate verification does not delegate to `rcodesign`.
- Malformed and truncated inputs fail safely with bounded, public-safe diagnostics.
- The implementation remains narrow enough to proceed to the native shallow-app signer
  scoped in `docs/native-dependency-replacement-scope.md`.

No-go criteria:

- Required format behavior cannot be independently reproduced from auditable sources and
  sanitized fixtures.
- Verification would require retaining `rcodesign` as the verifier or accepting
  unbounded parsing or cryptographic ambiguity.

### Swift TLS-PSK CoreDevice Interoperability

Status: **SwiftNIO SSL no-go; system-OpenSSL replacement promoted and physically
qualified for the bounded connection**.

Implement the smallest SwiftNIO SSL client that connects to a CoreDevice TCP listener
created by the proven pinned `pymobiledevice3` control path. This spike is only for the
TLS 1.2 PSK boundary and one bounded `CDTunnel` handshake; it must not begin the complete
complete remote-pairing and deployment stack.

Go criteria:

- Swift completes TLS 1.2 PSK negotiation with the physical device listener.
- The accepted PSK identity behavior and negotiated cipher are recorded without exposing
  key material or device identifiers.
- A bounded `CDTunnel` request receives and validates the expected response shape.
- Timeout, cancellation, TLS failure, and socket closure leave no helper process,
  connection behind.
- The result supports the SwiftNIO SSL architecture proposed for the native CoreDevice
  stack.

No-go criteria:

- SwiftNIO SSL cannot negotiate the listener's required PSK cipher or identity behavior.
- Interoperability requires an unsafe global TLS hook, secret-bearing diagnostics, or an
  additional opaque runtime that does not materially improve on the current dependency.

The spike used the existing pinned Python stack only to create and control the device
listener. A Python 3.13 control connected with an empty identity, negotiated TLS 1.2
`PSK-AES128-GCM-SHA256`, sent the bounded `CDTunnel` request, and validated the expected
response. The Swift client could not reproduce that exchange: NIOSSL rejects an empty
identity in `clientPSKCallback`, its BoringSSL build rejects the required GCM-PSK cipher
list, and the device rejects the supported `PSK-AES128-CBC-SHA` alternative. This meets
the explicit no-go criterion above. The experimental source and SwiftNIO/NIOSSL
dependencies were removed rather than retaining a crashable unsupported path.

The selected replacement uses the host's OpenSSL 3.x through a narrow `CCoreDeviceTLS`
C shim and `DeviceKit.CoreDeviceTLSConnection`. It permits only TLS 1.2, an empty PSK
identity, `PSK-AES128-GCM-SHA256`, one bounded request, and one bounded response. The C
handle copies PSK material, owns the active descriptor, drives nonblocking OpenSSL through
`poll` under one monotonic deadline, and supports cross-thread cancellation through an
atomic flag plus socket shutdown. Hermetic loopback tests prove prompt cancellation and
total timeout cleanup on macOS and Linux. The rewritten component repeated the physical
exchange successfully on the isolated WSL host. Compile-time and runtime policy accepts
OpenSSL major version 3 only, and `doctor` reports policy failure. This qualifies the
connection component, not listener creation or the complete native network stack.

## Deferred Non-Blocking Tasks

### Native Signing And CoreDevice Completion

`docs/native-dependency-replacement-scope.md` defines the work required to replace the
former `rcodesign` signing path and current `pymobiledevice3` device stack with
project-owned Swift implementations. Native signing is complete and `rcodesign` has been
retired independently. The device stack is fully native and the Python dependency has
been removed; the isolated WSL host has proven the fresh native pair, native USB tunnel,
and the native network run (three consecutive unplugged runs install and launch). The
replacement is considered physically qualified.

USB operations use the external `usbmuxd` daemon and WSL USBIP where applicable.
Raw USB transport remains a separate task below.

### Native USB Transport

Implement a native `DeviceKit` backend in the Swift CLI that can replace the external
`usbmuxd` process for the direct USB connection path. This is intentionally deferred and
must not block Gate 4 wireless proof or Gate 5 productization.

Scope and acceptance criteria when this task is eventually promoted:

- Access and claim the Apple mobile-device USB interface on supported Linux hosts.
- Implement USB transfer framing and the usbmux v2 multiplexing protocol in-process,
  including correct short-packet/ZLP behavior through WSL USBIP.
- Support device discovery, connection lifecycle, cancellation, bounded diagnostics,
  and deterministic cleanup without a stale daemon or helper process.
- Preserve pairing records as credentials and reuse the existing replaceable
  `DeviceInstaller`/`DeviceKit` boundary rather than coupling USB details to `run`.
- Add protocol-level unit fixtures plus physical-device qualification for discovery,
  lockdown connectivity, installation, disconnect/reconnect, timeout, and cancellation.
- Demonstrate behavior equivalent to or better than the qualified external transport
  before making it the default; retain no silent fallback between native and external
  implementations.
- Review licensing and provenance for any adapted libusb, usbmuxd, or libimobiledevice
  protocol material before committing an implementation.

## Recommended Next Work

Execute the remaining work in this order:

1. **The fully native device stack is qualified end to end.** `doctor` passes on the
   isolated WSL host, three consecutive unplugged `run --network` runs and three
   consecutive `run --usb` runs install and launch with zero residual state, and a
   fresh native `device pair --usb` completes. The MTU-patched usbmuxd is provisioned
   as a persistent systemd service. `docs/clean-host-setup.md` documents repeatable
   setup and recovery.
2. Resume the remaining Gate 5 productization work (broader compatibility/fixture
   coverage, `release new-build` added, and the complete acceptance run through stable
   commands on clean supported hosts) in parallel. The SDK is re-exported and the hosts
   register it under `stupid-app-ios` (the legacy `ios-dev` ID is removed), and the
   Linux-facing defects the re-sync surfaced are fixed so the full suite passes on
   Linux. Supported-host, release-layout, and v1-entitlement decisions were resolved
   2026-08-19 (see Open Decisions and implementation notes).
3. Continue the macOS host support gates in `docs/macos-host-support-scope.md`. M0
   (Xcode-present build), M1 (simulator run loop), and the Gate M3 device-stack port are
   implemented; `device pair --usb`, `run --usb`, and the three unplugged
   `run --network` runs are physically qualified on a Mac (the network-path NDP and
   mDNS intermittencies are resolved). Next: Gate M2 (macOS-produced release), M4
   (Xcode-absent path), and M5 (productization), plus a clean-host macOS run.
 4. App extensions and App Groups are implemented in an initial cut (see
    `docs/app-extensions-app-groups-scope.md`): `stupid-app.yml` `extensions:`, planner and
    packer producing `PlugIns/*.appex`, a leaf-first `DeepSigningPipeline` with per-file
    nested sealing, per-bundle provisioning and profiles, and the `APP_GROUPS` capability
    plus a profile-authorization gate. Remaining to qualify: nested-seal byte-layout
    validation against an Xcode widget build, clean-host device run, and App Store
    processing/TestFlight of a deep build. ExtensionKit products and other capability
    groups (keychain sharing, push, and other entitlement groups) still fail loudly.
5. Add macOS (`arm64-apple-macosx`) as a build target. The CLI currently builds iOS
   device (`arm64-apple-ios`) and simulator (`arm64-apple-ios-simulator`) targets only.
   Add macOS app-bundle support end to end: SDK/toolchain export and import for the
   macOS target, `TargetPlatform` handling in the planner/packer (Info.plist synthesis,
   resource and bundle layout, `LC_BUILD_VERSION` and build-system keys), macOS signing
   policy (Apple Development / App Store distribution for macOS, local ad-hoc runs,
   timestamp handling, and `codesign --verify --strict` qualification), release
   packaging, and a run/install/launch path. The M4 macOS-hosted Darwin-tool relocation
   and the `sdk export --host arm64-apple-macosx` toolset staging are related building
   blocks; decide whether macOS-target SDK export can reuse them or needs its own bundle.
6. Build native device diagnostics on the existing `DeviceKit` service layer per
   `docs/native-diagnostics.md`: `device crash`, `device console` (filtered
   syslog), `device apps` (installed build), and `device fs` (container copy).
   These turn a physical-device launch-crash diagnosis into a two-command loop,
   behaving identically on macOS and Linux with no host tool
   (`devicectl`/Xcode/`pymobiledevice3`) dependency. `stupid-app device crash`
   is implemented: it parses local `.ips` or pulls the newest report from a
   `--udid` device over USB (native lockdown + AFC crash-report service) or the
   wireless diagnostic service, handles both JSON and legacy `cpu_resource`/`jetsam`
   reports, and classifies watchdog/CPU/resource terminations. Both the USB and
   the wireless crash pulls were verified against real crash reports from a
   crashing on-device sample app (a `cpu_resource` CPU-limit kill and a SIGTRAP
   fatal-error crash). The `console`/`apps`/`fs` commands are next.
