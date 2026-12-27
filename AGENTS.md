# Project Agent Instructions

## Mandatory Context

Before planning, editing code, changing configuration, running a release workflow, or making architectural recommendations:

1. Read this file completely.
2. Read `docs/engineering-handover.md` completely.
3. Read `docs/implementation-notes.md`, focusing on the latest entries and any entries related to the task.
4. Inspect the current repository state, configured toolchain, and relevant tests rather than assuming the handover is perfectly current.

Use historical implementation notes as verification records. Take operational
instructions from the current handover and command reference.

If code and documentation disagree, investigate the discrepancy. Do not silently choose one. Correct the handover as part of the same work when current implementation has legitimately superseded it.

## Documentation Responsibilities

`docs/engineering-handover.md` is the current source of truth. Update it when work changes:

- Scope or acceptance criteria.
- Architecture or component boundaries.
- Command names or behavior.
- Supported hosts, SDKs, Swift versions, iOS versions, resources, or project shapes.
- Authentication, credential storage, signing, provisioning, or upload behavior.
- Risks, limitations, open decisions, or recommended next work.
- Technical proof-gate status.

`docs/implementation-notes.md` is the chronological public engineering log. Append a dated entry after meaningful work describing changes, reasoning, decisions, verification, failures, and follow-ups.

`README.md` and the bundled CLI skill (`skills/stupid-app-cli/`) document the
user-facing command surface. Whenever a command, option, default, output path,
or behavior the skill or README describes changes, update both in the same work.
Do not commit a CLI surface change with the README or `references/commands.md`
out of date; run the skill-creator validation after skill edits.

`AGENTS.md` is project documentation too and must stay current with the release
workflow. When the release process, versioning, asset naming, install
instructions, or documentation requirements change, update this file in the same
work — never tag a release whose own process documentation is stale.

Before committing changes, inspect both documents and update them where necessary. Never defer a required documentation update merely because the code is complete.

Implementation notes must be safe for public publication. Never record personal information, credentials, tokens, private keys, certificate contents, account identifiers, device identifiers, private hostnames, or secret-bearing output.

Do not include timeline estimates in planning documents. Use ordered dependencies and acceptance gates. If relative estimation is genuinely useful, use points rather than days or weeks.

## Product Invariants

- Normal project creation, build, signing, wireless deployment, and release must not require Xcode or macOS at runtime.
- A one-time Mac-side SDK export from the user's own Xcode installation is an accepted prerequisite.
- Do not put Apple SDK files or derived SDK bundles in this repository or its releases. The
  maintainer publishes the exported device and simulator SDKs in stupid simulator's public
  runtime store for cloud sessions (`scripts/cloud-setup.sh`); that is the only place they go.
- Version 1 supports CLI-owned SwiftPM/SwiftUI physical-device applications, not arbitrary Xcode projects.
- Keep unsupported resource and project types explicit. Fail loudly instead of silently copying or degrading them.
- Paid Apple Developer Program membership is required.
- Use App Store Connect team API keys and public Apple APIs.
- Do not implement Apple ID password, anisette, GrandSlam, or private Apple authentication as a fallback.
- Preserve configured bundle identifiers exactly. Do not introduce an `XTL-*` or similar prefix.
- Device builds use a real Apple Development certificate and profile.
- Release builds use a real Apple Distribution certificate and iOS App Store profile.
- Never pseudo-sign or ad-hoc sign an app as an intermediate build, provisioning, installation, or release step.
- Requested entitlements come from source configuration and are reconciled with the selected profile before the single real signing pass.
- Successful App Store Connect processing and TestFlight installation are the authority for release-signing compatibility.
- A distribution-signed IPA and release manifest are required outputs. Do not require `.xcarchive` unless a future concrete consumer needs it.
- Prefer failing loudly over fallback behavior.
- Do not add backward-compatibility behavior without an existing persisted format, shipped behavior, external consumer, or explicit requirement.

## Current Technical Direction

