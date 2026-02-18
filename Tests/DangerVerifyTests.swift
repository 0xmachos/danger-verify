import Foundation
import Testing

// MARK: - Test Runner

/// Wraps `Foundation.Process` to run the compiled `danger-verify` binary
/// and capture stdout, stderr, and exit code.
struct DangerVerifyRunner {

    struct Result {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    /// Locate the binary via `#filePath` navigation to `.build/debug/danger-verify`.
    /// Override with `DANGER_VERIFY_BINARY` environment variable.
    private static var binaryPath: String {
        if let override = ProcessInfo.processInfo.environment["DANGER_VERIFY_BINARY"] {
            return override
        }
        // #filePath → Tests/DangerVerifyTests.swift
        // Package root is two levels up
        let testFile = URL(fileURLWithPath: #filePath)
        let packageRoot = testFile.deletingLastPathComponent().deletingLastPathComponent()
        return packageRoot.appendingPathComponent(".build/debug/danger-verify").path
    }

    static func run(_ arguments: String...) throws -> Result {
        try run(arguments: arguments)
    }

    static func run(arguments: [String]) throws -> Result {
        let path = binaryPath
        guard FileManager.default.fileExists(atPath: path) else {
            Issue.record("danger-verify binary not found at \(path) — run `swift build` first")
            preconditionFailure("Missing test binary")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        process.waitUntilExit()

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

        return Result(
            exitCode: process.terminationStatus,
            stdout: String(data: stdoutData, encoding: .utf8) ?? "",
            stderr: String(data: stderrData, encoding: .utf8) ?? ""
        )
    }
}

// MARK: - JSON Helpers

/// Parse stdout as a JSON dictionary.
private func parseJSON(_ string: String) throws -> [String: Any] {
    let data = Data(string.utf8)
    let object = try JSONSerialization.jsonObject(with: data)
    guard let dict = object as? [String: Any] else {
        throw ParsingError.unexpectedType
    }
    return dict
}

private enum ParsingError: Error {
    case unexpectedType
}

// MARK: - Argument Parsing

@Suite("Argument Parsing")
struct ArgumentParsingTests {

    @Test("No arguments exits 1 with usage on stderr")
    func noArguments() throws {
        let result = try DangerVerifyRunner.run()
        #expect(result.exitCode == 1)
        #expect(result.stderr.contains("Usage:"))
        #expect(result.stdout.isEmpty)
    }

    @Test("Missing operand exits 1")
    func missingOperand() throws {
        let result = try DangerVerifyRunner.run("statfs")
        #expect(result.exitCode == 1)
    }

    @Test("Too many arguments exits 1")
    func tooManyArguments() throws {
        let result = try DangerVerifyRunner.run("statfs", "/", "extra")
        #expect(result.exitCode == 1)
    }

    @Test("Unknown subcommand exits 1 with error message")
    func unknownSubcommand() throws {
        let result = try DangerVerifyRunner.run("bogus", "arg")
        #expect(result.exitCode == 1)
        #expect(result.stderr.contains("unknown subcommand"))
    }
}

// MARK: - statfs

@Suite("statfs")
struct StatfsTests {

    @Test("Root filesystem returns valid JSON with all flag keys")
    func rootFilesystem() throws {
        let result = try DangerVerifyRunner.run("statfs", "/")
        #expect(result.exitCode == 0)

        let json = try parseJSON(result.stdout)
        #expect(json["mount_point"] as? String == "/")
        #expect(json["raw_flags"] != nil)

        let flags = try #require(json["flags"] as? [String: Bool])
        #expect(flags.keys.contains("MNT_RDONLY"))
        #expect(flags.keys.contains("MNT_NOEXEC"))
        #expect(flags.keys.contains("MNT_NOSUID"))
        #expect(flags.keys.contains("MNT_NODEV"))
        #expect(flags.keys.contains("MNT_DONTBROWSE"))
        // Sealed System Volume is read-only
        #expect(flags["MNT_RDONLY"] == true)
    }

    @Test("Nonexistent path exits 2 with errno")
    func nonexistentPath() throws {
        let result = try DangerVerifyRunner.run("statfs", "/nonexistent_xyz")
        #expect(result.exitCode == 2)

        let json = try parseJSON(result.stdout)
        #expect(json["mount_point"] as? String == "/nonexistent_xyz")
        #expect(json["errno"] as? Int == 2)
        #expect(json["error"] != nil)
        #expect(json["flags"] == nil)
    }

    @Test("/tmp is writable (MNT_RDONLY is false)")
    func tmpIsWritable() throws {
        let result = try DangerVerifyRunner.run("statfs", "/tmp")
        #expect(result.exitCode == 0)

        let json = try parseJSON(result.stdout)
        let flags = try #require(json["flags"] as? [String: Bool])
        #expect(flags["MNT_RDONLY"] == false)
    }

    @Test("JSON output is pretty-printed with sorted keys")
    func jsonFormat() throws {
        let result = try DangerVerifyRunner.run("statfs", "/")
        #expect(result.exitCode == 0)

        // Pretty-printed JSON contains newlines
        #expect(result.stdout.contains("\n"))

        // Sorted keys: "flags" < "mount_point" < "raw_flags"
        let stdout = result.stdout
        let flagsRange = try #require(stdout.range(of: "\"flags\""))
        let mountRange = try #require(stdout.range(of: "\"mount_point\""))
        let rawRange = try #require(stdout.range(of: "\"raw_flags\""))
        #expect(flagsRange.lowerBound < mountRange.lowerBound)
        #expect(mountRange.lowerBound < rawRange.lowerBound)
    }
}

// MARK: - exectest

@Suite("exectest")
struct ExectestTests {

    @Test("Executable binary succeeds with errno 0")
    func executableBinary() throws {
        let result = try DangerVerifyRunner.run("exectest", "/usr/bin/true")
        #expect(result.exitCode == 0)

        let json = try parseJSON(result.stdout)
        #expect(json["errno"] as? Int == 0)
        #expect(json["noexec_enforced"] as? Bool == false)
    }

    @Test("Nonexistent path exits 2 with ENOENT")
    func nonexistentPath() throws {
        let result = try DangerVerifyRunner.run("exectest", "/nonexistent_xyz")
        #expect(result.exitCode == 2)

        let json = try parseJSON(result.stdout)
        #expect(json["path"] as? String == "/nonexistent_xyz")
        #expect(json["errno"] as? Int == 2)
        #expect(json["error"] as? String == "ENOENT")
    }

    @Test("Non-executable file returns EACCES with noexec_enforced true")
    func nonExecutableFile() throws {
        // /etc/hosts exists but lacks +x — posix_spawn returns EACCES (13)
        // Known limitation: can't distinguish missing +x from noexec mount
        let result = try DangerVerifyRunner.run("exectest", "/etc/hosts")
        #expect(result.exitCode == 0)

        let json = try parseJSON(result.stdout)
        #expect(json["errno"] as? Int == 13)
        #expect(json["error"] as? String == "EACCES")
        #expect(json["noexec_enforced"] as? Bool == true)
    }

    @Test("JSON schema has all required keys")
    func jsonSchema() throws {
        let result = try DangerVerifyRunner.run("exectest", "/usr/bin/true")
        #expect(result.exitCode == 0)

        let json = try parseJSON(result.stdout)
        #expect(json["path"] != nil)
        #expect(json["errno"] != nil)
        #expect(json["error"] != nil)
        let desc = try #require(json["description"] as? String)
        #expect(!desc.isEmpty)
        #expect(json["noexec_enforced"] != nil)
    }

    @Test("EACCES from actual noexec mount", .disabled("Requires noexec mount — run manually"))
    func noexecMount() throws {
        // To test: mount an SMB share or disk image with MNT_NOEXEC,
        // place an executable on it, then run exectest against it.
        // Expected: errno 13, error "EACCES", noexec_enforced true
        //
        // This is the tool's primary use case but cannot be tested in CI
        // because macOS CI runners lack noexec mounts. The nonExecutableFile
        // test above exercises the same code path via missing +x permissions,
        // which produces the same EACCES errno from posix_spawn(2).
    }

    @Test("Stdout has JSON, stderr is empty on success")
    func outputChannels() throws {
        let result = try DangerVerifyRunner.run("exectest", "/usr/bin/true")
        #expect(result.exitCode == 0)
        #expect(!result.stdout.isEmpty)
        #expect(result.stderr.isEmpty)
    }
}

// MARK: - Exit Code Contract

@Suite("Exit Code Contract")
struct ExitCodeContractTests {

    @Test("Exit 0 for successful operations")
    func successExitCode() throws {
        let statfsResult = try DangerVerifyRunner.run("statfs", "/")
        #expect(statfsResult.exitCode == 0)

        let exectestResult = try DangerVerifyRunner.run("exectest", "/usr/bin/true")
        #expect(exectestResult.exitCode == 0)

        // EACCES is a valid observation, not a runtime error — still exit 0
        let eaccesResult = try DangerVerifyRunner.run("exectest", "/etc/hosts")
        #expect(eaccesResult.exitCode == 0)
    }

    @Test("Exit 1 for usage errors")
    func usageExitCode() throws {
        let noArgs = try DangerVerifyRunner.run()
        #expect(noArgs.exitCode == 1)

        let unknown = try DangerVerifyRunner.run("bogus", "arg")
        #expect(unknown.exitCode == 1)
    }

    @Test("Exit 2 for runtime errors")
    func runtimeExitCode() throws {
        let badMount = try DangerVerifyRunner.run("statfs", "/nonexistent_xyz")
        #expect(badMount.exitCode == 2)

        let missingFile = try DangerVerifyRunner.run("exectest", "/nonexistent_xyz")
        #expect(missingFile.exitCode == 2)
    }
}

// MARK: - errnoName Coverage

// Note: The errnoName default branch (`"E\(err)"`) is untested. The
// FileManager.fileExists pre-check in runExectest intercepts most unusual
// errno scenarios before posix_spawn is reached. The branch is a 1-line
// string interpolation — not worth engineering a complex test scenario.

@Suite("errnoName Coverage")
struct ErrnoNameTests {

    @Test("ENOEXEC for non-binary executable file")
    func enoexec() throws {
        // Fixture: +x text file with no valid Mach-O header or shebang
        let testFile = URL(fileURLWithPath: #filePath)
        let packageRoot = testFile.deletingLastPathComponent().deletingLastPathComponent()
        let fixture = packageRoot
            .appendingPathComponent("Tests/Fixtures/not-a-binary").path

        let result = try DangerVerifyRunner.run("exectest", fixture)
        #expect(result.exitCode == 0)

        let json = try parseJSON(result.stdout)
        #expect(json["errno"] as? Int == 8)
        #expect(json["error"] as? String == "ENOEXEC")
        #expect(json["noexec_enforced"] as? Bool == false)
    }
}
