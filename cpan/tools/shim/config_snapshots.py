"""%Config::Config snapshots for supported target platforms (Linux & macOS)."""

from __future__ import annotations

PLATFORMS: dict[str, dict[str, str]] = {
    "linux_x86_64": {
        "osname": "linux",
        "archname": "x86_64-linux-gnu-thread-multi",
        "so": "so",
        "dlext": "so",
        "cc": "gcc",
        "ld": "gcc",
        "ptrsize": "8",
        "byteorder": "12345678",
        "path_sep": ":",
        "_exe": "",
    },
    "linux_arm64": {
        "osname": "linux",
        "archname": "aarch64-linux-gnu-thread-multi",
        "so": "so",
        "dlext": "so",
        "cc": "gcc",
        "ld": "gcc",
        "ptrsize": "8",
        "byteorder": "12345678",
        "path_sep": ":",
        "_exe": "",
    },
    "macos_arm64": {
        "osname": "darwin",
        "archname": "darwin-thread-multi-2level",
        "so": "dylib",
        "dlext": "bundle",
        "cc": "clang",
        "ld": "clang",
        "ptrsize": "8",
        "byteorder": "12345678",
        "path_sep": ":",
        "_exe": "",
    },
    "macos_x86_64": {
        "osname": "darwin",
        "archname": "darwin-thread-multi-2level",
        "so": "dylib",
        "dlext": "bundle",
        "cc": "clang",
        "ld": "clang",
        "ptrsize": "8",
        "byteorder": "12345678",
        "path_sep": ":",
        "_exe": "",
    },
}
