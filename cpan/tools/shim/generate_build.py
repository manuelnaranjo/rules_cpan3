"""Stage 2 BUILD.bazel generator for a single CPAN distribution.

Invoked by `run_binary` in `dists/<Dist>/BUILD.bazel` to produce an updated
`BUILD.bazel` with `perl_library`, `cpan_xs` (for XS modules using heuristics
from the Makefile.PL / Build.PL shims), optional `perl_test`, and self-updating
`run_binary` + `write_source_files` targets.
"""

from __future__ import annotations

import argparse
import fnmatch
import json
import math
import re
import shlex
from pathlib import Path
from typing import Any

from cpan.tools.shim.codegen import find_dist_root, find_repo_src_dir, run_shim_in_copy
from cpan.tools.shim.external_mapping import EXTERNAL_DEPS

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


def discover_test_files(src_dir: Path | None) -> tuple[str | None, list[str]]:
    """Return (dist_root_rel, sorted relative *.t paths) under src_dir."""
    dist_root, root_path = find_dist_root(src_dir)
    if root_path is None:
        return None, []
    t_dir = root_path / "t"
    if not t_dir.is_dir():
        return dist_root, []
    found = sorted(
        p.relative_to(root_path).as_posix()
        for p in t_dir.rglob("*.t")
        if p.is_file()
    )
    return dist_root, found


def _is_excluded(rel_posix: str, exclude_patterns: list[str]) -> bool:
    for pat in exclude_patterns:
        if fnmatch.fnmatch(rel_posix, pat):
            return True
        if pat.endswith("/**") and rel_posix.startswith(pat[:-2]):
            return True
    return False


NON_BUILD_PREFIXES = (
    "examples/",
    "example/",
    "eg/",
    "contrib/",
    "t/",
    "xt/",
    "inc/",
    "fallback/",
)


def _extract_shim_c_files(shim_data: dict[str, Any] | None) -> set[str] | None:
    """Extract explicit .c files from WriteMakefile C or OBJECT if specified."""
    if not shim_data:
        return None
    writes = shim_data.get("writes", [])
    if not writes:
        return None
    w = writes[0]
    explicit: set[str] = set()
    c_val = w.get("C")
    if isinstance(c_val, list):
        for item in c_val:
            if isinstance(item, str) and item.endswith(".c"):
                explicit.add(item)
    obj_val = w.get("OBJECT")
    if isinstance(obj_val, str) and "$(O_FILES)" not in obj_val:
        for tok in shlex.split(obj_val):
            tok_clean = tok.replace("$(OBJ_EXT)", ".o")
            if tok_clean.endswith(".o"):
                explicit.add(tok_clean[:-2] + ".c")
            elif tok_clean.endswith(".c"):
                explicit.add(tok_clean)
    return explicit or None


