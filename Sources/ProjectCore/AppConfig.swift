import Foundation
import Yams

/// The typed `stupid-app.yml` project configuration.
public struct AppConfig: Codable, Equatable, Sendable {
    /// Schema version. Version 1 is the only accepted value.
    public var version: Int
    /// The SwiftPM library product name that represents the application.
    public var product: String
    /// The exact bundle identifier, preserved verbatim.
    public var bundleID: String
    /// Minimum iOS deployment target, e.g. "17.0".
    public var deploymentTarget: String
    /// Source Info.plist path relative to the project root.
    public var infoPath: String
    /// Source entitlements plist path relative to the project root.
    public var entitlementsPath: String?
    /// Optional square PNG source icon, relative to the project root.
    public var iconPath: String?
    /// Optional explicit raw resources, relative to the project root.
    public var resources: [String]?
    /// Bundled app extensions (each becomes a `PlugIns/*.appex`).
    public var extensions: [ExtensionConfig]?
    /// Declared App Store Connect capability mappings for the app bundle. Each entry
    /// maps a source entitlement key to the portal capability type to enable.
    public var capabilities: [CapabilityConfig]?
    /// Optional iOS device family written into the built `UIDeviceFamily` for the app
    /// and every bundled extension. One of `iphone`, `ipad`, or `universal`; omitted
    /// means `universal` (iPhone and iPad). Use `iphone` for apps that should present
    /// the phone layout on iPad and on Apple silicon Mac.
    public var deviceFamily: String?
    /// Optional operating system the app targets: `ios` (default) or `tvos`. A tvOS app
    /// builds against the AppleTVOS SDKs, declares the Apple TV device family, and is
    /// provisioned with tvOS profiles; it cannot also set `deviceFamily`.
    public var platform: String?
    /// Optional path to a checked-in App Intents metadata directory
    /// (`AppMetadata/Metadata.appintents`), copied to the app's root instead of generating it.
    public var appIntentsMetadata: String?

    public init(
        version: Int,
        product: String,
        bundleID: String,
        deploymentTarget: String,
        infoPath: String,
        entitlementsPath: String? = nil,
        iconPath: String? = nil,
        resources: [String]? = nil,
        extensions: [ExtensionConfig]? = nil,
        capabilities: [CapabilityConfig]? = nil,
        deviceFamily: String? = nil,
        platform: String? = nil,
        appIntentsMetadata: String? = nil
    ) {
        self.version = version
        self.product = product
        self.bundleID = bundleID
        self.deploymentTarget = deploymentTarget
        self.infoPath = infoPath
        self.entitlementsPath = entitlementsPath
        self.iconPath = iconPath
        self.resources = resources
        self.extensions = extensions
        self.capabilities = capabilities
        self.deviceFamily = deviceFamily
        self.platform = platform
        self.appIntentsMetadata = appIntentsMetadata
    }

    /// The validated operating system, defaulting to `.ios` when omitted.
    public var resolvedPlatform: AppleOS {
        platform.flatMap(AppleOS.init(rawValue:)) ?? .ios
    }

    /// The validated device family, defaulting to `.universal` when omitted. `validate()`
    /// rejects any other value, so callers that decode through `AppConfig.decode` can
    /// rely on the resolved value.
    public var resolvedDeviceFamily: DeviceFamily {
        deviceFamily.flatMap(DeviceFamily.init(rawValue:)) ?? .universal
    }

    /// Decodes and fully validates a `stupid-app.yml` from data.
    public static func decode(_ data: Data) throws -> AppConfig {
        let config: AppConfig
        do {
            config = try ConfigYAMLDecoder.decode(AppConfig.self, from: data)
        } catch {
            throw ProjectError.malformedConfig(String(describing: error))
        }
        try config.validate()
        return config
    }

