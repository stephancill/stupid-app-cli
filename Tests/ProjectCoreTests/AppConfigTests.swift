import Foundation
import ProjectCore
import Testing

@testable import ProjectCore

struct AppConfigTests {
    private func decode(_ yaml: String) throws -> AppConfig {
        try AppConfig.decode(Data(yaml.utf8))
    }

    @Test("minimal valid config decodes and validates")
    func validConfig() throws {
        let config = try decode("""
        version: 1
        product: AcceptanceApp
        bundleID: net.example.acceptance-app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        entitlementsPath: App.entitlements
        """)
        #expect(config.product == "AcceptanceApp")
        #expect(config.bundleID == "net.example.acceptance-app")
        #expect(config.deploymentTarget == "17.0")
    }

    @Test("unsupported schema version is rejected")
    func unsupportedVersion() {
        let yaml = """
        version: 99
        product: App
        bundleID: net.example.app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        """
        #expect(throws: ProjectError.unsupportedVersion(99)) {
            try decode(yaml)
        }
    }

    @Test("missing required field is rejected")
    func missingProduct() {
        let yaml = """
        version: 1
        bundleID: net.example.app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        """
        #expect(throws: ProjectError.self) {
            try decode(yaml)
        }
    }

    @Test("invalid product name is rejected")
    func invalidProduct() {
        let yaml = """
        version: 1
        product: 1Bad Name!
        bundleID: net.example.app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        """
        #expect(throws: ProjectError.self) {
            try decode(yaml)
        }
    }

    @Test("XTL- prefixed bundle ID is rejected (project invariant)")
    func xtlPrefixRejected() {
        let yaml = """
        version: 1
        product: App
        bundleID: XTL-AAAA1111.example.app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        """
        #expect(throws: ProjectError.self) {
            try decode(yaml)
        }
    }

    @Test("absolute infoPath is rejected")
    func absolutePathRejected() {
        let yaml = """
        version: 1
        product: App
        bundleID: net.example.app
        deploymentTarget: "17.0"
        infoPath: /etc/Info.plist
        """
        #expect(throws: ProjectError.self) {
            try decode(yaml)
        }
    }

    @Test("path escaping project root is rejected")
    func pathEscapeRejected() {
        let yaml = """
        version: 1
        product: App
        bundleID: net.example.app
        deploymentTarget: "17.0"
        infoPath: ../Info.plist
        """
        #expect(throws: ProjectError.self) {
            try decode(yaml)
        }
    }

    @Test("non-png icon is rejected")
    func nonPngIconRejected() {
        let yaml = """
        version: 1
        product: App
        bundleID: net.example.app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        iconPath: Resources/AppIcon.jpg
        """
        #expect(throws: ProjectError.self) {
            try decode(yaml)
        }
    }

    @Test("bundle ID format validation")
    func bundleIDValidation() {
        #expect(AppConfig.isValidBundleID("net.example.acceptance-app"))
        #expect(!AppConfig.isValidBundleID("not-a-bundle"))
        #expect(!AppConfig.isValidBundleID("net.example."))
        #expect(!AppConfig.isValidBundleID(""))
        #expect(!AppConfig.isValidBundleID("net..example.app"))
    }

    @Test("deployment target validation")
    func deploymentTargetValidation() {
        #expect(AppConfig.isValidVersion("17.0"))
        #expect(AppConfig.isValidVersion("17"))
        #expect(!AppConfig.isValidVersion("17.0-beta"))
        #expect(!AppConfig.isValidVersion(""))
        #expect(!AppConfig.isValidVersion("abc"))
    }

    @Test("deviceFamily is optional and defaults to universal")
    func deviceFamilyDefaultsToUniversal() throws {
        let config = try decode("""
        version: 1
        product: App
        bundleID: net.example.app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        """)
        #expect(config.deviceFamily == nil)
        #expect(config.resolvedDeviceFamily == .universal)
        #expect(config.resolvedDeviceFamily.deviceFamilyIdentifiers == [1, 2])
    }

    @Test("deviceFamily decodes the supported families")
    func deviceFamilyDecodes() throws {
        for (yaml, expected) in [
            ("iphone", DeviceFamily.iphone), ("ipad", .ipad), ("universal", .universal),
        ] {
            let config = try decode("""
            version: 1
            product: App
            bundleID: net.example.app
            deploymentTarget: "17.0"
            infoPath: Info.plist
            deviceFamily: \(yaml)
            """)
            #expect(config.resolvedDeviceFamily == expected)
        }
        #expect(DeviceFamily.iphone.deviceFamilyIdentifiers == [1])
        #expect(DeviceFamily.ipad.deviceFamilyIdentifiers == [2])
        #expect(DeviceFamily.iphone.includesIPad == false)
        #expect(DeviceFamily.ipad.includesIPad)
    }

    @Test("unsupported deviceFamily is rejected")
    func invalidDeviceFamilyRejected() {
        let yaml = """
        version: 1
        product: App
        bundleID: net.example.app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        deviceFamily: watch
        """
        #expect(throws: ProjectError.invalidDeviceFamily("watch")) {
            try decode(yaml)
        }
    }

    @Test("extensions decode with product, bundleID, infoPath, and entitlements")
    func extensionsDecode() throws {
        let config = try decode("""
        version: 1
        product: StupidWidgets
        bundleID: net.stupidtech.widgets
        deploymentTarget: "17.0"
        infoPath: Info.plist
        entitlementsPath: App.entitlements
        extensions:
          - product: WidgetExtension
            bundleID: net.stupidtech.widgets.widget
            infoPath: WidgetExtension-Info.plist
            entitlementsPath: WidgetExtension.entitlements
            appIntentsMetadata: WidgetMetadata/Metadata.appintents
            resources:
              - WidgetMetadata/Metadata.appintents
        """)
        let extensions = try #require(config.extensions)
        #expect(extensions.count == 1)
        #expect(extensions[0].product == "WidgetExtension")
        #expect(extensions[0].bundleID == "net.stupidtech.widgets.widget")
        #expect(extensions[0].appIntentsMetadata == "WidgetMetadata/Metadata.appintents")
    }

    @Test("the app's checked-in App Intents metadata decodes and must stay in the project")
    func appIntentsMetadataPath() throws {
        let yaml = { (path: String) in
            """
            version: 1
            product: App
            bundleID: net.example.app
            deploymentTarget: "17.0"
            infoPath: Info.plist
            appIntentsMetadata: \(path)
            """
        }
        #expect(
            try decode(yaml("AppMetadata/Metadata.appintents")).appIntentsMetadata
                == "AppMetadata/Metadata.appintents")
        #expect(throws: ProjectError.self) { try decode(yaml("../Metadata.appintents")) }
    }

    @Test("duplicate extension bundle IDs are rejected")
    func duplicateExtensionBundleIDs() {
        let yaml = """
        version: 1
        product: App
        bundleID: net.example.app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        extensions:
          - product: ExtA
            bundleID: net.example.app.widget
            infoPath: A.plist
          - product: ExtB
            bundleID: net.example.app.widget
            infoPath: B.plist
        """
        #expect(throws: ProjectError.duplicateExtensionBundleID("net.example.app.widget")) {
            try decode(yaml)
        }
    }

    @Test("invalid extension product name is rejected")
    func invalidExtensionProduct() {
        let yaml = """
        version: 1
        product: App
        bundleID: net.example.app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        extensions:
          - product: 1Bad Name!
            bundleID: net.example.app.widget
            infoPath: A.plist
        """
        #expect(throws: ProjectError.invalidExtensionProduct(
            "extensions[0]", "1Bad Name!")) {
            try decode(yaml)
        }
    }

    @Test("capabilities decode for the app bundle")
    func appCapabilitiesDecode() throws {
        let config = try decode("""
        version: 1
        product: AcceptanceApp
        bundleID: net.example.acceptance-app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        entitlementsPath: App.entitlements
        capabilities:
          - entitlementKey: aps-environment
            type: PUSH_NOTIFICATIONS
          - entitlementKey: com.apple.security.application-groups
            type: APP_GROUPS
        """)
        let capabilities = try #require(config.capabilities)
        #expect(capabilities.count == 2)
        #expect(capabilities[0].entitlementKey == "aps-environment")
        #expect(capabilities[0].type == "PUSH_NOTIFICATIONS")
        #expect(capabilities[1].type == "APP_GROUPS")
    }

    @Test("capabilities decode per extension")
    func extensionCapabilitiesDecode() throws {
        let config = try decode("""
        version: 1
        product: App
        bundleID: net.example.app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        extensions:
          - product: CredentialProvider
            bundleID: net.example.app.credential-provider
            infoPath: CredentialProvider-Info.plist
            capabilities:
              - entitlementKey: com.apple.developer.authentication-services.autofill-credential-provider
                type: AUTOFILL_CREDENTIAL_PROVIDER
        """)
        let extensions = try #require(config.extensions)
        let capabilities = try #require(extensions[0].capabilities)
        #expect(capabilities.count == 1)
        #expect(
            capabilities[0].entitlementKey
                == "com.apple.developer.authentication-services.autofill-credential-provider")
        #expect(capabilities[0].type == "AUTOFILL_CREDENTIAL_PROVIDER")
    }

    @Test("capability with empty entitlementKey is rejected")
    func emptyCapabilityKey() {
        let yaml = """
        version: 1
        product: App
        bundleID: net.example.app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        capabilities:
          - entitlementKey: ""
            type: PUSH_NOTIFICATIONS
        """
        #expect(throws: ProjectError.missingCapabilityField("capabilities[0]", "entitlementKey")) {
            try decode(yaml)
        }
    }

    @Test("capability with empty type is rejected")
    func emptyCapabilityType() {
        let yaml = """
        version: 1
        product: App
        bundleID: net.example.app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        capabilities:
          - entitlementKey: aps-environment
            type: ""
        """
        #expect(throws: ProjectError.missingCapabilityField("capabilities[0]", "type")) {
            try decode(yaml)
        }
    }

    @Test("duplicate capability entitlement keys are rejected within the app bundle")
    func duplicateAppCapabilityKeys() {
        let yaml = """
        version: 1
        product: App
        bundleID: net.example.app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        capabilities:
          - entitlementKey: aps-environment
            type: PUSH_NOTIFICATIONS
          - entitlementKey: aps-environment
            type: PUSH_NOTIFICATIONS
        """
        #expect(throws: ProjectError.duplicateCapabilityKey("capabilities[1]", "aps-environment")) {
            try decode(yaml)
        }
    }

    @Test("duplicate capability entitlement keys are rejected within an extension")
    func duplicateExtensionCapabilityKeys() {
        let yaml = """
        version: 1
        product: App
        bundleID: net.example.app
        deploymentTarget: "17.0"
        infoPath: Info.plist
        extensions:
          - product: Ext
            bundleID: net.example.app.ext
            infoPath: Ext.plist
            capabilities:
              - entitlementKey: aps-environment
                type: PUSH_NOTIFICATIONS
              - entitlementKey: aps-environment
                type: PUSH_NOTIFICATIONS
        """
        #expect(throws: ProjectError.duplicateCapabilityKey(
            "extensions[0].capabilities[1]", "aps-environment")) {
            try decode(yaml)
        }
    }

    @Test("entitlements resolution honors an explicit path and falls back only to an existing App.entitlements")
    func entitlementsResolution() throws {
        let tmps = FileManager.default.temporaryDirectory
            .appendingPathComponent("appconfig-ent-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmps, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmps) }

        // Explicit path is always honored (even when the file is absent; read-time fails
        // loudly there).
        #expect(
            AppConfig.resolvedEntitlementsURL(
                entitlementsPath: "Custom.entitlements", projectRoot: tmps)
                == tmps.appendingPathComponent("Custom.entitlements"))

        // No path + no App.entitlements -> nil (empty request, no placeholder needed).
        #expect(AppConfig.resolvedEntitlementsURL(entitlementsPath: nil, projectRoot: tmps) == nil)

        // No path + existing default App.entitlements -> use it.
        let defaultURL = tmps.appendingPathComponent("App.entitlements")
        try Data("<plist/>".utf8).write(to: defaultURL)
        #expect(
            AppConfig.resolvedEntitlementsURL(entitlementsPath: nil, projectRoot: tmps)
                == defaultURL)
    }
}
struct AppConfigPlatformTests {
  private func config(platform: String?, deviceFamily: String? = nil) -> AppConfig {
    AppConfig(
      version: 1, product: "Fixture", bundleID: "net.example.fixture", deploymentTarget: "26.0",
      infoPath: "Info.plist", deviceFamily: deviceFamily, platform: platform)
  }

  @Test("platform defaults to iOS and accepts tvos")
  func resolvesPlatform() throws {
    #expect(config(platform: nil).resolvedPlatform == .ios)
    try config(platform: "tvos").validate()
    #expect(config(platform: "tvos").resolvedPlatform == .tvos)
  }

  @Test("an unknown platform or a tvOS deviceFamily fails loudly")
  func rejectsInvalidPlatform() {
    #expect(throws: ProjectError.invalidPlatform("watchos")) {
      try config(platform: "watchos").validate()
    }
    #expect(throws: ProjectError.deviceFamilyOnTVOS) {
      try config(platform: "tvos", deviceFamily: "iphone").validate()
    }
  }
}
