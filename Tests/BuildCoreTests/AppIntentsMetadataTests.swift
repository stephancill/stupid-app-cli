import Foundation
import Testing

@testable import BuildCore

/// Tests for the App Intents metadata generator that runs after a SwiftPM build.
struct AppIntentsMetadataTests {
  private func makeTemporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      "app-intents-metadata-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  @discardableResult
  private func writeConstValues(
    _ contents: String, binDirectory: URL, module: String, file: String
  ) throws -> URL {
    let moduleDirectory = binDirectory.appendingPathComponent(
      "\(module).build", isDirectory: true)
    try FileManager.default.createDirectory(at: moduleDirectory, withIntermediateDirectories: true)
    let url = moduleDirectory.appendingPathComponent("\(file).swiftconstvalues")
    try contents.write(to: url, atomically: true, encoding: .utf8)
    return url
  }

  @Test("detects an App Intent declaration in const-values")
  func detectsAppIntent() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    try writeConstValues(
      """
      [{"typeName":"App.PingIntent","file":"/src/PingIntent.swift",
        "conformances":["AppIntents.AppIntent","Swift.Sendable"]}]
      """, binDirectory: root, module: "App", file: "PingIntent")

    let files = AppIntentsMetadata.constValueFiles(binDirectory: root, module: "App")
    #expect(files.count == 1)
    #expect(AppIntentsMetadata.declaresAppIntents(constValueFiles: files))
  }

  @Test("detects an App Shortcuts provider declaration in const-values")
  func detectsAppShortcutsProvider() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    try writeConstValues(
      """
      [{"typeName":"App.Shortcuts","file":"/src/Shortcuts.swift",
        "conformances":["AppIntents.AppShortcutsProvider"]}]
      """, binDirectory: root, module: "App", file: "Shortcuts")

    let files = AppIntentsMetadata.constValueFiles(binDirectory: root, module: "App")
    #expect(AppIntentsMetadata.declaresAppIntents(constValueFiles: files))
  }

  @Test("ignores modules without App Intents declarations")
  func ignoresOrdinaryModule() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    try writeConstValues(
      #"[{"typeName":"App.View","file":"/src/View.swift","conformances":["Swift.Sendable"]}]"#,
      binDirectory: root, module: "App", file: "View")

    let files = AppIntentsMetadata.constValueFiles(binDirectory: root, module: "App")
    #expect(!AppIntentsMetadata.declaresAppIntents(constValueFiles: files))
    let generated = try AppIntentsMetadata.generate(
      binDirectory: root, modules: ["App"], bundleDirectory: root, toolchain: nil)
    #expect(generated == false)
  }

  @Test("collects the source paths named by const-values")
  func collectsSourceFiles() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    try writeConstValues(
      """
      [
        {"typeName":"App.A","file":"/src/A.swift","conformances":["AppIntents.AppIntent"]},
        {"typeName":"App.B","file":"/src/B.swift","conformances":["AppIntents.AppIntent"]},
        {"typeName":"App.A2","file":"/src/A.swift","conformances":["AppIntents.AppIntent"]}
      ]
      """, binDirectory: root, module: "App", file: "Intents")

    let files = AppIntentsMetadata.constValueFiles(binDirectory: root, module: "App")
    #expect(
      AppIntentsMetadata.sourceFiles(constValueFiles: files) == ["/src/A.swift", "/src/B.swift"])
  }

  @Test("fails loudly when the compiler emitted no const-values")
  func failsWithoutConstValues() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(throws: AppIntentsMetadata.MetadataError.constValuesMissing(modules: ["App"])) {
      _ = try AppIntentsMetadata.generate(
        binDirectory: root, modules: ["App"], bundleDirectory: root, toolchain: nil)
    }
  }

  // MARK: Without Xcode

  /// Const-values Swift 6.4.2 emitted on Linux, and `extract.actionsdata` files.
  private func fixture(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("Fixtures/AppIntents/\(name)")
  }

  private func dictionary(_ url: URL) throws -> NSDictionary {
    try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary)
  }

  @Test("writes what Apple's processor wrote for the same widget configuration")
  func matchesAppleProcessor() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let module = "StupidWidgetsWidgetExtension"
    try writeConstValues(
      String(contentsOf: fixture("\(module).swiftconstvalues"), encoding: .utf8),
      binDirectory: root, module: module, file: module)

    let generated = try AppIntentsMetadata.generate(
      binDirectory: root, modules: [module], bundleDirectory: root, toolchain: nil)
    #expect(generated)
    let metadata = root.appendingPathComponent("Metadata.appintents", isDirectory: true)
    #expect(
      try dictionary(metadata.appendingPathComponent("extract.actionsdata"))
        == dictionary(fixture("\(module).actionsdata")))
    #expect(
      try dictionary(metadata.appendingPathComponent("version.json"))
        == ["toolsVersion": "17B100", "version": "3.0"])
  }

  @Test("writes App Shortcuts and an intent's system protocols")
  func writesAppShortcuts() throws {
    let metadata =
      try AppIntentsMetadataWriter(
        constValueFiles: [fixture("StupidAgent.swiftconstvalues")]
      ).extract() as NSDictionary

    #expect(
      metadata["autoShortcutProviderMangledName"] as? String == "11StupidAgent17VoiceAskShortcutsV")
    let shortcuts = try #require(metadata["autoShortcuts"] as? [NSDictionary])
    #expect(
      shortcuts == [
        [
          "actionIdentifier": "VoiceAskIntent",
          "availabilityAnnotations": ["LNPlatformNameWildcard": ["introducedVersion": "*"]],
          "phraseTemplates": [["alternatives": [String](), "key": "Ask ${applicationName}"]],
          "shortTitle": ["alternatives": [String](), "key": "Ask by Voice"],
          "systemImageName": "waveform",
        ]
      ])
    let actions = try #require(metadata["actions"] as? [String: [String: Any]])
    #expect(
      actions["VoiceAskIntent"]?["systemProtocols"] as? [String] == [
        "com.apple.link.systemProtocol.AudioRecording",
        "com.apple.link.systemProtocol.SessionStarting",
      ])
  }

  /// One declaration from the probe fixture.
  private func extractProbe(_ type: String) throws -> NSDictionary {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let all = try #require(
      JSONSerialization.jsonObject(
        with: Data(contentsOf: fixture("Probe.swiftconstvalues"))) as? [[String: Any]])
    let file = root.appendingPathComponent("Probe.swiftconstvalues")
    try JSONSerialization.data(
      withJSONObject: all.filter { $0["typeName"] as? String == "Probe.\(type)" }
    ).write(to: file)
    return try AppIntentsMetadataWriter(constValueFiles: [file]).extract() as NSDictionary
  }

  @Test("reads whether an intent opens the app and shows in Shortcuts")
  func readsFlags() throws {
    let actions = try #require(try extractProbe("OpenIt")["actions"] as? [String: [String: Any]])
    let action = try #require(actions["OpenIt"])
    #expect(action["openAppWhenRun"] as? Bool == true)
    #expect(action["supportedModes"] as? Int == 2)
    #expect(action["isDiscoverable"] as? Bool == false)
    #expect(action["descriptionMetadata"] == nil)
  }

  @Test(
    "names a declaration it can't write", arguments: ["Says", "Mode", "Late"])
  func failsOnUnsupportedDeclarations(type: String) throws {
    let error = #expect(throws: AppIntentsMetadata.MetadataError.self) {
      try extractProbe(type)
    }
    #expect(error?.description.contains("Probe.\(type)") == true)
  }

  @Test("fails loudly when more than one module declares intents")
  func failsWithMultipleIntentModules() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let contents =
      #"[{"typeName":"App.PingIntent","file":"/src/P.swift","conformances":["AppIntents.AppIntent"]}]"#
    try writeConstValues(contents, binDirectory: root, module: "App", file: "PingIntent")
    try writeConstValues(contents, binDirectory: root, module: "AppCore", file: "PingIntent")

    #expect(throws: AppIntentsMetadata.MetadataError.self) {
      _ = try AppIntentsMetadata.generate(
        binDirectory: root, modules: ["App", "AppCore"], bundleDirectory: root, toolchain: nil)
    }
  }

  @Test("writes the const-gather protocol list")
  func writesProtocolsFile() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("protocols.json")
    try AppIntentsMetadata.writeConstGatherProtocolsFile(to: url)

    let data = try Data(contentsOf: url)
    let protocols = try JSONSerialization.jsonObject(with: data) as? [String]
    #expect(protocols?.contains("AppIntent") == true)
    #expect(protocols?.contains("AppShortcutsProvider") == true)
  }
}
