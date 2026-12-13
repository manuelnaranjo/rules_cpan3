"""Stage 2 BUILD.bazel generator for a single CPAN distribution.

Invoked by `run_binary` in `dists/<Dist>/BUILD.bazel` to produce an updated
`BUILD.bazel` with `perl_library`, optional `perl_test`/`test_suite`, and
self-updating `run_binary` + `write_source_files` targets.
"""

from __future__ import annotations

import argparse
import math
from pathlib import Path

TESTS_PER_SHARD = 10
MAX_BAZEL_SHARDS = 50


def compute_shard_count(
    num_tests: int,
    per_shard: int = TESTS_PER_SHARD,
    max_shards: int = MAX_BAZEL_SHARDS,
) -> int:
    """Compute Bazel shard_count: 1 for <= 10 tests, else ceil(n / 10) capped at 50."""
    if num_tests <= per_shard:
        return 1
    return min(math.ceil(num_tests / per_shard), max_shards)


def find_repo_src_dir(repo_name: str, explicit_src_dir: str | None = None) -> Path | None:
    """Locate the unpacked external repo directory in the Bazel execroot."""
    if explicit_src_dir:
        p = Path(explicit_src_dir)
        return p if p.exists() else None
    external = Path("external")
    if not external.is_dir():
        return None
    for candidate in (external / f"+http_archive+{repo_name}", external / repo_name):
        if candidate.is_dir():
            return candidate
    for entry in sorted(external.iterdir()):
        if entry.is_dir() and entry.name.endswith(f"+{repo_name}"):
            return entry
    return None


def discover_test_files(src_dir: Path | None) -> tuple[str | None, list[str]]:
    """Return (dist_root_rel, sorted relative *.t paths) under src_dir."""
    if src_dir is None or not src_dir.exists():
        return None, []
    t_dir = src_dir / "t"
    if t_dir.is_dir():
        found = sorted(
            p.relative_to(src_dir).as_posix()
            for p in t_dir.rglob("*.t")
            if p.is_file()
        )
        return None, found

    # Handle tarballs extracted without strip_prefix (single top-level dir).
    subdirs = [d for d in sorted(src_dir.iterdir()) if d.is_dir() and not d.name.startswith(".")]
    for sub in subdirs:
        sub_t = sub / "t"
        if sub_t.is_dir():
            found = sorted(
                p.relative_to(sub).as_posix()
                for p in sub_t.rglob("*.t")
                if p.is_file()
            )
            if found:
                return sub.name, found
    return None, []


