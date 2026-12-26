import Foundation
import ProjectCore
import SDKCore

/// Builds the configured application and assembles an unsigned `.app` bundle. Adapted
/// from the reference packer design with the known weaknesses corrected:
///
/// - The real SDK version (not the deployment target) is injected as the linker
///   `-platform_version` SDK field.
/// - Tools resolve through injected configuration rather than hard-coded paths.
/// - Unsupported resources are rejected during planning, never silently copied.
/// - Ephemeral build output and persistent bundle output are separate roots.
/// - Synthetic packages and SwiftPM scratch data persist across invocations.
///
/// The SDK input is host-mode-selected: when a usable Xcode with an iPhoneOS SDK is
/// present, build in place through Xcode's `swift`, its iPhoneOS SDK, and its own
/// linker; otherwise build through the imported `stupid-app` artifact bundle.
public enum SDKInput: Sendable, Equatable {
  case importedBundle(sdkID: String)
  case xcodeInPlace(XcodeInstallation)
}

/// Build-system Info.plist provenance keys injected from either the SDK export
/// manifest (imported bundle) or Xcode's own metadata (Xcode in place).
/// `BuildMachineOSBuild` is never emitted.
public struct BuildSystemMetadata: Sendable, Equatable {
  public var iphoneosSDKVersion: String
  public var iphoneosSDKBuild: String?
  public var xcodeVersion: String
  public var xcodeBuild: String

  public init(
    iphoneosSDKVersion: String,
    iphoneosSDKBuild: String? = nil,
    xcodeVersion: String,
    xcodeBuild: String
  ) {
    self.iphoneosSDKVersion = iphoneosSDKVersion
    self.iphoneosSDKBuild = iphoneosSDKBuild
    self.xcodeVersion = xcodeVersion
    self.xcodeBuild = xcodeBuild
  }
}

public struct Packer: Sendable {
  public var projectRoot: URL
  public var plan: BuildPlan
  public var config: AppConfig
  public var swiftPath: String
  public var targetTriple: String
  public var sdkID: String
  public var sdkInput: SDKInput
  public var sdkVersion: @Sendable () throws -> String
  public var buildConfiguration: BuildConfiguration
  public var buildCacheRoot: URL
  public var builderCacheRoot: URL

  public init(
    projectRoot: URL,
    plan: BuildPlan,
    config: AppConfig,
    swiftPath: String = "swift",
    targetTriple: String = "arm64-apple-ios",
    sdkID: String = "stupid-app-ios",
    sdkInput: SDKInput? = nil,
    sdkVersion: (@Sendable () throws -> String)? = nil,
    buildConfiguration: BuildConfiguration = .debug,
    buildCacheRoot: URL? = nil,
    builderCacheRoot: URL? = nil
  ) {
    self.projectRoot = projectRoot
    self.plan = plan
    self.config = config
    self.swiftPath = swiftPath
    self.targetTriple = targetTriple
    self.sdkID = sdkID
    let input = sdkInput ?? .importedBundle(sdkID: sdkID)
    self.sdkInput = input
    if let sdkVersion {
      self.sdkVersion = sdkVersion
    } else {
      switch input {
      case .xcodeInPlace(let installation):
        let platform = plan.platform
        self.sdkVersion = { @Sendable in try installation.sdk(for: platform).version }
      case .importedBundle(let sdkID):
        let resolvedSDKID = sdkID
        let resolvedTriple = targetTriple
        let resolvedSwift = swiftPath
        self.sdkVersion = { @Sendable in
          try SDKVersion.resolve(
            sdkID: resolvedSDKID, targetTriple: resolvedTriple, swiftPath: resolvedSwift)
        }
      }
    }
    self.buildConfiguration = buildConfiguration
    self.buildCacheRoot =
      buildCacheRoot
      ?? projectRoot.appendingPathComponent(
        ".build/stupid-app", isDirectory: true)
    self.builderCacheRoot = builderCacheRoot ?? Self.defaultBuilderCacheRoot(for: projectRoot)
  }

  // MARK: - Orchestration

