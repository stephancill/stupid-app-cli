import Foundation
import ProjectCore
import SDKCore
import Testing

@testable import BuildCore

/// `swift package describe` prints more than the process runner's default 20 KB for packages
/// with many targets, such as swift-nio (about 60 KB). The planner must read all of it.
struct PackageDescriptionSizeTests {
  @Test("describes a package whose JSON is larger than the runner's default output limit")
  func describesLargePackage() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let names = (0..<200).map { "Module\($0)" }
    for name in names {
      let directory = root.appendingPathComponent("Sources/\(name)", isDirectory: true)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try "public let value = 1\n".write(
        to: directory.appendingPathComponent("\(name).swift"), atomically: true, encoding: .utf8)
    }
    try """
    // swift-tools-version: 6.0
    import PackageDescription
    let package = Package(
        name: "Large",
        products: [\(names.map { ".library(name: \"\($0)\", targets: [\"\($0)\"])" }.joined(separator: ", "))],
        targets: [\(names.map { ".target(name: \"\($0)\")" }.joined(separator: ", "))]
    )
    """.write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)

    let config = AppConfig(
      version: 1, product: "Module0", bundleID: "net.example.large",
      deploymentTarget: "17.0", infoPath: "Info.plist")
    let planner = Planner(projectRoot: root, config: config)
    let raw = try ProcessRunner.run(
      executable: HostInfo.resolveExecutable("swift"),
      arguments: ["package", "--package-path", root.path, "describe", "--type", "json"],
      configuration: .init(maxOutputBytes: Planner.packageJSONOutputBytes))
    #expect(raw.stdout.utf8.count > ProcessRunner.Configuration().maxOutputBytes)

    let dump = try planner.describePackage(at: root)
    #expect(dump.targets?.count == names.count)
    #expect(dump.products?.count == names.count)
  }
}