def render_dist_build_bazel(
    dist_name: str,
    repo_name: str,
    is_requested: bool,
    has_xs: bool = False,
    test_files: list[str] | None = None,
    dist_root: str | None = None,
    runtime_deps: list[str] | None = None,
    test_deps: list[str] | None = None,
) -> str:
    """Render the Stage 2 BUILD.bazel for a CPAN distribution."""
    sorted_runtime = sorted(set(d for d in (runtime_deps or []) if d != dist_name))
    runtime_set = set(sorted_runtime)
    sorted_test = sorted(
        set(d for d in (test_deps or []) if d != dist_name and d not in runtime_set)
    )
    all_test_dep_labels = [":dist"] + [
        f"//dists/{d}:dist" for d in sorted(runtime_set | set(sorted_test))
    ]
    lib_dep_labels = [f"//dists/{d}:dist" for d in sorted_runtime]

    lines = [
        f'"""Generated BUILD.bazel for {dist_name}."""',
        "",
        'load("@bazel_lib//lib:run_binary.bzl", "run_binary")',
        'load("@bazel_lib//lib:write_source_files.bzl", "write_source_files")',
        'load("@rules_perl//perl:perl.bzl", "perl_library", "perl_test")',
        "",
        "filegroup(",
        '    name = "all_files",',
        '    srcs = glob(["**"], allow_empty = True),',
        '    visibility = ["//visibility:public"],',
        ")",
        "",
        f'_SRC_FILES = [":all_files"] if package_name() == "" else ["@{repo_name}//:all_files"]',
        "",
        "perl_library(",
        '    name = "dist",',
        "    srcs = _SRC_FILES,",
        '    visibility = ["//visibility:public"],',
    ]
    if lib_dep_labels:
        lines.append("    deps = [")
        for label in lib_dep_labels:
            lines.append(f'        "{label}",')
        lines.append("    ],")
    lines.extend([
        ")",
        "",
    ])

    if is_requested and test_files:
        sorted_tests = sorted(test_files)
        shard_count = compute_shard_count(len(sorted_tests))
        lines.extend([
            "perl_test(",
            '    name = "test",',
            '    srcs = ["@rules_cpan//cpan/tools/shim:prove_runner.pl"],',
            '    main = "@rules_cpan//cpan/tools/shim:prove_runner.pl",',
            '    data = [',
            f'        "@{repo_name}//:all_files",',
            "    ],",
            '    args = [',
        ])
        if dist_root:
            lines.append(f'        "--dist-root={dist_root}",')
        lines.append('        "--",')
        for t_file in sorted_tests:
            lines.append(f'        "{t_file}",')
        lines.extend([
            "    ],",
        ])
        if shard_count > 1:
            lines.append(f"    shard_count = {shard_count},")
        lines.append("    deps = [")
        for label in all_test_dep_labels:
            lines.append(f'        "{label}",')
        lines.extend([
            "    ],",
            ")",
            "",
        ])

    lines.extend([
        "run_binary(",
        '    name = "generate_build",',
        "    srcs = [",
        f'        "@{repo_name}//:all_files",',
        "    ],",
        '    outs = ["BUILD.bazel.generated"],',
        "    args = [",
        f'        "--dist={dist_name}",',
        '        "--out=$(location BUILD.bazel.generated)",',
    ])
    if is_requested:
        lines.append('        "--requested",')
    for dep in sorted_runtime:
        lines.append(f'        "--dep={dep}",')
    for dep in sorted_test:
        lines.append(f'        "--test-dep={dep}",')
    lines.extend([
        "    ],",
        '    tool = "@rules_cpan//cpan/tools/shim:generate_build",',
        ")",
        "",
        "write_source_files(",
        '    name = "update",',
        "    files = {",
        '        "BUILD.bazel": ":generate_build",',
        "    },",
        '    visibility = ["//visibility:public"],',
        ")",
        "",
    ])
    return "\n".join(lines)


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate BUILD.bazel for a CPAN dist.")
    parser.add_argument("--dist", required=True, help="CPAN distribution name.")
    parser.add_argument("--out", required=True, help="Output BUILD.bazel path.")
    parser.add_argument(
        "--requested",
        action="store_true",
        help="Whether this distribution is requested in deps.txt (emit tests).",
    )
    parser.add_argument(
        "--src-dir",
        default=None,
        help="Optional unpacked distribution source directory to scan for t/**/*.t files.",
    )
    parser.add_argument(
        "--test-file",
        action="append",
        default=[],
        help="Explicit .t test file path (can be repeated; overrides --src-dir scan).",
    )
    parser.add_argument(
        "--dep",
        action="append",
        default=[],
        help="Runtime/configure CPAN distribution dependency (repeatable).",
    )
    parser.add_argument(
        "--test-dep",
        action="append",
        default=[],
        help="Build/test-only CPAN distribution dependency (repeatable).",
    )
    args = parser.parse_args()

    dist_root: str | None = None
    test_files: list[str]
    if args.test_file:
        test_files = list(args.test_file)
    else:
        src_dir = find_repo_src_dir(args.dist, args.src_dir)
        dist_root, test_files = discover_test_files(src_dir)

    content = render_dist_build_bazel(
        dist_name=args.dist,
        repo_name=args.dist,
        is_requested=args.requested,
        test_files=test_files,
        dist_root=dist_root,
        runtime_deps=args.dep,
        test_deps=args.test_dep,
    )
    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(content, encoding="utf-8")


if __name__ == "__main__":
    main()