- Implement the primary CLI in Swift unless a proof gate establishes a better concrete architecture.
- Adapt the separable planner and packer ideas from xtool's `Sources/PackLib`; do not copy the monolithic development command.
- Keep SDK handling, build planning, packaging, Apple APIs, signing, device transport, and release upload as independent modules.
- Use a versioned, checksummed, per-platform Swift SDK export (`stupid-app-ios` for devices,
  `stupid-app-ios-simulator` for x86Sim's simulators) and atomic Linux import.
- Validate exact Swift compiler, Xcode SDK, host triple, and Darwin-tool compatibility.
- Evaluate a pinned `apple-codesign`/`rcodesign` revision as the signing kernel.
- Do not add Zupersign as a fallback.
- Disable signing timestamps for iOS distribution output.
- Use the App Store Connect Build Upload APIs instead of `altool` or Transporter.
- Keep the device transport fully native in `DeviceKit` (CoreDevice/USBMux over the
  lockdown, AFC, installation-proxy, and syslog services). Do not introduce a Python,
  `pymobiledevice3`, or host-tool dependency for pairing, install, diagnostics, or
  release. Keep the transport replaceable.
- Wireless deployment uses the process-local lwIP transport on macOS and Linux.
  Document the current workflow directly; omit comparisons with retired approaches.
- Treat pairing records and signing material as credentials.

## Security Rules

- Never commit `.env.local`, App Store Connect `.p8` keys, signing private keys, PKCS#12 files, provisioning profiles containing operational identifiers, pairing records, or release directories containing private material.
- Use private directories with mode `0700` and secret files with mode `0600`.
- During technical validation, store credentials as owner-only plaintext files in a
  mode `0700` directory with mode `0600` files. Do not add a credential passphrase or
  legacy environment fallback without an explicit security-design change.
- Use atomic writes for credentials and active SDK installations.
- Redact secrets and personal identifiers from logs, errors, tests, snapshots, and implementation notes.
- Do not print raw API authorization headers or JWTs.
- Treat VPS images, snapshots, caches, and backups as secret-bearing when they include credentials.
- Validate downloaded tools and SDK import archives with pinned checksums.
- Reject archive path traversal, absolute paths, and symlinks that escape the installation root.

## Engineering Style

- Make the smallest correct change.
- Prefer explicit data flow over hidden global state.
- Prefer named parameters and typed configuration.
- Keep one function until a boundary is reusable or materially improves testability.
- Avoid speculative compatibility layers and fallback implementations.
- Add comments only where the code's reason or invariant is not self-evident.
- Keep user-facing errors actionable and include the failing phase, expected condition, and safe recovery step.
- Separate secret-bearing diagnostic detail from public-safe summaries.
- Keep build, sign, install, launch, upload, and poll operations independently testable.

## Swift Conventions

- Use the repository's pinned Swift toolchain and package manager configuration.
- Format Swift with the repository's configured formatter. If none is configured, establish `swift format` before substantial implementation.
- Run the repository's configured linting after Swift changes when available.
- Use Swift concurrency deliberately and avoid detached background processes that survive command cancellation.
- Prefer value types and protocol boundaries over class hierarchies unless shared identity or actor isolation requires otherwise.
- Do not hide process failures. Capture exit status, bounded output, cancellation, and timeout behavior explicitly.

## Testing And Verification

- Every bug fix should include a regression test when the behavior can be reproduced deterministically.
- Unit-test parsing, validation, planning, and state transitions without Apple credentials.
- Use sanitized fixtures for certificates, profiles, signatures, and App Store Connect responses.
- Keep credentialed and physical-device tests clearly separated from ordinary unit tests.
- Record exact verification commands and outcomes in implementation notes.
- Do not claim success for signing based only on local ZIP structure or upload transport completion.
- Do not claim wireless support from a USB-attached run.
- Do not claim Linux compatibility based only on a macOS build.
- Run proof gates on clean supported hosts, not only a developer machine with undeclared state.

## Release Process

Publishing a new `stupid-app` version:

1. Bump `StupidApp.productVersion` in `Sources/stupid-app/StupidApp.swift`.
2. Build the release binary: `swift build -c release`.
3. Update every release documentation artifact in the same commit **before tagging**:
   - `docs/implementation-notes.md`: append the release summary.
   - `README.md` and the bundled CLI skill
     (`skills/stupid-app-cli/SKILL.md` plus `references/commands.md`): update any
     command surface, default, troubleshooting, or install text the release changes;
     run the skill-creator validation after skill edits.
   - This `AGENTS.md`: update the Release Process checklist, versioning, asset
     naming, or install/README guidance whenever the release changes them. Do not
     tag a release whose own process documentation is stale.
4. Commit the release (version bump plus all documentation updates) and get it onto `main`.
   macOS and Linux are released apart, so neither waits for the other: `release.yml` on
   `v<version>` and `release-linux.yml` on `linux-v<version>`. Publish each one of two ways:
   - Run its workflow on `main` with `publish`: Actions → Release or Release Linux → Run
     workflow, or `gh workflow run release.yml --ref main -f publish=true` and
     `gh workflow run release-linux.yml --ref main -f publish=true`. It checks that its tag
     doesn't exist yet, builds, then tags the commit it built (pushed with the workflow's
     token) and publishes. Use this where only a branch can be pushed, such as a cloud agent
     session.
   - Or tag and push by hand: `git tag -a v<version> -m "stupid-app <version>" && git push origin v<version>`,
     and the same with `linux-v<version>`.
