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


def discover_test_files(src_dir: Path | None) -> list[str]:
    """Return sorted relative POSIX paths for *.t files under src_dir/t (or **/t)."""
    if src_dir is None or not src_dir.exists():
        return []
    found: set[str] = set()
    t_dir = src_dir / "t"
    if t_dir.is_dir():
        for path in t_dir.rglob("*.t"):
            if path.is_file():
                found.add(path.relative_to(src_dir).as_posix())
    else:
        for path in src_dir.rglob("t/*.t"):
            if path.is_file():
                found.add(path.relative_to(src_dir).as_posix())
    return sorted(found)


def render_dist_build_bazel(
    dist_name: str,
    repo_name: str,
    is_requested: bool,
    has_xs: bool = False,
    test_files: list[str] | None = None,
) -> str:
    """Render the Stage 2 BUILD.bazel for a CPAN distribution."""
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
        "perl_library(",
        '    name = "dist",',
        '    srcs = glob(["lib/**/*.pm"], allow_empty = True),',
        '    visibility = ["//visibility:public"],',
        ")",
        "",
    ]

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
            '        "--",',
        ])
        for t_file in sorted_tests:
            lines.append(f'        "{t_file}",')
        lines.extend([
            "    ],",
        ])
        if shard_count > 1:
            lines.append(f"    shard_count = {shard_count},")
        lines.extend([
            '    deps = [":dist"],',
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
    args = parser.parse_args()

    test_files: list[str]
    if args.test_file:
        test_files = list(args.test_file)
    elif args.src_dir:
        test_files = discover_test_files(Path(args.src_dir))
    else:
        test_files = []

    content = render_dist_build_bazel(
        dist_name=args.dist,
        repo_name=args.dist,
        is_requested=args.requested,
        test_files=test_files,
    )
    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(content, encoding="utf-8")


if __name__ == "__main__":
    main()
