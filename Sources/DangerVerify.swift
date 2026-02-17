import Darwin
import Foundation

/// Kernel-level mount verification helper for `bin/danger`.
///
/// Subcommands:
///   statfs <mount-point>   — Query VFS flags via statfs(2), output as JSON
///   exectest <binary-path> — Attempt posix_spawn(2), report errno as JSON
@main
struct DangerVerify {

    static func main() {
        let args = CommandLine.arguments
        guard args.count == 3 else {
            usage()
            exit(1)
        }

        switch args[1] {
        case "statfs":
            runStatfs(mountPoint: args[2])
        case "exectest":
            runExectest(path: args[2])
        default:
            fputs("error: unknown subcommand '\(args[1])'\n", stderr)
            usage()
            exit(1)
        }
    }

    // MARK: - statfs

    /// Calls statfs(2) on the given mount point and reports kernel VFS flags as JSON.
    /// Single syscall, atomic — queries the kernel directly rather than parsing `mount` output.
    private static func runStatfs(mountPoint: String) {
        // statfs is both a type (struct) and a function in Darwin.
        // Unqualified statfs() with 0 args resolves to the struct init;
        // statfs(path, &buf) with 2 args resolves to the C function.
        var buf = statfs()
        let ret = statfs(mountPoint, &buf)
        guard ret == 0 else {
            let err = errno
            printJSON([
                "mount_point": mountPoint,
                "errno": err,
                "error": String(cString: strerror(err))
            ] as [String: Any])
            exit(2)
        }

        let flags = buf.f_flags
        printJSON([
            "mount_point": mountPoint,
            "raw_flags": flags,
            "flags": [
                "MNT_RDONLY": (flags & UInt32(MNT_RDONLY)) != 0,
                "MNT_NOEXEC": (flags & UInt32(MNT_NOEXEC)) != 0,
                "MNT_NOSUID": (flags & UInt32(MNT_NOSUID)) != 0,
                "MNT_NODEV": (flags & UInt32(MNT_NODEV)) != 0,
                "MNT_DONTBROWSE": (flags & UInt32(MNT_DONTBROWSE)) != 0
            ] as [String: Bool]
        ] as [String: Any])
    }

    // MARK: - exectest

    /// Attempts posix_spawn(2) on the given binary and reports the errno.
    /// posix_spawn returns the error number directly (not via global errno),
    /// giving unambiguous EACCES (13) confirmation for MNT_NOEXEC enforcement.
    private static func runExectest(path: String) {
        guard FileManager.default.fileExists(atPath: path) else {
            printJSON([
                "path": path,
                "errno": Int(ENOENT),
                "error": "ENOENT",
                "description": "test binary not found",
                "noexec_enforced": false
            ] as [String: Any])
            exit(2)
        }

        var pid: pid_t = 0
        let mutablePath = strdup(path)
        defer { free(mutablePath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [mutablePath, nil]

        // posix_spawn returns errno directly, not -1 + global errno
        let ret = posix_spawn(&pid, path, nil, nil, &argv, nil)

        if ret == 0 {
            // Process spawned successfully — noexec is NOT enforced
            var status: Int32 = 0
            waitpid(pid, &status, 0)
            printJSON([
                "path": path,
                "errno": 0,
                "error": "SUCCESS",
                "description": "binary executed — noexec NOT enforced",
                "noexec_enforced": false
            ] as [String: Any])
        } else {
            printJSON([
                "path": path,
                "errno": Int(ret),
                "error": errnoName(ret),
                "description": String(cString: strerror(ret)),
                "noexec_enforced": ret == EACCES
            ] as [String: Any])
        }
    }

    // MARK: - Helpers

    private static func errnoName(_ err: Int32) -> String {
        switch err {
        case EACCES: "EACCES"
        case ENOENT: "ENOENT"
        case ENOEXEC: "ENOEXEC"
        case EPERM: "EPERM"
        default: "E\(err)"
        }
    }

    private static func usage() {
        fputs("""
            Usage: danger-verify <subcommand> <argument>

            Subcommands:
              statfs <mount-point>    Query kernel VFS flags via statfs(2)
              exectest <binary-path>  Attempt posix_spawn(2), report errno

            \n
            """, stderr)
    }

    private static func printJSON(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(
            withJSONObject: dict,
            options: [.prettyPrinted, .sortedKeys]
        ),
            let string = String(data: data, encoding: .utf8)
        else {
            fputs("error: failed to serialise JSON\n", stderr)
            exit(2)
        }
        print(string)
    }
}