    /// Validates schema version, required fields, and path safety. All checks are
    /// performed without touching the filesystem so planning can reject bad input early.
    public func validate(projectRoot: String = ".") throws {
        guard version == 1 else {
            throw ProjectError.unsupportedVersion(version)
        }
        guard !product.isEmpty else {
            throw ProjectError.missingField("product")
        }
        guard Self.isValidProductName(product) else {
            throw ProjectError.invalidProductName(product)
        }
        guard !bundleID.isEmpty else {
            throw ProjectError.missingField("bundleID")
        }
        guard Self.isValidBundleID(bundleID) else {
            throw ProjectError.invalidBundleID(bundleID)
        }
        guard Self.isValidVersion(deploymentTarget) else {
            throw ProjectError.invalidDeploymentTarget(deploymentTarget)
        }
        if let deviceFamily {
            guard DeviceFamily(rawValue: deviceFamily) != nil else {
                throw ProjectError.invalidDeviceFamily(deviceFamily)
            }
        }
        if let platform {
            guard let os = AppleOS(rawValue: platform) else {
                throw ProjectError.invalidPlatform(platform)
            }
            if os == .tvos, deviceFamily != nil {
                throw ProjectError.deviceFamilyOnTVOS
            }
        }
        try Self.validateRelativePath(infoPath, field: "infoPath", projectRoot: projectRoot)
        if let entitlementsPath {
            try Self.validateRelativePath(entitlementsPath, field: "entitlementsPath", projectRoot: projectRoot)
        }
        if let iconPath {
            try Self.validateRelativePath(iconPath, field: "iconPath", projectRoot: projectRoot)
            guard URL(fileURLWithPath: iconPath).pathExtension.lowercased() == "png" else {
                throw ProjectError.iconNotPng(iconPath)
            }
        }
        if let resources {
            for (index, resource) in resources.enumerated() {
                try Self.validateRelativePath(resource, field: "resources[\(index)]", projectRoot: projectRoot)
            }
        }
        if let appIntentsMetadata {
            try Self.validateRelativePath(
                appIntentsMetadata, field: "appIntentsMetadata", projectRoot: projectRoot)
        }
        try Self.validateCapabilities(capabilities, prefix: "")
        if let extensions {
            var seenBundleIDs = Set<String>()
            for (index, extensionConfig) in extensions.enumerated() {
                let prefix = "extensions[\(index)]"
                guard Self.isValidProductName(extensionConfig.product) else {
                    throw ProjectError.invalidExtensionProduct(prefix, extensionConfig.product)
                }
                guard Self.isValidBundleID(extensionConfig.bundleID) else {
                    throw ProjectError.invalidExtensionBundleID(prefix, extensionConfig.bundleID)
                }
                guard seenBundleIDs.insert(extensionConfig.bundleID).inserted else {
                    throw ProjectError.duplicateExtensionBundleID(extensionConfig.bundleID)
                }
                if let deploymentTarget = extensionConfig.deploymentTarget {
                    guard Self.isValidVersion(deploymentTarget) else {
                        throw ProjectError.invalidExtensionDeploymentTarget(prefix, deploymentTarget)
                    }
                }
                try Self.validateRelativePath(
                    extensionConfig.infoPath, field: "\(prefix).infoPath", projectRoot: projectRoot)
                if let entitlementsPath = extensionConfig.entitlementsPath {
                    try Self.validateRelativePath(
                        entitlementsPath, field: "\(prefix).entitlementsPath", projectRoot: projectRoot)
                }
                if let resources = extensionConfig.resources {
                    for (resourceIndex, resource) in resources.enumerated() {
                        try Self.validateRelativePath(
                            resource, field: "\(prefix).resources[\(resourceIndex)]", projectRoot: projectRoot)
                    }
                }
                if let appIntentsMetadata = extensionConfig.appIntentsMetadata {
                    try Self.validateRelativePath(
                        appIntentsMetadata, field: "\(prefix).appIntentsMetadata", projectRoot: projectRoot)
                }
                try Self.validateCapabilities(extensionConfig.capabilities, prefix: prefix)
            }
        }
    }