def discover_xs_files(
    root_path: Path | None,
    exclude_patterns: list[str] | None = None,
    shim_data: dict[str, Any] | None = None,
) -> dict[str, list[str]]:
    """Discover .xs, .c, header/textual_hdrs, and typemap files relative to root_path."""
    result: dict[str, list[str]] = {"xs": [], "cc_srcs": [], "hdrs": [], "typemaps": []}
    if root_path is None or not root_path.is_dir():
        return result
    excludes = exclude_patterns or []
    all_xs: list[str] = []
    all_c: list[str] = []
    included_xs: set[str] = set()
    included_c: set[str] = set()

    for p in sorted(root_path.rglob("*")):
        if not p.is_file():
            continue
        rel = p.relative_to(root_path).as_posix()
        if _is_excluded(rel, excludes):
            continue
        if p.suffix == ".xs":
            if rel.startswith(NON_BUILD_PREFIXES):
                continue
            if p.name == "constants.xs":
                result["hdrs"].append(rel)
            else:
                all_xs.append(rel)
                try:
                    content = p.read_text(encoding="utf-8", errors="ignore")
                    for m in re.finditer(r"^\s*INCLUDE:\s*(\S+)", content, re.MULTILINE):
                        inc_target = m.group(1).strip()
                        included_xs.add(inc_target)
                        included_xs.add(Path(inc_target).name)
                    for m in re.finditer(r'#\s*include\s*"([^"]+\.c)"', content):
                        c_target = m.group(1).strip()
                        included_c.add(c_target)
                        included_c.add(Path(c_target).name)
                except OSError:
                    pass
        elif p.suffix in {".h", ".hpp", ".inc", ".xsi", ".xsh"}:
            result["hdrs"].append(rel)
            if p.suffix in {".h", ".hpp"}:
                try:
                    content = p.read_text(encoding="utf-8", errors="ignore")
                    for m in re.finditer(r'#\s*include\s*"([^"]+\.c)"', content):
                        c_target = m.group(1).strip()
                        included_c.add(c_target)
                        included_c.add(Path(c_target).name)
                except OSError:
                    pass
        elif p.suffix == ".c" and not rel.startswith(NON_BUILD_PREFIXES):
            all_c.append(rel)
            try:
                content = p.read_text(encoding="utf-8", errors="ignore")
                for m in re.finditer(r'#\s*include\s*"([^"]+\.c)"', content):
                    c_target = m.group(1).strip()
                    included_c.add(c_target)
                    included_c.add(Path(c_target).name)
            except OSError:
                pass
        elif p.name.lower() in {"typemap", "typemap.local"}:
            result["typemaps"].append(rel)

    for rel in all_xs:
        if rel in included_xs or Path(rel).name in included_xs:
            result["hdrs"].append(rel)
        else:
            result["xs"].append(rel)

    xs_stems = {Path(x).stem for x in all_xs}
    explicit_c = _extract_shim_c_files(shim_data)

    for rel in all_c:
        if rel in included_c or Path(rel).name in included_c:
            result["hdrs"].append(rel)
            continue
        if explicit_c is not None:
            if rel in explicit_c or Path(rel).name in explicit_c:
                if Path(rel).stem not in xs_stems:
                    result["cc_srcs"].append(rel)
        elif "/" not in rel and Path(rel).stem not in xs_stems:
            result["cc_srcs"].append(rel)

    return result


def extract_xs_heuristics(dist_name: str, shim_data: dict[str, Any]) -> dict[str, Any]:
    """Extract output_loc, defines, copts, and includes from shim WriteMakefile/Module::Build data."""
    writes = shim_data.get("writes", [])
    write = writes[0] if writes else {}

    module_name = write.get("NAME") or write.get("module_name") or dist_name.replace("-", "::")
    parts = [p for p in str(module_name).split("::") if p]
    output_loc = f"auto/{'/'.join(parts)}/{parts[-1]}" if parts else f"auto/{dist_name}/{dist_name}"

    defines: list[str] = []
    raw_define = write.get("DEFINE") or ""
    if isinstance(raw_define, str) and raw_define.strip():
        for tok in shlex.split(raw_define):
            if tok.startswith("-D") and len(tok) > 2:
                defines.append(tok[2:])

    copts: list[str] = []
    raw_ccflags = write.get("CCFLAGS") or write.get("extra_compiler_flags") or ""
    if isinstance(raw_ccflags, str) and raw_ccflags.strip():
        copts = [t for t in shlex.split(raw_ccflags) if not t.startswith("-I/")]
    elif isinstance(raw_ccflags, list):
        copts = [str(t) for t in raw_ccflags if not str(t).startswith("-I/")]

    includes: list[str] = []
    raw_inc = write.get("INC") or ""
    if isinstance(raw_inc, str) and raw_inc.strip():
        for tok in shlex.split(raw_inc):
            if tok.startswith("-I") and len(tok) > 2:
                inc_dir = tok[2:]
                if not inc_dir.startswith("/"):
                    includes.append(inc_dir)

    return {
        "output_loc": output_loc,
        "defines": defines,
        "copts": copts,
        "includes": includes,
    }


def _repo_label(repo_name: str, dist_root: str | None, rel_path: str) -> str:
    full_rel = f"{dist_root}/{rel_path}" if dist_root else rel_path
    return f"@{repo_name}//:{full_rel}"


def _is_excluded(rel_path: str, patterns: list[str]) -> bool:
    for pat in patterns:
        if fnmatch.fnmatch(rel_path, pat):
            return True
        if pat.endswith("/**") and rel_path.startswith(pat[:-2]):
            return True
    return False