  /// Builds the configured application and assembles an unsigned `.app` bundle,
  /// including any configured extensions as `PlugIns/<product>.appex` nested bundles.
  /// Returns the `.app` bundle URL.
  public func pack() throws -> URL {
    try checkSwiftMatchesImportedSDK()
    let sdkVersion = try self.sdkVersion()
    let session = FileManager.default.temporaryDirectory.appendingPathComponent(
      "stupid-app-build-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: session) }

    // Build the app product and assemble the unsigned .app.
    let appBuildDir = try buildProduct(
      plan.product, isExtension: false, sdkVersion: sdkVersion)
    let appDir = session.appendingPathComponent("\(plan.product).app", isDirectory: true)
    try FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
    try assembleApp(into: appDir, fromBuildBin: appBuildDir)

    let intentsToolchain = try appIntentsToolchain()
    // A declared checked-in metadata directory is authoritative; metadata is generated only
    // for a bundle that doesn't supply one.
    if let checkedIn = plan.appIntentsMetadata {
      try copyAppIntentsMetadata(checkedIn, into: appDir)
    } else {
      try AppIntentsMetadata.generate(
        binDirectory: appBuildDir,
        modules: plan.moduleNames,
        bundleDirectory: appDir,
        toolchain: intentsToolchain
      )
    }

    // Build and assemble each configured extension into PlugIns/<product>.appex.
    if !plan.extensions.isEmpty {
      let pluginsDir = appDir.appendingPathComponent("PlugIns", isDirectory: true)
      try FileManager.default.createDirectory(at: pluginsDir, withIntermediateDirectories: true)
      for extensionPlan in plan.extensions {
        let extensionBuildDir = try buildProduct(
          extensionPlan.product, isExtension: true, sdkVersion: sdkVersion)
        let appexDir = pluginsDir.appendingPathComponent(
          "\(extensionPlan.product).appex", isDirectory: true)
        try FileManager.default.createDirectory(at: appexDir, withIntermediateDirectories: true)
        try assembleAppex(
          into: appexDir, fromBuildBin: extensionBuildDir, extensionPlan: extensionPlan)
        if extensionPlan.appIntentsMetadata == nil {
          try AppIntentsMetadata.generate(
            binDirectory: extensionBuildDir,
            modules: extensionPlan.moduleNames,
            bundleDirectory: appexDir,
            toolchain: intentsToolchain
          )
        }
      }
    }

    // Move the assembled app to a deterministic output location under the build
    // root so calling code owns a stable path without the UUID scratch segment.
    let outputRoot = projectRoot.appendingPathComponent(
      ".build/\(targetTriple)/\(buildConfiguration.rawValue)", isDirectory: true)
    try FileManager.default.createDirectory(at: outputRoot, withIntermediateDirectories: true)
    let output = outputRoot.appendingPathComponent("\(plan.product).app", isDirectory: true)
    try? FileManager.default.removeItem(at: output)
    try FileManager.default.moveItem(at: appDir, to: output)
    return output
  }

  /// An imported SDK's module interfaces were written by the exporting Xcode's Swift; an
  /// older or newer compiler rebuilds every SDK module from them, which is extremely slow
  /// (a project's `.swift-version` pinning another toolchain did this), or fails. Refuse
  /// a mismatched major.minor before building, as `sdk import` does.
  private func checkSwiftMatchesImportedSDK() throws {
    guard case .importedBundle(let sdkID) = sdkInput,
      let bundle = try SDKVersion.installedBundle(
        sdkID: sdkID, targetTriple: targetTriple, swiftPath: swiftPath),
      let data = try? Data(contentsOf: bundle.appendingPathComponent("sdk-manifest.json"))
    else { return }
    let manifest = try SDKManifest.decode(data)
    let host = try HostInfo.detect(swiftPath: swiftPath)
    guard host.swiftMajor == manifest.swiftCompiler.major,
      host.swiftMinor == manifest.swiftCompiler.minor
    else {
      throw BuildError.swiftVersionMismatch(
        sdk: sdkID, sdkSwift: manifest.swiftCompiler.version,
        host: "\(host.swiftMajor).\(host.swiftMinor)")
    }
  }

  /// Builds one SwiftPM library product (the app or an extension) through a synthetic
  /// executable package and returns its build output directory. Extension products link
  /// with the `_NSExtensionMain` entry point and `libextension`, as the App Store
  /// requires.
  private func buildProduct(
    _ product: String, isExtension: Bool, sdkVersion: String
  ) throws -> URL {
    let builderDir = builderDirectory(for: product)
    let scratch = buildScratchDirectory(for: product)
    try Self.invalidateScratchIfPackageLayoutChanged(
      scratch, packageLayoutHash: Self.scratchLayoutKey(plan.packageLayoutHash))
    try writeSyntheticPackage(
      into: builderDir, product: product, sdkVersion: sdkVersion, isExtension: isExtension)
    try Self.copyResolvedFile(from: projectRoot, to: builderDir)
    try build(builderDir: builderDir, scratch: scratch)
    try Self.recordPackageLayout(Self.scratchLayoutKey(plan.packageLayoutHash), in: scratch)
    return
      scratch
      .appendingPathComponent(targetTriple, isDirectory: true)
      .appendingPathComponent(buildConfiguration.rawValue, isDirectory: true)
  }

  func builderDirectory(for product: String) -> URL {
    builderCacheRoot
      .appendingPathComponent(targetTriple, isDirectory: true)
      .appendingPathComponent("\(product)-builder", isDirectory: true)
  }

  func buildScratchDirectory(for product: String) -> URL {
    buildCacheRoot
      .appendingPathComponent("scratch", isDirectory: true)
      .appendingPathComponent(targetTriple, isDirectory: true)
      .appendingPathComponent(product, isDirectory: true)
  }

  /// Build features that change compiler invocations must invalidate a cached scratch so
  /// the new invocation actually runs. `const-values-v3` enables App Intents const-value
  /// emission with the required const-gather protocol list, with or without Xcode.
  static let buildFeaturesKey = "const-values-v3"

  static func scratchLayoutKey(_ packageLayoutHash: String) -> String {
    "\(packageLayoutHash):\(buildFeaturesKey)"
  }

  static func invalidateScratchIfPackageLayoutChanged(
    _ scratch: URL, packageLayoutHash: String
  ) throws {
    guard FileManager.default.fileExists(atPath: scratch.path) else { return }
    let marker = scratch.appendingPathComponent(".stupid-app-package-layout")
    let cachedHash = try? String(contentsOf: marker, encoding: .utf8)
    if cachedHash != packageLayoutHash {
      try FileManager.default.removeItem(at: scratch)
    }
  }

  static func recordPackageLayout(_ packageLayoutHash: String, in scratch: URL) throws {
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    try Data(packageLayoutHash.utf8).write(
      to: scratch.appendingPathComponent(".stupid-app-package-layout"), options: .atomic)
  }

  private static func defaultBuilderCacheRoot(for projectRoot: URL) -> URL {
    let userCache =
      FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
      ?? FileManager.default.temporaryDirectory
    let canonicalProjectPath = projectRoot.standardizedFileURL.resolvingSymlinksInPath().path
    let projectKey = SHA256.hex(data: Data(canonicalProjectPath.utf8)).prefix(16)
    return
      userCache
      .appendingPathComponent("stupid-app/builders", isDirectory: true)
      .appendingPathComponent(String(projectKey), isDirectory: true)
  }

  // MARK: - Synthetic package

  private func writeSyntheticPackage(
    into packageDir: URL, product: String, sdkVersion: String, isExtension: Bool
  ) throws {
    try FileManager.default.createDirectory(at: packageDir, withIntermediateDirectories: true)

    let targetName = "\(product)-App"
    let sourcesDir = packageDir.appendingPathComponent("Sources/\(targetName)", isDirectory: true)
    try FileManager.default.createDirectory(at: sourcesDir, withIntermediateDirectories: true)

    // An empty C source ensures SwiftPM emits the wrapper executable target.
    try Self.writeGeneratedFile(Data(), to: sourcesDir.appendingPathComponent("stub.c"))

    let linkerFlags = Self.linkerSettings(
      deploymentTarget: plan.deploymentTarget,
      sdkVersion: sdkVersion,
      platformName: plan.platform.linkerPlatformName,
      isExtension: isExtension
    )
    let rootPackageIdentity = Self.packageIdentity(for: projectRoot)
    let package = """
      // swift-tools-version: 6.0
      import PackageDescription
      let package = Package(
          name: "\(product)-Builder",
          platforms: [
              .\(plan.platform.packageDescriptionPlatform)("\(plan.deploymentTarget)")
          ],
          dependencies: [
              .package(path: "\(projectRoot.path)")
          ],
          targets: [
              .executableTarget(
                  name: "\(targetName)",
                  dependencies: [
                      .product(name: "\(product)", package: "\(rootPackageIdentity)"),
                  ],
                  linkerSettings: \(linkerFlags)
              )
          ]
      )
      """
    try Self.writeGeneratedFile(
      Data(package.utf8), to: packageDir.appendingPathComponent("Package.swift"))
  }

  /// The builder depends on the project by path, and SwiftPM ignores a dependency's
  /// `Package.resolved`, so the project's pins are copied in for the builder to build
  /// exactly the versions the project resolved (the build disables automatic resolution).
  /// A project without one leaves the builder without one.
  static func copyResolvedFile(from projectRoot: URL, to builderDir: URL) throws {
    let destination = builderDir.appendingPathComponent("Package.resolved")
    guard let pins = try? Data(contentsOf: projectRoot.appendingPathComponent("Package.resolved"))
    else {
      try? FileManager.default.removeItem(at: destination)
      return
    }
    try writeGeneratedFile(pins, to: destination)
  }

  /// Modules whose Apple macro plugins are macOS-only and that stupid-app-macros serves.
  static let macroPluginModules = "SwiftUIMacros,SwiftDataMacros,PreviewsMacros,FoundationMacros"

  /// `stupid-app-macros`, from `$STUPID_APP_MACROS` or beside the running `stupid-app`.
  static func macroPlugin() throws -> URL {
    if let override = ProcessInfo.processInfo.environment["STUPID_APP_MACROS"] {
      let url = URL(fileURLWithPath: override)
      guard FileManager.default.isExecutableFile(atPath: url.path) else {
        throw BuildError.macroPluginMissing(url.path)
      }
      return url
    }
    // The running binary itself (/proc/self/exe on Linux), not argv[0], which is a bare
    // name when stupid-app was found on PATH.
    let executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
      .resolvingSymlinksInPath()
    let candidate = executable.deletingLastPathComponent().appendingPathComponent("stupid-app-macros")
    guard FileManager.default.isExecutableFile(atPath: candidate.path) else {
      throw BuildError.macroPluginMissing(candidate.path)
    }
    return candidate
  }

  static func writeGeneratedFile(_ data: Data, to destination: URL) throws {
    if let existing = try? Data(contentsOf: destination), existing == data {
      return
    }
    try data.write(to: destination)
  }

  static func packageIdentity(for packageRoot: URL) -> String {
    let name = packageRoot.standardizedFileURL.lastPathComponent
    return name.lowercased().hasSuffix(".git")
      ? String(name.dropLast(4)).lowercased()
      : name.lowercased()
  }

  /// Build configuration inline; SwiftPM location is per-package, so the builder dir
  /// and scratch are passed explicitly.
  private func build(builderDir: URL, scratch: URL) throws {
    let swift: String
    var arguments: [String]
    switch sdkInput {
    case .xcodeInPlace(let installation):
      // Xcode in place: build against Xcode's SDK with Xcode's toolchain `swift` and
      // Xcode's own linker. The explicit `--sdk`/`--triple` replace the `--swift-sdk`
      // bundle so no artifact SDK is registered or materialized.
      let sdkURL = try installation.sdk(for: plan.platform).url
      swift = installation.toolchainSwiftURL.path
      arguments = [
        "build",
        "--package-path", builderDir.path,
        "--scratch-path", scratch.path,
        "--configuration", buildConfiguration.rawValue,
        "--sdk", sdkURL.path,
        "--triple", targetTriple,
        "--build-system", "native",
        "--disable-automatic-resolution",
      ]
    case .importedBundle(let sdkID):
      swift = HostInfo.resolveExecutable(swiftPath)
      arguments = [
        "build",
        "--package-path", builderDir.path,
        "--scratch-path", scratch.path,
        "--configuration", buildConfiguration.rawValue,
        "--swift-sdk", sdkID,
        "--build-system", "native",
        "--disable-automatic-resolution",
        // Xcode's iOS SDK expands `@State`, `@Entry`, `@Model` and `#Preview` through macro
        // plugins it ships only as macOS binaries; stupid-app-macros implements them.
        "-Xswiftc", "-load-plugin-executable",
        "-Xswiftc", "\(try Self.macroPlugin().path)#\(Self.macroPluginModules)",
      ]
    }

    // Emit the const-values App Intents metadata generation consumes. Xcode enables
    // const-value emission and supplies the protocol list by default; SwiftPM does
    // neither, and without both no App Intents declarations are found.
    let constGatherProtocols = buildCacheRoot.appendingPathComponent(
      "appintents-const-gather-protocols.json")
    try FileManager.default.createDirectory(
      at: buildCacheRoot, withIntermediateDirectories: true)
    try AppIntentsMetadata.writeConstGatherProtocolsFile(to: constGatherProtocols)
    arguments += [
      "-Xswiftc", "-emit-const-values",
      "-Xswiftc", "-Xfrontend",
      "-Xswiftc", "-const-gather-protocols-file",
      "-Xswiftc", "-Xfrontend",
      "-Xswiftc", constGatherProtocols.path,
    ]

    var environment = ProcessInfo.processInfo.environment
    environment["SDKROOT"] = nil

    // Kept whole so progress lines can't push compiler errors out of the retained tail.
    let result = try ProcessRunner.run(
      executable: swift,
      arguments: arguments,
      environment: environment,
      configuration: .init(maxOutputBytes: 8_000_000)
    )
    guard result.succeeded else {
      throw BuildError.processingFailed("swift build", Self.swiftBuildFailure(result))
    }
  }

  /// A failed `swift build`'s diagnostics without SwiftPM's `[n/m] …` progress lines,
  /// keeping the last `maxBytes`.
  static func swiftBuildFailure(_ result: ProcessRunner.Result, maxBytes: Int = 20_000) -> String {
    let lines = result.failureOutput.split(separator: "\n", omittingEmptySubsequences: false)
      .filter { line in
        guard line.first == "[", let close = line.firstIndex(of: "]") else { return true }
        let counter = line[line.index(after: line.startIndex)..<close].split(separator: "/")
        return !(counter.count == 2 && counter.allSatisfy { $0.allSatisfy(\.isNumber) })
      }
    let text = lines.joined(separator: "\n")
    guard text.utf8.count > maxBytes else { return text }
    return "[earlier output truncated]\n" + String(decoding: text.utf8.suffix(maxBytes), as: UTF8.self)
  }

  // MARK: - Assembly

  private func assembleApp(into appDir: URL, fromBuildBin binDir: URL) throws {
    // Executable: <product>-App target in the bin dir becomes <product> in the app.
    let executable = binDir.appendingPathComponent("\(plan.product)-App")
    guard FileManager.default.fileExists(atPath: executable.path) else {
      throw BuildError.processingFailed(
        "app assembly", "Expected executable at \(binDir.path) but it is missing.")
    }
    try FileManager.default.copyItem(
      at: executable, to: appDir.appendingPathComponent(plan.product))

    // Resource bundles from SwiftPM build output.
    for resource in plan.resources {
      switch resource {
      case .bundle(let package, let target):
        try Self.copyResourceBundle(
          package: package, target: target, from: binDir, into: appDir, phase: "app assembly")
      case .library(let name):
        let dylib = binDir.appendingPathComponent("lib\(name).dylib")
        guard FileManager.default.fileExists(atPath: dylib.path) else {
          throw BuildError.processingFailed(
            "app assembly", "Expected dynamic library lib\(name).dylib but it is missing.")
        }
        let frameworksDir = appDir.appendingPathComponent("Frameworks", isDirectory: true)
        try FileManager.default.createDirectory(
          at: frameworksDir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
          at: dylib, to: frameworksDir.appendingPathComponent("lib\(name).dylib"))
      case .framework(let target, let location):
        try Self.embedFramework(
          target: target, location: location,
          scratch: buildScratchDirectory(for: plan.product), platform: plan.platform,
          into: appDir)
      case .root(let source):
        let sourceURL = projectRoot.appendingPathComponent(source)
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
          throw BuildError.unsupportedResource(source)
        }
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: sourceURL.path, isDirectory: &isDir)
        if isDir.boolValue {
          try Self.copyTree(
            from: sourceURL, to: appDir.appendingPathComponent(sourceURL.lastPathComponent))
        } else {
          try FileManager.default.copyItem(
            at: sourceURL, to: appDir.appendingPathComponent(sourceURL.lastPathComponent))
        }
      }
    }