    /// Resolves the source entitlements URL for a bundle, or nil when the project has
    /// no entitlements. An explicitly configured `entitlementsPath` is always honored
    /// (an absent explicit file fails loudly at read time). When it is nil, the default
    /// `App.entitlements` is used only if the file exists; otherwise nil (empty request),
    /// so projects with no entitlements do not need a placeholder file.
    public static func resolvedEntitlementsURL(
        entitlementsPath: String?, projectRoot: URL
    ) -> URL? {
        if let entitlementsPath {
            return entitlementsPath.isEmpty ? nil : projectRoot.appendingPathComponent(entitlementsPath)
        }
        let defaultURL = projectRoot.appendingPathComponent("App.entitlements")
        return FileManager.default.fileExists(atPath: defaultURL.path) ? defaultURL : nil
    }

    /// A parsed app-extension configuration (`extensions:` entries in `stupid-app.yml`).
    /// It mirrors the root app model, minus the app icon, and becomes a
    /// `PlugIns/<product>.appex` nested bundle.
    public struct ExtensionConfig: Codable, Equatable, Sendable {
        /// The SwiftPM library product name that represents this extension.
        public var product: String
        /// The exact extension bundle identifier, preserved verbatim.
        public var bundleID: String
        /// Source Info.plist path relative to the project root.
        public var infoPath: String
        /// Optional source entitlements plist path (defaults to `App.entitlements`).
        public var entitlementsPath: String?
        /// Optional deployment target; defaults to the root project's target.
        public var deploymentTarget: String?
        /// Optional explicit raw resources copied into the appex.
        public var resources: [String]?
        /// Optional path to a bundled App Intents metadata directory
        /// (`WidgetMetadata/Metadata.appintents`), copied to the appex root.
        public var appIntentsMetadata: String?
        /// Declared App Store Connect capability mappings for this extension bundle.
        public var capabilities: [CapabilityConfig]?

        public init(
            product: String,
            bundleID: String,
            infoPath: String,
            entitlementsPath: String? = nil,
            deploymentTarget: String? = nil,
            resources: [String]? = nil,
            appIntentsMetadata: String? = nil,
            capabilities: [CapabilityConfig]? = nil
        ) {
            self.product = product
            self.bundleID = bundleID
            self.infoPath = infoPath
            self.entitlementsPath = entitlementsPath
            self.deploymentTarget = deploymentTarget
            self.resources = resources
            self.appIntentsMetadata = appIntentsMetadata
            self.capabilities = capabilities
        }
    }

    /// A declared App Store Connect capability mapping for one bundle: the source
    /// entitlement key that requests it and the portal capability type to enable.
    /// Declared under `capabilities:` in `stupid-app.yml`, so supported capability
    /// types stay open: enabling a new capability needs configuration, not code.
    public struct CapabilityConfig: Codable, Equatable, Sendable {
        /// The source entitlements key that requests this capability.
        public var entitlementKey: String
        /// The App Store Connect bundle-ID capability type, e.g. `PUSH_NOTIFICATIONS`.
        public var type: String

        public init(entitlementKey: String, type: String) {
            self.entitlementKey = entitlementKey
            self.type = type
        }
    }

    /// Validates a bundle's declared capability mappings: both fields are required
    /// and each entitlement key must be unique within the bundle. Capability types
    /// are intentionally not validated against a known list so new portal
    /// capabilities need no CLI change.
    private static func validateCapabilities(
        _ capabilities: [CapabilityConfig]?, prefix: String
    ) throws {
        guard let capabilities else { return }
        var seenKeys = Set<String>()
        for (index, capability) in capabilities.enumerated() {
            let field = prefix.isEmpty
                ? "capabilities[\(index)]"
                : "\(prefix).capabilities[\(index)]"
            guard !capability.entitlementKey.isEmpty else {
                throw ProjectError.missingCapabilityField(field, "entitlementKey")
            }
            guard !capability.type.isEmpty else {
                throw ProjectError.missingCapabilityField(field, "type")
            }
            guard seenKeys.insert(capability.entitlementKey).inserted else {
                throw ProjectError.duplicateCapabilityKey(field, capability.entitlementKey)
            }
        }
    }

