import Foundation

/// Safe extraction of the SDK archive on the Linux importer.
///
/// `bsdtar` on macOS and GNU `tar` on Linux both support `--zstd`; the archive format is
/// `tar.zst`. This module shells out to the platform `tar` after validating the archive
/// with our own list-and-verify step so that malicious archives never reach extraction.
public enum SafeArchive {
    public enum Error: Swift.Error, Equatable, Sendable, CustomStringConvertible {
        case tarUnavailable
        case archiveNotReadable
        case unsafeEntry(String)
        case archiveListingFailed(String)
        case extractionFailed(String)

        public var description: String {
            switch self {
            case .tarUnavailable:
                return "The 'tar' tool was not found; it is required to unpack the SDK archive."
            case .archiveNotReadable:
                return "The SDK archive could not be read."
            case let .unsafeEntry(entry):
                return "SDK archive contains an unsafe entry: '\(entry)'. Rejecting archive."
            case let .archiveListingFailed(output):
                return "Could not list the SDK archive contents. \(output)"
            case let .extractionFailed(output):
                return "Could not extract the SDK archive. \(output)"
            }
        }
    }

    /// Lists archive entries by invoking `tar --list` on the platform tool.
    ///
    /// Returns the raw entries, one per line, with trailing slashes for directories.
    public static func listEntries(at archive: URL) async throws -> [String] {
        guard let tar = locateTar() else { throw Error.tarUnavailable }
        let result = try run(tar, ["-tf", archive.path])
        guard result.status == 0 else {
            throw Error.archiveListingFailed(String(decoding: result.stderr, as: UTF8.self))
        }
        return String(decoding: result.stdout, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
    }

    /// Runs `tool`, draining both pipes while it runs so that it can't block on a full one.
    ///
    /// The drains use dispatch queues, not tasks: `waitUntilExit` holds a thread of Swift's
    /// cooperative pool, and on a one-CPU host that is the only one, so a task would never start.
    private static func run(
        _ tool: String, _ arguments: [String], in directory: URL? = nil
    ) throws -> (status: Int32, stdout: Data, stderr: Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        if let directory { process.currentDirectoryURL = directory }
        let stdout = PipeDrain()
        let stderr = PipeDrain()
        process.standardOutput = stdout.pipe
        process.standardError = stderr.pipe
        try process.run()
        stdout.start()
        stderr.start()
        process.waitUntilExit()
        return (process.terminationStatus, stdout.finish(), stderr.finish())
    }

    private final class PipeDrain: @unchecked Sendable {
        let pipe = Pipe()
        private let queue = DispatchQueue(label: "stupid-app.archive-output")
        private var data = Data()

        func start() {
            queue.async { self.data = self.pipe.fileHandleForReading.readDataToEndOfFile() }
        }

        /// Waits for the end of the output. Call after `start`.
        func finish() -> Data { queue.sync { data } }
    }

    /// Validates that every entry is a safe relative path. Rejects absolute paths, path
    /// traversal, AppleDouble metadata, and entries that escape the extraction root.
    public static func validateEntries(_ entries: [String]) throws {
        for raw in entries {
            // A trailing slash marks a directory entry; drop it for path validation.
            let entry = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
            guard !entry.isEmpty else { continue }

            guard !entry.hasPrefix("/") else { throw Error.unsafeEntry(raw) }

            let components = entry.split(separator: "/").map(String.init)
            guard let first = components.first else { continue }
            // Reject AppleDouble `._*` metadata entries produced by macOS tools.
            if first.hasPrefix("._") {
                throw Error.unsafeEntry(raw)
            }
            // Reject a leading "." that would alias the root, drive letters, or traversal.
            if first == "." || first == ".." || first.hasSuffix(":") {
                throw Error.unsafeEntry(raw)
            }
            // Reject traversal anywhere in the path.
            for component in components.dropFirst() where component == ".." {
                throw Error.unsafeEntry(raw)
            }
        }
    }

    /// Extracts the archive into `destination` (which must already exist) after validation.
    public static func extract(archive: URL, to destination: URL) async throws {
        let entries = try await listEntries(at: archive)
        try validateEntries(entries)
        guard let tar = locateTar() else { throw Error.tarUnavailable }
        let result = try run(tar, ["-xf", archive.path, "-C", destination.path], in: destination)
        guard result.status == 0 else {
            throw Error.extractionFailed(String(decoding: result.stderr, as: UTF8.self))
        }
    }

    /// Locates a `tar` binary on PATH.
    public static func locateTar() -> String? {
        let searchPaths = ProcessInfo.processInfo.environment["PATH"]?
            .split(separator: ":")
            .map(String.init) ?? []
        for dir in searchPaths {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent("tar").path
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }
}