    var tvosIconKeys: [String: Sendable] = [:]
    // Icon: generate the full App Store icon set from one square source PNG,
    // plus a compiled `Assets.car` so App Store Connect can resolve
    // `CFBundleIconName` for iOS 11+ SDK builds.
    if let iconPath = config.iconPath, plan.platform.os == .tvos {
      let iconURL = projectRoot.appendingPathComponent(iconPath)
      guard iconURL.pathExtension.lowercased() == "png" else {
        throw BuildError.unsupportedResource(iconPath)
      }
      tvosIconKeys = try TVOSIconCatalog.compile(
        sourceURL: iconURL, outputDirectory: appDir, platform: plan.platform,
        deploymentTarget: plan.deploymentTarget, sdkInput: sdkInput)
    } else if let iconPath = config.iconPath {
      let iconURL = projectRoot.appendingPathComponent(iconPath)
      guard iconURL.pathExtension.lowercased() == "png" else {
        throw BuildError.unsupportedResource(iconPath)
      }
      try IconGenerator.generate(sourceURL: iconURL, outputDirectory: appDir)
      try AssetCatalogWriter.generate(sourceURL: iconURL, outputDirectory: appDir)
    }

    // Merged Info.plist.
    var info = plan.infoPlist
    if plan.platform.os == .tvos {
      info.merge(tvosIconKeys) { _, icon in icon }
    } else if config.iconPath != nil {
      Self.injectIconKeys(into: &info)
    }
    Self.injectBuildSystemKeys(
      into: &info, metadata: try resolveBuildSystemMetadata(), platform: plan.platform)
    let infoData = try PropertyListSerialization.data(
      fromPropertyList: info, format: .xml, options: 0)
    try infoData.write(to: appDir.appendingPathComponent("Info.plist"))
  }

  /// Copies SwiftPM's `<Package>_<Target>.bundle` to the bundle root, where the generated
  /// `Bundle.module` accessor looks it up on iOS. A target that declares resources must
  /// produce this bundle, so a missing one fails the build instead of being skipped.
  static func copyResourceBundle(
    package: String, target: String, from binDir: URL, into bundleDir: URL, phase: String
  ) throws {
    let name = "\(package)_\(target).bundle"
    let source = binDir.appendingPathComponent(name, isDirectory: true)
    guard FileManager.default.fileExists(atPath: source.path) else {
      throw BuildError.processingFailed(
        phase,
        "Target '\(target)' declares resources but SwiftPM produced no \(name) in "
          + "\(binDir.path). Check the target's resources declaration and rebuild.")
    }
    let destination = bundleDir.appendingPathComponent(name, isDirectory: true)
    try? FileManager.default.removeItem(at: destination)
    try FileManager.default.copyItem(at: source, to: destination)
  }

  private func assembleAppex(
    into appexDir: URL, fromBuildBin binDir: URL, extensionPlan: ExtensionPlan
  ) throws {
    // Executable: <product>-App target in the bin dir becomes <product> in the appex.
    let executable = binDir.appendingPathComponent("\(extensionPlan.product)-App")
    guard FileManager.default.fileExists(atPath: executable.path) else {
      throw BuildError.processingFailed(
        "extension assembly", "Expected executable at \(binDir.path) but it is missing.")
    }
    try FileManager.default.copyItem(
      at: executable, to: appexDir.appendingPathComponent(extensionPlan.product))

    // Resource bundles and raw resources from the extension's SwiftPM output.
    for resource in extensionPlan.resources {
      switch resource {
      case .bundle(let package, let target):
        try Self.copyResourceBundle(
          package: package, target: target, from: binDir, into: appexDir,
          phase: "extension assembly")
      case .library(let name):
        let dylib = binDir.appendingPathComponent("lib\(name).dylib")
        guard FileManager.default.fileExists(atPath: dylib.path) else {
          throw BuildError.processingFailed(
            "extension assembly", "Expected dynamic library lib\(name).dylib but it is missing.")
        }
        let frameworksDir = appexDir.appendingPathComponent("Frameworks", isDirectory: true)
        try FileManager.default.createDirectory(
          at: frameworksDir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
          at: dylib, to: frameworksDir.appendingPathComponent("lib\(name).dylib"))
      case .framework(let target, let location):
        // A static archive links into the extension; only an embedded framework is refused.
        let xcframework = try Self.xcframeworkURL(
          target: target, location: location,
          scratch: buildScratchDirectory(for: extensionPlan.product))
        let slice = try XCFrameworkSlice.select(
          xcframework: xcframework, platform: plan.platform, targetName: target)
        guard slice.kind == .staticArchive else {
          throw BuildError.unsupportedBinaryTarget(
            target,
            "extension '\(extensionPlan.product)' links it as a dynamic framework, and only the app can embed dynamic frameworks so far"
          )
        }
      case .root(let source):
        let sourceURL = projectRoot.appendingPathComponent(source)
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
          throw BuildError.unsupportedResource(source)
        }
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: sourceURL.path, isDirectory: &isDir)
        if isDir.boolValue {
          try Self.copyTree(
            from: sourceURL, to: appexDir.appendingPathComponent(sourceURL.lastPathComponent))
        } else {
          try FileManager.default.copyItem(
            at: sourceURL, to: appexDir.appendingPathComponent(sourceURL.lastPathComponent))
        }
      }
    }

    // Pack a declared App Intents metadata directory at the appex root
    // (e.g. WidgetMetadata/Metadata.appintents), preserving the leaf name.
    if let appIntentsMetadata = extensionPlan.appIntentsMetadata {
      try copyAppIntentsMetadata(appIntentsMetadata, into: appexDir)
    }

    // Merged Info.plist.
    var info = extensionPlan.infoPlist
    Self.injectBuildSystemKeys(
      into: &info, metadata: try resolveBuildSystemMetadata(), platform: plan.platform)
    let infoData = try PropertyListSerialization.data(
      fromPropertyList: info, format: .xml, options: 0)
    try infoData.write(to: appexDir.appendingPathComponent("Info.plist"))
  }

  static func injectIconKeys(into info: inout [String: Sendable]) {
    info["CFBundleIconName"] = "AppIcon"
    let phonePrimaryIcon: [String: Sendable] = [
      "CFBundleIconFiles": ["Icon-20", "Icon-29", "Icon-40", "Icon-60"],
      "CFBundleIconName": "AppIcon",
    ]
    let padPrimaryIcon: [String: Sendable] = [
      "CFBundleIconFiles": ["Icon-20", "Icon-29", "Icon-40", "Icon-76", "Icon-83.5"],
      "CFBundleIconName": "AppIcon",
    ]
    info["CFBundleIcons"] = ["CFBundlePrimaryIcon": phonePrimaryIcon]
    info["CFBundleIcons~ipad"] = ["CFBundlePrimaryIcon": padPrimaryIcon]
  }

  /// Copies a project's checked-in `Metadata.appintents` to a bundle's root.
  private func copyAppIntentsMetadata(_ path: String, into bundleDir: URL) throws {
    let sourceURL = projectRoot.appendingPathComponent(path)
    guard FileManager.default.fileExists(atPath: sourceURL.path) else {
      throw BuildError.unsupportedResource(path)
    }
    try Self.copyTree(
      from: sourceURL, to: bundleDir.appendingPathComponent(sourceURL.lastPathComponent))
  }

  /// The Xcode tools that generate App Intents metadata, or `nil` for imported-SDK builds,
  /// which write it without them.
  private func appIntentsToolchain() throws -> AppIntentsMetadata.Toolchain? {
    guard case .xcodeInPlace(let installation) = sdkInput else { return nil }
    let sdkRoot = try installation.sdk(for: plan.platform).url
    return AppIntentsMetadata.Toolchain(
      processorURL: installation.toolchainBinDirectory
        .appendingPathComponent("appintentsmetadataprocessor"),
      toolchainDirectory: installation.toolchainBinDirectory
        .deletingLastPathComponent()
        .deletingLastPathComponent(),
      sdkRoot: sdkRoot,
      xcodeVersion: Self.numericXcodeVersion(installation.version),
      platformFamily: plan.platform.os.displayName,
      deploymentTarget: plan.deploymentTarget,
      targetTriple: appIntentsTargetTriple()
    )
  }

  private func appIntentsTargetTriple() -> String {
    plan.platform.tripleWithVersion(plan.deploymentTarget)
  }

  /// Resolves the build-system provenance used by App Store Connect. The imported
  /// bundle reads the installed SDK bundle's `sdk-manifest.json`; Xcode in place reads
  /// Xcode's metadata directly. A resolution failure is fatal because the resulting
  /// IPA would otherwise be rejected during processing.
  private func resolveBuildSystemMetadata() throws -> BuildSystemMetadata {
    switch sdkInput {
    case .xcodeInPlace(let installation):
      let sdk = try installation.sdk(for: plan.platform)
      return BuildSystemMetadata(
        iphoneosSDKVersion: sdk.version,
        iphoneosSDKBuild: sdk.build,
        xcodeVersion: installation.version,
        xcodeBuild: installation.build
      )
    case .importedBundle(let sdkID):
      guard
        let bundle = try SDKVersion.installedBundle(
          sdkID: sdkID,
          targetTriple: targetTriple,
          swiftPath: swiftPath
        )
      else {
        throw BuildError.processingFailed(
          "sdk manifest", "The installed Swift SDK bundle could not be located.")
      }
      let manifestURL = bundle.appendingPathComponent("sdk-manifest.json")
      guard let data = try? Data(contentsOf: manifestURL) else {
        throw BuildError.processingFailed(
          "sdk manifest", "The installed SDK bundle has no sdk-manifest.json.")
      }
      let manifest = try SDKManifest.decode(data)
      return BuildSystemMetadata(
        iphoneosSDKVersion: manifest.iphoneosSDKVersion,
        iphoneosSDKBuild: manifest.iphoneosSDKBuild,
        xcodeVersion: manifest.sourceXcode.version,
        xcodeBuild: manifest.sourceXcode.build
      )
    }
  }

  /// Injects the build-system keys App Store Connect requires: `DTPlatformName`,
  /// `DTPlatformVersion`, `DTPlatformBuild`, `DTSDKName`, `DTSDKBuild`, `DTXcode`,
  /// `DTXcodeBuild`, and `DTCompiler`. Values come from the source toolchain so the
  /// IPA records the real build. `DTPlatformBuild`/`DTSDKBuild` carry the SDK build
  /// number; App Store Connect uses them to identify the SDK, so they are emitted
  /// whenever the toolchain records an SDK build.
  static func injectBuildSystemKeys(
    into info: inout [String: Sendable],
    metadata: BuildSystemMetadata,
    platform: TargetPlatform = .device
  ) {
    info["DTPlatformName"] = platform.sdkPlatformName
    info["DTPlatformVersion"] = metadata.iphoneosSDKVersion
    info["DTSDKName"] = "\(platform.sdkPlatformName)\(metadata.iphoneosSDKVersion)"
    if let sdkBuild = metadata.iphoneosSDKBuild {
      info["DTPlatformBuild"] = sdkBuild
      info["DTSDKBuild"] = sdkBuild
    }
    info["DTXcode"] = Self.numericXcodeVersion(metadata.xcodeVersion)
    info["DTXcodeBuild"] = metadata.xcodeBuild
    info["DTCompiler"] = "com.apple.compilers.llvm.clang.1_0"
    info["BuildMachineOSBuild"] = nil
  }

  /// Converts an Xcode version like "26.6" to the numeric form App Store Connect
  /// records. Xcode stamps `DTXcode` as `major*100 + minor*10 + patch`
  /// zero-padded to four digits (Xcode 6.1.1 -> "0611", Xcode 26.6 -> "2660").
  static func numericXcodeVersion(_ version: String) -> String {
    let parts = version.split(separator: ".").prefix(3).compactMap { Int($0) }
    guard let major = parts.first else { return "" }
    let minor = parts.indices.contains(1) ? parts[1] : 0
    let patch = parts.indices.contains(2) ? parts[2] : 0
    return String(format: "%04d", major * 100 + minor * 10 + patch)
  }

  static func xcframeworkURL(
    target: String, location: XCFrameworkLocation, scratch: URL
  ) throws -> URL {
    switch location {
    case .local(let url): return url
    case .remote(let packageIdentity):
      return try XCFrameworkSlice.remoteArtifact(
        scratch: scratch, packageIdentity: packageIdentity, targetName: target)
    }
  }

  /// Framework content only needed to compile against it; Xcode strips it when embedding too.
  static let frameworkBuildOnlyEntries: Set<String> = [
    "Headers", "PrivateHeaders", "Modules", "_CodeSignature",
  ]

  /// Copies a binary target's dynamic framework for `platform` into
  /// `<bundle>/Frameworks/<Name>.framework`, without its headers, module map, or previous
  /// signature, and with its executable thinned to arm64. Signing re-signs it before the
  /// bundle. A remote binary target that turns out to be a static archive embeds nothing.
  static func embedFramework(
    target: String, location: XCFrameworkLocation, scratch: URL, platform: TargetPlatform,
    into bundleDir: URL
  ) throws {
    let xcframework = try xcframeworkURL(target: target, location: location, scratch: scratch)
    let slice = try XCFrameworkSlice.select(
      xcframework: xcframework, platform: platform, targetName: target)
    guard slice.kind == .dynamicFramework else { return }

    let source = slice.url
    let entries = try FileManager.default.contentsOfDirectory(atPath: source.path)
    guard !entries.contains("Versions") else {
      throw BuildError.unsupportedBinaryTarget(
        target, "\(source.lastPathComponent) uses the versioned macOS framework layout")
    }
    let frameworksDir = bundleDir.appendingPathComponent("Frameworks", isDirectory: true)
    try FileManager.default.createDirectory(at: frameworksDir, withIntermediateDirectories: true)
    let destination = frameworksDir.appendingPathComponent(
      source.lastPathComponent, isDirectory: true)
    guard !FileManager.default.fileExists(atPath: destination.path) else {
      throw BuildError.unsupportedBinaryTarget(
        target, "another binary target already embeds \(source.lastPathComponent)")
    }
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    for entry in entries.sorted() where !frameworkBuildOnlyEntries.contains(entry) {
      let child = source.appendingPathComponent(entry)
      let values = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      if values.isDirectory == true, values.isSymbolicLink != true {
        try copyTree(from: child, to: destination.appendingPathComponent(entry, isDirectory: true))
      } else {
        try FileManager.default.copyItem(at: child, to: destination.appendingPathComponent(entry))
      }
    }

    guard
      let infoData = try? Data(contentsOf: destination.appendingPathComponent("Info.plist")),
      let info = try? PropertyListSerialization.propertyList(from: infoData, format: nil)
        as? [String: Any],
      let executableName = info["CFBundleExecutable"] as? String, !executableName.isEmpty,
      !executableName.contains("/"),
      let identifier = info["CFBundleIdentifier"] as? String, !identifier.isEmpty
    else {
      throw BuildError.unsupportedBinaryTarget(
        target,
        "\(source.lastPathComponent)/Info.plist lacks CFBundleExecutable or CFBundleIdentifier")
    }
    let executable = destination.appendingPathComponent(executableName)
    let binary = try MachOThinner.arm64(
      try Data(contentsOf: executable), name: "\(source.lastPathComponent)/\(executableName)")
    let machHeaderFileType = binary.withUnsafeBytes {
      $0.loadUnaligned(fromByteOffset: 12, as: UInt32.self).littleEndian
    }
    guard machHeaderFileType == 6 else {  // MH_DYLIB
      throw BuildError.unsupportedBinaryTarget(
        target, "\(source.lastPathComponent)/\(executableName) is not a dynamic library")
    }
    try binary.write(to: executable, options: .atomic)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: executable.path)
  }

  private static func copyTree(from source: URL, to destination: URL) throws {
    try FileManager.default.createDirectory(
      at: destination, withIntermediateDirectories: true)
    let contents = try FileManager.default.contentsOfDirectory(
      at: source,
      includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
      options: []
    )
    for child in contents {
      let values = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      if values.isSymbolicLink == true {
        let target = try FileManager.default.destinationOfSymbolicLink(atPath: child.path)
        guard !target.hasPrefix("/") else {
          throw ExportError.unexpectedSymlink(child.path)
        }
        try FileManager.default.createSymbolicLink(
          at: destination.appendingPathComponent(child.lastPathComponent),
          withDestinationURL: destination.appendingPathComponent(target)
        )
      } else if values.isDirectory == true {
        let dest = destination.appendingPathComponent(child.lastPathComponent, isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        try copyTree(from: child, to: dest)
      } else {
        try FileManager.default.copyItem(
          at: child, to: destination.appendingPathComponent(child.lastPathComponent))
      }
    }
  }

  private static func linkerSettings(
    deploymentTarget: String, sdkVersion: String, platformName: String, isExtension: Bool
  ) -> String {
    var flags: [String] = [
      "-Xlinker", "-platform_version", "-Xlinker", platformName,
      "-Xlinker", deploymentTarget, "-Xlinker", sdkVersion,
      "-Xlinker", "-rpath", "-Xlinker", "@executable_path/Frameworks",
    ]
    if isExtension {
      // App extensions must use the NSExtensionMain entry point and link the
      // extension runtime (libextension); the App Store rejects the default _main.
      flags += ["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"]
    }
    let flagItems = flags.map { "\"\($0)\"" }.joined(separator: ", ")
    let libraryLink = isExtension ? ",\n        .linkedLibrary(\"extension\")" : ""
    return
      """
      [
          .unsafeFlags([
              \(flagItems)
          ])\(libraryLink)
      ]
      """
  }
}

public enum BuildConfiguration: String, CaseIterable, Sendable {
  case debug
  case release
}
