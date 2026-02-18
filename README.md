# danger-verify

Kernel-level mount verification helper for
[`bin/danger`](https://github.com/0xmachos/dotfiles/blob/master/bin/danger).

Replaces indirect shell-based checks (grep on `mount` output, `$?` exit codes)
with direct syscall inspection: `statfs(2)` for VFS flags and `posix_spawn(2)`
for precise errno reporting.

## Why

`bin/danger` manages a research vault mounted via SMB with hardened mount
options (`noexec`, `nosuid`, `nodev`, `nobrowse`, `rdonly`). Verifying those
options matters:

| Approach | How it works | Limitation |
|----------|-------------|------------|
| `mount \| grep "noexec"` | Parses display strings | Indirect — `mount` output is derived from kernel flags, not the other way around |
| `"${test_bin}" 2>/dev/null; echo $?` | Checks exit code | Ambiguous — non-zero could be `EACCES`, `ENOENT`, `ENOEXEC`, or a crash |
| **`statfs(2)`** | Reads `f_flags` bitmask from kernel VFS | Authoritative — single syscall, atomic, queries the kernel directly |
| **`posix_spawn(2)`** | Returns errno as its return value | Unambiguous — `EACCES` (13) specifically confirms `MNT_NOEXEC` enforcement |

## Subcommands

### `statfs <mount-point>`

Queries kernel VFS flags via `statfs(2)`, outputs JSON.

```console
$ danger-verify statfs /Volumes/danger
{
  "flags" : {
    "MNT_DONTBROWSE" : true,
    "MNT_NODEV" : true,
    "MNT_NOEXEC" : true,
    "MNT_NOSUID" : true,
    "MNT_RDONLY" : true
  },
  "mount_point" : "/Volumes/danger",
  "raw_flags" : 1150341125
}
```

### `exectest <binary-path>`

Attempts `posix_spawn(2)` on the given binary, reports the exact errno as JSON.

```console
$ danger-verify exectest /Volumes/danger/.vault-test-exec
{
  "description" : "Permission denied",
  "errno" : 13,
  "error" : "EACCES",
  "noexec_enforced" : true,
  "path" : "/Volumes/danger/.vault-test-exec"
}
```

## Exit codes

| Code | Meaning |
|------|---------|
| 0 | Success — JSON result on stdout |
| 1 | Usage error (wrong arguments) |
| 2 | Runtime error (syscall failed, file not found) |

## Install

### From a release

Download the binary from the
[latest release](https://github.com/0xmachos/danger-verify/releases/latest)
and verify its build attestation:

```sh
gh release download --repo 0xmachos/danger-verify --pattern 'danger-verify' --dir /tmp/danger-verify
gh attestation verify /tmp/danger-verify/danger-verify --repo 0xmachos/danger-verify
sudo install -m 755 /tmp/danger-verify/danger-verify /usr/local/bin/danger-verify
```

### From source

Requires Xcode Command Line Tools.

```sh
swift build -c release
sudo install -m 755 .build/release/danger-verify /usr/local/bin/danger-verify
```

### Via [bittersweet](https://github.com/0xmachos/dotfiles)

```sh
bittersweet danger-verify
```

## Requirements

- macOS 15+
- Swift 6.0+
