import Foundation
import SDKCore
import Testing

/// Hermetic tests for `SafeArchive.validateEntries`, the security-critical path
/// validation that runs before any SDK archive extraction, and one real `tar` round trip.
struct SafeArchiveTests {
    @Test("accepts nested relative paths")
    func acceptsRelativePaths() throws {
        try SafeArchive.validateEntries([
            "toolset/bin/ld64.lld",
            "Developer/usr/lib/swift/iphoneos/modules/",
            "info.json",
        ])
    }

    @Test("accepts a trailing-slash directory entry")
    func acceptsDirectoryEntry() throws {
        try SafeArchive.validateEntries(["sdk-manifest.json/", "platform"])
    }

    @Test("accepts entries containing a dot-prefixed component name")
    func acceptsDotPrefixedFilename() throws {
        // `._` is rejected (AppleDouble), but a normal file named `.hidden` inside a
        // directory must be allowed.
        try SafeArchive.validateEntries(["Developer/.hidden", "Developer/usr/lib/.DS_Store"])
    }

    @Test("rejects an absolute path entry")
    func rejectsAbsolutePath() {
        #expect(throws: SafeArchive.Error.self) {
            try SafeArchive.validateEntries(["/etc/passwd"])
        }
    }

    @Test("rejects a leading traversal entry")
    func rejectsLeadingTraversal() {
        #expect(throws: SafeArchive.Error.self) {
            try SafeArchive.validateEntries(["../escape"])
        }
    }

    @Test("rejects nested traversal anywhere in the path")
    func rejectsNestedTraversal() {
        #expect(throws: SafeArchive.Error.self) {
            try SafeArchive.validateEntries(["toolset/../../escape", "a/../b/../../c"])
        }
    }

    @Test("rejects a leading dot-dot component")
    func rejectsDotDotComponent() {
        #expect(throws: SafeArchive.Error.self) {
            try SafeArchive.validateEntries(["../Developer"])
        }
    }

    @Test("rejects a '.' component that aliases the root")
    func rejectsDotComponent() {
        #expect(throws: SafeArchive.Error.self) {
            try SafeArchive.validateEntries(["./info.json", "toolset/./x"])
        }
    }

    @Test("rejects AppleDouble metadata entries")
    func rejectsAppleDouble() {
        #expect(throws: SafeArchive.Error.self) {
            try SafeArchive.validateEntries(["Developer/._Info.plist", "._info.json"])
        }
    }

    @Test("rejects drive-letter style entries")
    func rejectsDriveLetter() {
        #expect(throws: SafeArchive.Error.self) {
            try SafeArchive.validateEntries(["C:/Windows", "D:"])
        }
    }

    @Test("rejects a drive-letter first component with a trailing colon")
    func rejectsColonFirstComponent() {
        #expect(throws: SafeArchive.Error.self) {
            try SafeArchive.validateEntries(["C:/evil"])
        }
    }

    /// A pipe holds 64 KB. `tar` blocks, and the import hangs, if nothing reads the rest while it
    /// runs, which happened on one-CPU hosts.
    @Test("lists and extracts an archive whose listing overflows a pipe", .timeLimit(.minutes(1)))
    func extractsLongListing() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("SafeArchiveTests-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let source = root.appendingPathComponent("source/bundle")
        let destination = root.appendingPathComponent("destination")
        try files.createDirectory(at: source, withIntermediateDirectories: true)
        try files.createDirectory(at: destination, withIntermediateDirectories: true)
        let padding = String(repeating: "x", count: 200)
        for index in 0..<500 {
            try Data().write(to: source.appendingPathComponent("\(padding)-\(index)"))
        }
        let archive = root.appendingPathComponent("bundle.tar")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        tar.arguments = [
            "tar", "-cf", archive.path, "-C", root.appendingPathComponent("source").path, "bundle",
        ]
        try tar.run()
        tar.waitUntilExit()
        #expect(tar.terminationStatus == 0)

        try await SafeArchive.extract(archive: archive, to: destination)
        let extracted = try files.contentsOfDirectory(
            atPath: destination.appendingPathComponent("bundle").path)
        #expect(extracted.count == 500)
    }
}
