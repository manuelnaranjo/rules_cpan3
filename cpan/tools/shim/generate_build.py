"""Stage 2 BUILD.bazel generator for a single CPAN distribution.

Invoked by `run_binary` in `dists/<Dist>/BUILD.bazel` to produce an updated
`BUILD.bazel` with `perl_library`, optional `perl_test`/`test_suite`, and
self-updating `run_binary` + `write_source_files` targets.
"""

from __future__ import annotations

import argparse
from pathlib import Path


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
        test_targets = []
        for idx, t_file in enumerate(sorted(test_files)):
            t_name = f"test_{idx}"
            test_targets.append(f'":{t_name}"')
            lines.extend([
                "perl_test(",
                f'    name = "{t_name}",',
                f'    srcs = ["{t_file}"],',
                f'    main = "{t_file}",',
                '    deps = [":dist"],',
                ")",
                "",
            ])
        lines.extend([
            "test_suite(",
            '    name = "test",',
            f'    tests = [{", ".join(test_targets)}],',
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
    args = parser.parse_args()

    content = render_dist_build_bazel(
        dist_name=args.dist,
        repo_name=args.dist,
        is_requested=args.requested,
    )
    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(content, encoding="utf-8")


if __name__ == "__main__":
    main()