    /// A product name must be a valid SwiftPM target/module identifier.
    public static func isValidProductName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first else { return false }
        var allowedFirst: CharacterSet = ["_"]
        allowedFirst.insert(charactersIn: "a"..."z")
        allowedFirst.insert(charactersIn: "A"..."Z")
        var allowedRest = allowedFirst
        allowedRest.insert(charactersIn: "0"..."9")
        allowedRest.insert("-")
        guard allowedFirst.contains(first) else { return false }
        return name.unicodeScalars.dropFirst().allSatisfy { allowedRest.contains($0) }
    }

    /// A bundle ID must look like reverse-DNS (dot-separated alphanumeric identifiers)
    /// and must not carry a `XTL-` rewrite prefix (project invariant).
    public static func isValidBundleID(_ bundleID: String) -> Bool {
        guard !bundleID.hasPrefix("XTL-") else { return false }
        let components = bundleID.split(separator: ".", omittingEmptySubsequences: false)
        guard !components.isEmpty, components.count >= 2, !components.contains(where: { $0.isEmpty }) else {
            return false
        }
        for component in components {
            let scalars = component.unicodeScalars
            guard let first = scalars.first else { return false }
            let allowed: CharacterSet = alphanumeric
            guard allowed.contains(first) else { return false }
            guard scalars.allSatisfy({ allowed.contains($0) || $0.value == 0x2D || $0.value == 0x5F }) else {
                return false
            }
        }
        return true
    }

    /// A deployment target must be a non-empty numeric version such as "17.0".
    public static func isValidVersion(_ version: String) -> Bool {
        let components = version.split(separator: ".", omittingEmptySubsequences: false)
        guard !components.isEmpty, components.count <= 3, !components.contains(where: { $0.isEmpty }) else {
            return false
        }
        for component in components {
            guard component.unicodeScalars.allSatisfy({ Self.decimal.contains($0) }) else {
                return false
            }
        }
        return true
    }

    /// Rejects absolute paths and path segments that escape the project root.
    public static func validateRelativePath(_ path: String, field: String, projectRoot: String) throws {
        guard !path.hasPrefix("/") else {
            throw ProjectError.absolutePath(field, path)
        }
        // Inspect raw separators; URL(fileURLWithPath:) would silently resolve '..'.
        let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if components.contains("..") {
            throw ProjectError.pathEscape(field, path)
        }
    }

    private static let alphanumeric: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "a"..."z")
        set.insert(charactersIn: "A"..."Z")
        set.insert(charactersIn: "0"..."9")
        return set
    }()

    private static let decimal: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "0"..."9")
        return set
    }()
}

/// The Apple operating system an app targets.
public enum AppleOS: String, Equatable, Sendable, CaseIterable {
    case ios
    case tvos

    /// The App Store Connect platform name for builds and app store versions. Bundle IDs
    /// and devices stay `IOS` for tvOS: the portal shares one App ID and device platform.
    public var ascBuildPlatform: String {
        switch self {
        case .ios: return "IOS"
        case .tvos: return "TV_OS"
        }
    }

    /// Human-readable name used in messages.
    public var displayName: String {
        switch self {
        case .ios: return "iOS"
        case .tvos: return "tvOS"
        }
    }
}

/// The iOS device families an app and its bundled extensions declare. Written to the
/// built `UIDeviceFamily`; `universal` is the default that preserves the prior
/// iPhone-and-iPad behavior.
public enum DeviceFamily: String, Equatable, Sendable, CaseIterable {
    case iphone
    case ipad
    case universal

    /// The `UIDeviceFamily` values (1 = iPhone, 2 = iPad) written into the Info.plist.
    public var deviceFamilyIdentifiers: [Int] {
        switch self {
        case .iphone: return [1]
        case .ipad: return [2]
        case .universal: return [1, 2]
        }
    }