5. Watch both (`gh run watch`) and fix any failure before announcing the release:
   - `version` fails unless the tag carries `StupidApp.productVersion`.
   - `macos` (Release) builds `stupid-app` and `stupid-app-gui` with `swift build -c release` on the
     `xcode-27` runner (Xcode 27.0, `/Applications/Xcode_27.app`) and checks the reported
     version.
   - `linux` (Release Linux) builds in the `swift:6.4.2-noble` container (Ubuntu 24.04, Swift 6.4.2),
     once for x86_64 on `ubuntu-24.04` and once for aarch64 on `ubuntu-24.04-arm`; `publish` needs both:
     `swift build -c release --static-swift-stdlib --product stupid-app` and, in
     `Tools/StupidAppMacros`, `swift build -c release --static-swift-stdlib`. The tarball holds
     `stupid-app`, `stupid-app-macros`, `THIRD_PARTY_NOTICES.md` and the vendored
     swift-foundation licence
     (`Tools/StupidAppMacros/Sources/VendoredFoundationMacros/LICENSE.md`, as
     `swift-foundation-LICENSE.md`).
   - `linux-musl` (Release Linux, experimental) runs `scripts/build-linux-musl.sh` in the same
     container on an arm64 runner, then `scripts/check-linux-musl.sh` in `alpine:3.24`. The script
     pins the Static Linux SDK and OpenSSL by SHA-256; the SDK must be the toolchain's own version,
     so move both together. If this job fails, `publish` warns and releases without its package.
   - `publish` creates the GitHub release with **versionless asset names** and their SHA-256
     in the notes: `stupid-app-macos-arm64`, `stupid-app-gui-macos-arm64` and
     `THIRD_PARTY_NOTICES.md` for macOS, `stupid-app-linux-x86_64.tar.gz`,
     `stupid-app-linux-aarch64.tar.gz`, `stupid-app-linux-aarch64-musl.tar.gz` and `THIRD_PARTY_NOTICES.md` for Linux. It fails if the release already exists. Only the macOS
     release is GitHub's latest, since the macOS downloads come from `releases/latest`.
   - Release Linux's `publish` then uploads each package to stupid simulator's store under
     `packages/` (`scripts/cloud-setup.sh` installs `packages/stupid-app-linux-x86_64.tar.gz`), purges those URLs from Cloudflare's cache and
     checks each public URL's SHA-256 matches its asset. It needs the repository secrets `STUPIDSIM_STORE_URL`, `STUPIDSIM_STORE_KEY_ID`,
     `STUPIDSIM_STORE_SECRET` (the store writer key) and `CLOUDFLARE_CACHE_PURGE_TOKEN` (Zone
     Read and Cache Purge on `stupidtech.net`), and fails loudly when one is missing.
   - A manual run without `publish` only builds, on any branch. With `publish` it runs on
     `main` only, fails before building if its tag already exists, and creates the tag only
     after the build passes, just before the release.

   The README install commands use
   `releases/latest/download/stupid-app-macos-arm64` and
   `releases/latest/download/stupid-app-gui-macos-arm64`; because the asset names carry
   no version, the `latest` download keeps working across releases without editing the
   README. The Linux install command uses the store's public URLs, which always hold the last
   published packages. Keep the asset names stable on every release.
6. Update the local installation from the published release assets using an atomic
   replacement, then verify both the reported version and checksum. Download each asset
   to a sibling `.new` path, set it executable, verify it before replacement, and only
   then rename it over `~/.local/bin/stupid-app` (and `~/.local/bin/stupid-app-gui`):

   ```bash
   curl -fL https://github.com/stephancill/stupid-app-cli/releases/latest/download/stupid-app-macos-arm64 \
     -o ~/.local/bin/stupid-app.new
   chmod 755 ~/.local/bin/stupid-app.new
   ~/.local/bin/stupid-app.new --version
   shasum -a 256 ~/.local/bin/stupid-app.new
   mv ~/.local/bin/stupid-app.new ~/.local/bin/stupid-app
   curl -fL https://github.com/stephancill/stupid-app-cli/releases/latest/download/stupid-app-gui-macos-arm64 \
     -o ~/.local/bin/stupid-app-gui.new
   chmod 755 ~/.local/bin/stupid-app-gui.new
   shasum -a 256 ~/.local/bin/stupid-app-gui.new
   mv ~/.local/bin/stupid-app-gui.new ~/.local/bin/stupid-app-gui
   stupid-app --version
   shasum -a 256 ~/.local/bin/stupid-app ~/.local/bin/stupid-app-gui
   ```

   Confirm the installed checksums match the assets built and uploaded in step 5.

The bundled CLI skill (`skills/stupid-app-cli/`) ships with the CLI binary
(`skills/stupid-app-cli/` documents the command surface via `references/commands.md`);
verify any surface change with the skill-creator validation before releasing.

## External References

The native device transport reimplements the CoreDevice/USBMux protocols in Swift (see `Sources/DeviceKit/`); `pymobiledevice3` is consulted only as a reference, never invoked at runtime. The engineering handover lists the currently relevant xtool, App Store release, App Store Connect, and `apple-codesign` references. Consult those sources when changing corresponding behavior, but verify current source and API schemas because external implementations evolve.

When copying or adapting source, preserve license requirements and record provenance in the implementation notes and repository notices.