def render_dist_build_bazel(
    dist_name: str,
    repo_name: str,
    is_requested: bool,
    has_xs: bool = False,
    test_files: list[str] | None = None,
    dist_root: str | None = None,
    runtime_deps: list[str] | None = None,
    test_deps: list[str] | None = None,
    xs_files: dict[str, list[str]] | None = None,
    xs_heuristics: dict[str, Any] | None = None,
    generated_files: list[str] | None = None,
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

    ext = EXTERNAL_DEPS.get(dist_name, {})
    exclude_patterns = list(ext.get("exclude_srcs", []))
    cc_deps = list(ext.get("cc_deps", []))
    heur = xs_heuristics or {}
    gen_files = sorted(set(generated_files or []))
    raw_xs_info = xs_files or {"xs": [], "hdrs": [], "typemaps": [], "cc_srcs": []}
    xs_info = {
        k: [p for p in raw_xs_info.get(k, []) if not _is_excluded(p, exclude_patterns)]
        for k in ("xs", "hdrs", "typemaps", "cc_srcs")
    }
    emit_xs = has_xs and bool(xs_info.get("xs"))

    lines = [
        f'"""Generated BUILD.bazel for {dist_name}."""',
        "",
        'load("@bazel_lib//lib:run_binary.bzl", "run_binary")',
        'load("@bazel_lib//lib:write_source_files.bzl", "write_source_files")',
    ]
    if emit_xs:
        lines.append('load("@rules_cpan//cpan:defs.bzl", "cpan_xs")')
    lines.extend([
        'load("@rules_perl//perl:perl.bzl", "perl_library", "perl_test")',
        "",
        "filegroup(",
        '    name = "all_files",',
        '    srcs = glob(["**"], allow_empty = True),',
        '    visibility = ["//visibility:public"],',
        ")",
        "",
        'exports_files(glob(["**"], allow_empty = True) if package_name() == "" else [])',
        "",
        f'_SRC_FILES = [":all_files"] if package_name() == "" else ["@{repo_name}//:all_files"]',
        "",
    ])

    ext = EXTERNAL_DEPS.get(dist_name, {})
    cc_deps = list(ext.get("cc_deps", []))
    heur = xs_heuristics or {}
    gen_files = sorted(set(generated_files or []))

    if gen_files and emit_xs:
        lines.extend([
            "run_binary(",
            '    name = "codegen",',
            "    srcs = [",
            f'        "@{repo_name}//:all_files",',
            "    ],",
            f"    outs = {json.dumps(gen_files)},",
            "    args = [",
            f'        "--dist={dist_name}",',
        ])
        for gf in gen_files:
            lines.append(f'        "--gen={gf}:$(location {gf})",')
        lines.extend([
            "    ],",
            '    tool = "@rules_cpan//cpan/tools/shim:codegen",',
            ")",
            "",
        ])

    if emit_xs:
        exclude_cc_patterns = list(ext.get("exclude_cc_srcs", []))
        xs_srcs = [_repo_label(repo_name, dist_root, p) for p in xs_info["xs"]]
        cc_srcs = [
            _repo_label(repo_name, dist_root, p)
            for p in xs_info.get("cc_srcs", [])
            if not _is_excluded(p, exclude_cc_patterns)
        ]
        excluded_cc_hdrs = [
            _repo_label(repo_name, dist_root, p)
            for p in xs_info.get("cc_srcs", [])
            if _is_excluded(p, exclude_cc_patterns)
        ]
        gen_hdr_set = {gf for gf in gen_files if Path(gf).suffix in {".h", ".hpp", ".inc", ".exh", ".xs", ".xsi", ".c"}}
        hdr_srcs = [f":{gf}" for gf in sorted(gen_hdr_set)] + [
            _repo_label(repo_name, dist_root, p)
            for p in xs_info["hdrs"]
            if p not in gen_hdr_set
        ] + excluded_cc_hdrs
        typemap_srcs = [_repo_label(repo_name, dist_root, p) for p in xs_info["typemaps"]]
        extra_cfg_deps = [
            f"//dists/{d}:dist"
            for d in ext.get("configure_deps", [])
            if d != dist_name
        ]
        xs_deps = sorted(set(lib_dep_labels + extra_cfg_deps)) + cc_deps

        dist_version = dist_root.rsplit("-", 1)[-1] if dist_root and "-" in dist_root else "0.00"
        copts = list(heur.get("copts", [])) + list(ext.get("copts", [])) + [
            f'-DVERSION="{dist_version}"',
            f'-DXS_VERSION="{dist_version}"',
        ]
        linkopts = list(ext.get("linkopts", []))
        if ext.get("cxx"):
            copts.extend(["-x", "c++"])
            if "-lc++" not in linkopts:
                linkopts.append("-lc++")
        defines = list(heur.get("defines", [])) + list(ext.get("defines", []))
        includes = list(heur.get("includes", [])) + list(ext.get("includes", []))

        lines.extend([
            "cpan_xs(",
            '    name = "xs",',
            f"    srcs = {json.dumps(xs_srcs)},",
        ])
        if cc_srcs:
            lines.append(f"    cc_srcs = {json.dumps(cc_srcs)},")
        if copts:
            lines.append(f"    copts = {json.dumps(copts)},")
        if defines:
            lines.append(f"    defines = {json.dumps(defines)},")
        if includes:
            lines.append(f"    includes = {json.dumps(includes)},")
        if linkopts:
            lines.append(f"    linkopts = {json.dumps(linkopts)},")
        if heur.get("output_loc"):
            lines.append(f'    output_loc = "{heur["output_loc"]}",')
        if hdr_srcs:
            lines.append(f"    textual_hdrs = {json.dumps(hdr_srcs)},")
        if typemap_srcs:
            lines.append(f"    typemaps = {json.dumps(typemap_srcs)},")
        if xs_deps:
            lines.append(f"    deps = {json.dumps(xs_deps)},")
        dist_data = [":xs"] + [f":{gf}" for gf in sorted(gen_hdr_set)] + cc_deps
        lines.extend([
            ")",
            "",
            "perl_library(",
            '    name = "dist",',
            "    srcs = _SRC_FILES,",
            f"    data = {json.dumps(dist_data)},",
            '    visibility = ["//visibility:public"],',
        ])
        if lib_dep_labels:
            lines.append("    deps = [")
            for label in lib_dep_labels:
                lines.append(f'        "{label}",')
            lines.append("    ],")
        lines.extend([
            ")",
            "",
        ])
    else:
        lines.extend([
            "perl_library(",
            '    name = "dist",',
            "    srcs = _SRC_FILES,",
            '    visibility = ["//visibility:public"],',
        ])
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
            "    data = [",
            f'        "@{repo_name}//:all_files",',
            "    ],",
            "    args = [",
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
    if has_xs:
        lines.append('        "--is-xs",')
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
        "--is-xs",
        action="store_true",
        help="Whether this distribution contains XS/C/C++ code (emit cpan_xs).",
    )
    parser.add_argument(
        "--src-dir",
        default=None,
        help="Optional unpacked distribution source directory to scan for t/**/*.t and XS files.",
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

    src_dir = find_repo_src_dir(args.dist, args.src_dir)
    dist_root, root_path = find_dist_root(src_dir)
    test_files = list(args.test_file) if args.test_file else discover_test_files(src_dir)[1]

    xs_files: dict[str, list[str]] | None = None
    xs_heuristics: dict[str, Any] | None = None
    generated_files: list[str] = []
    is_xs = args.is_xs
    if is_xs:
        ext = EXTERNAL_DEPS.get(args.dist, {})
        shim_data, generated_files = run_shim_in_copy(root_path, extra_env=ext.get("env"))
        xs_files = discover_xs_files(
            root_path,
            exclude_patterns=ext.get("exclude_srcs"),
            shim_data=shim_data,
        )
        writes = shim_data.get("writes", [])
        if writes and isinstance(writes[0].get("XS"), dict) and len(writes[0]["XS"]) == 0:
            is_xs = False
        else:
            xs_heuristics = extract_xs_heuristics(args.dist, shim_data)

    content = render_dist_build_bazel(
        dist_name=args.dist,
        repo_name=args.dist,
        is_requested=args.requested,
        has_xs=is_xs,
        test_files=test_files,
        dist_root=dist_root,
        runtime_deps=args.dep,
        test_deps=args.test_dep,
        xs_files=xs_files,
        xs_heuristics=xs_heuristics,
        generated_files=generated_files,
    )
    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(content, encoding="utf-8")


if __name__ == "__main__":
    main()