    /// Whether the app must also declare the iPad orientation set. iPad support
    /// requires all four orientations (App Store validation `ITMS-90474`).
    public var includesIPad: Bool {
        self != .iphone
    }
}

enum ConfigYAMLDecoder {
    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let string = String(decoding: data, as: UTF8.self)
        return try Yams.YAMLDecoder().decode(type, from: string)
    }
}

public enum ProjectError: Error, Equatable, Sendable, CustomStringConvertible {
    case unreadableConfig(String)
    case malformedConfig(String)
    case unsupportedVersion(Int)
    case missingField(String)
    case invalidProductName(String)
    case invalidBundleID(String)
    case invalidDeploymentTarget(String)
    case invalidPaths([String])
    case absolutePath(String, String)
    case pathEscape(String, String)
    case iconNotPng(String)
    case fileExists(String)
    case invalidExtensionProduct(String, String)
    case invalidExtensionBundleID(String, String)
    case duplicateExtensionBundleID(String)
    case invalidExtensionDeploymentTarget(String, String)
    case invalidDeviceFamily(String)
    case invalidPlatform(String)
    case deviceFamilyOnTVOS
    case missingCapabilityField(String, String)
    case duplicateCapabilityKey(String, String)

    public var description: String {
        switch self {
        case let .unreadableConfig(path):
            return "Could not read stupid-app.yml at '\(path)'."
        case let .malformedConfig(detail):
            return "stupid-app.yml could not be parsed: \(detail)"
        case let .unsupportedVersion(version):
            return "Unsupported stupid-app.yml schema version \(version)."
        case let .missingField(field):
            return "stupid-app.yml is missing required field '\(field)'."
        case let .invalidProductName(name):
            return "Invalid product name '\(name)'. Use a valid Swift identifier."
        case let .invalidBundleID(id):
            return "Invalid bundle identifier '\(id)'. Use reverse-DNS form with no 'XTL-' prefix."
        case let .invalidDeploymentTarget(target):
            return "Invalid deployment target '\(target)'. Use a numeric version such as '17.0'."
        case let .invalidPaths(errors):
            return "Invalid paths in stupid-app.yml:\n  " + errors.joined(separator: "\n  ")
        case let .absolutePath(field, path):
            return "Field '\(field)' must be a relative path; got absolute path '\(path)'."
        case let .pathEscape(field, path):
            return "Field '\(field)' path '\(path)' escapes the project root ('..' segments are not allowed)."
        case let .iconNotPng(path):
            return "iconPath '\(path)' must be a PNG file."
        case let .fileExists(path):
            return "Cannot create project at '\(path)': a file or directory already exists there."
        case let .invalidExtensionProduct(prefix, name):
            return "\(prefix): invalid extension product '\(name)'. Use a valid Swift identifier."
        case let .invalidExtensionBundleID(prefix, id):
            return "\(prefix): invalid extension bundle identifier '\(id)'. Use reverse-DNS form with no 'XTL-' prefix."
        case let .duplicateExtensionBundleID(id):
            return "Duplicate extension bundle identifier '\(id)'. Each extension must have a unique bundle ID."
        case let .invalidExtensionDeploymentTarget(prefix, target):
            return "\(prefix): invalid extension deployment target '\(target)'. Use a numeric version such as '17.0'."
        case let .invalidPlatform(value):
            return "Invalid platform '\(value)'. Use one of: ios, tvos."
        case .deviceFamilyOnTVOS:
            return "deviceFamily applies only to iOS apps; remove it for platform: tvos."
        case let .invalidDeviceFamily(value):
            return "Invalid deviceFamily '\(value)'. Use 'iphone', 'ipad', or 'universal'."
        case let .missingCapabilityField(field, capabilityField):
            return "\(field): capability is missing required field '\(capabilityField)'."
        case let .duplicateCapabilityKey(field, key):
            return "\(field): duplicate capability entitlement key '\(key)'. Use a unique key per entry."
        }
    }
}