import Foundation
import Testing

@testable import stupid_app

struct RunTransportEnvironmentTests {
  @Test("Wireless deployment never resolves or executes sudo")
  func wirelessWithoutHelper() throws {
    let command = try RunCommand.parse([
      "--network", "--udid", "test-device", "--sudo", "/nonexistent/sudo",
    ])
    try command.validateTransportEnvironment(
      pairingDirectory: URL(fileURLWithPath: "/nonexistent/pairing"))
  }

  @Test("Run builds debug by default and release on request")
  func buildConfigurationOption() throws {
    let defaultCommand = try RunCommand.parse(["--network", "--udid", "test-device"])
    #expect(defaultCommand.configuration == .debug)
    let release = try RunCommand.parse([
      "--network", "--udid", "test-device", "--configuration", "release",
    ])
    #expect(release.configuration == .release)
    #expect(throws: (any Error).self) {
      try RunCommand.parse(["--network", "--udid", "test-device", "--configuration", "fast"])
    }
  }

  @Test("USB deployment still validates the explicit privilege boundary")
  func usbRetainsHelper() throws {
    let command = try RunCommand.parse(["--usb", "--sudo", "/nonexistent/sudo"])
    #expect(throws: (any Error).self) {
      try command.validateTransportEnvironment(
        pairingDirectory: URL(fileURLWithPath: "/nonexistent/pairing"))
    }
  }
}
