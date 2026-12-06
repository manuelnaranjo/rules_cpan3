"""Repository rules for rules_cpan distributions and hub repository."""

def sanitize_repo_name(name):
    """Sanitize distribution names for Bazel repository names.

    Args:
        name: Distribution name to sanitize.

    Returns:
        Sanitized repository name.
    """
    res = ""
    for i in range(len(name)):
        c = name[i]
        if (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9") or c in ["-", "_", "."]:
            res += c
        else:
            res += "_"
    return res

def sanitize_target_name(name):
    """Sanitize names for Bazel target names.

    Args:
        name: Name to sanitize.

    Returns:
        Sanitized target name.
    """
    res = ""
    for i in range(len(name)):
        c = name[i]
        if (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9") or c in ["-", "_"]:
            res += c
        else:
            res += "_"
    return res

def get_strip_prefix(url):
    """Computes strip prefix from archive url.

    Args:
        url: Archive URL.

    Returns:
        Computed strip prefix string.
    """
    filename = url.split("/")[-1]
    for ext in [".tar.gz", ".tgz", ".tar.bz2", ".tbz2", ".tar.xz", ".txz", ".zip"]:
        if filename.endswith(ext):
            return filename[:-len(ext)]
    return ""

def _is_manual_test(rel_path, clean_target_name, manual_patterns):
    if not manual_patterns:
        return False
    leaf = rel_path.split("/")[-1]
    for pat in manual_patterns:
        p = pat.strip()
        if p.startswith(":"):
            p = p[1:]
        if p == "*" or p == rel_path or p == leaf or p == clean_target_name:
            return True
        if p.endswith("*") and (rel_path.startswith(p[:-1]) or clean_target_name.startswith(p[:-1])):
            return True
        if p.startswith("*") and (rel_path.endswith(p[1:]) or clean_target_name.endswith(p[1:])):
            return True
    return False

def _find_test_files(ctx):
    t_path = ctx.path("t")
    if not t_path.exists:
        return []
    test_files = []
    dirs_to_visit = [t_path]
    for _ in range(100):
        if not dirs_to_visit:
            break
        current_dir = dirs_to_visit.pop(0)
        for child in current_dir.readdir():
            if child.is_dir:
                dirs_to_visit.append(child)
            elif child.basename.endswith(".t"):
                rel = str(child)[len(str(ctx.path(""))) + 1:]
                test_files.append(rel)
    return test_files

def _find_test_includes(ctx):
    t_path = ctx.path("t")
    if not t_path.exists:
        return []
    include_dirs = ["t"]
    for subdir in ["lib", "inc"]:
        candidate = ctx.path("t/" + subdir)
        if candidate.exists:
            include_dirs.append("t/" + subdir)
    return include_dirs

def _cpan_dist_repo_impl(ctx):
    url = ctx.attr.url
    sha256 = ctx.attr.sha256
    strip_prefix = ctx.attr.strip_prefix

    ctx.download_and_extract(
        url = url,
        sha256 = sha256,
        stripPrefix = strip_prefix if strip_prefix else "",
    )

    if not strip_prefix:
        entries = ctx.path(".").readdir()
        subdirs = [e for e in entries if e.is_dir and e.basename not in [".git", "external"]]
        files = [e for e in entries if not e.is_dir]
        if len(subdirs) == 1 and len(files) == 0:
            single_dir = subdirs[0]
            res = ctx.execute(["bash", "-c", 'shopt -s dotglob && mv "{dir}"/* . && rmdir "{dir}"'.format(dir = str(single_dir))])
            if res.return_code != 0:
                fail("Failed to flatten archive directory {}: {}".format(single_dir, res.stderr))

    for patch in ctx.attr.patches:
        ctx.patch(patch, strip = ctx.attr.patch_strip)

    test_files = _find_test_files(ctx)
    test_includes = _find_test_includes(ctx)

    dependencies = json.decode(ctx.attr.dependencies)
    all_dists_map = json.decode(ctx.attr.all_dists)
    manual_tests = json.decode(ctx.attr.manual_tests) if ctx.attr.manual_tests else []

    configure_deps = dependencies.get("configure", [])
    build_deps = dependencies.get("build", [])
    runtime_deps = dependencies.get("runtime", [])
    test_deps_names = dependencies.get("test", [])

    cc_deps = list(ctx.attr.cc_deps)
    for nd in ctx.attr.native_deps:
        if nd not in cc_deps:
            cc_deps.append(nd)
    cc_deps_set = {d: True for d in cc_deps}

    resolved_build_deps = []
    for d in configure_deps + build_deps + runtime_deps + cc_deps:
        if d == ctx.attr.dist_name:
            continue
        if d.startswith("@") or d.startswith("//") or d.startswith(":"):
            if d not in resolved_build_deps:
                resolved_build_deps.append(d)
        elif d in all_dists_map:
            target_label = "@" + all_dists_map[d] + "//:build"
            if target_label not in resolved_build_deps:
                resolved_build_deps.append(target_label)

    resolved_runtime_deps = []
    for d in runtime_deps:
        if d == ctx.attr.dist_name:
            continue
        if d in cc_deps_set:
            continue
        if d.startswith("@") or d.startswith("//") or d.startswith(":"):
            if d not in resolved_runtime_deps:
                resolved_runtime_deps.append(d)
        elif d in all_dists_map:
            target_label = "@" + all_dists_map[d] + "//:dist"
            if target_label not in resolved_runtime_deps:
                resolved_runtime_deps.append(target_label)

    resolved_runtime_data = [":build"]
    for d in cc_deps:
        if d not in resolved_runtime_data:
            resolved_runtime_data.append(d)

    resolved_test_deps = [":test_lib"]
    for d in test_deps_names + build_deps + configure_deps:
        if d == ctx.attr.dist_name:
            continue
        if d in cc_deps_set:
            continue
        if d.startswith("@") or d.startswith("//") or d.startswith(":"):
            if d not in resolved_test_deps:
                resolved_test_deps.append(d)
        elif d in all_dists_map:
            target_label = "@" + all_dists_map[d] + "//:dist"
            if target_label not in resolved_test_deps:
                resolved_test_deps.append(target_label)

    test_target_names = []
    test_blocks = []

    has_t_ffi = ctx.path("t/ffi").exists
    test_data_extra = ', ":t/ffi/libtest.so"' if has_t_ffi else ""

    for t_file in test_files:
        clean_name = t_file
        if clean_name.endswith(".t"):
            clean_name = clean_name[:-2]
        t_name = "test_" + sanitize_target_name(clean_name)
        is_manual = _is_manual_test(t_file, t_name, manual_tests)
        if not is_manual:
            test_target_names.append('":%s"' % t_name)
        tags_str = '\n    tags = ["manual"],' if is_manual else ""
        test_blocks.append("""perl_test(
    name = "{name}",
    size = "small",
    srcs = ["@rules_cpan//cpan:test_runner.pl"],
    args = ["{src}"],
    data = ["{src}"{extra_data}],{tags}
    deps = {deps},
)""".format(
            name = t_name,
            src = t_file,
            extra_data = test_data_extra,
            tags = tags_str,
            deps = json.encode(resolved_test_deps),
        ))

    suite_tags = '\n    tags = ["manual"],' if not test_target_names else ""

    has_conflicting_file = ctx.path(ctx.attr.dist_name).exists
    dist_alias = ""
    if not has_conflicting_file and ctx.attr.dist_name != "dist":
        dist_alias = """alias(
    name = "{dist_name}",
    actual = ":dist",
)
""".format(dist_name = ctx.attr.dist_name)

    tools = list(ctx.attr.tools)
    if ctx.attr.dist_name == "ExtUtils-PkgConfig":
        if "@pkg-config//:pkg-config" not in tools:
            tools.append("@pkg-config//:pkg-config")

    cc_load = 'load("@rules_cc//cc:defs.bzl", "cc_binary", "cc_library")\n' if has_t_ffi else ""
    t_ffi_lib = """
cc_library(
    name = "t_ffi_hdrs",
    hdrs = glob(["include/*.h", "t/ffi/*.h"], allow_empty = True),
    includes = ["include", "t/ffi"],
)

cc_binary(
    name = "t/ffi/libtest.so",
    srcs = glob(["t/ffi/*.c", "t/ffi/*.h"], allow_empty = True),
    linkshared = True,
    deps = [":t_ffi_hdrs"] + {cc_deps},
)
""".format(cc_deps = json.encode(list(ctx.attr.cc_deps))) if has_t_ffi else ""

    build_content = """# Auto-generated BUILD.bazel for {dist_name}
{cc_load}load("@rules_cpan//cpan:defs.bzl", "cpan_dist")
load("@rules_perl//perl:perl.bzl", "perl_library", "perl_test")

package(default_visibility = ["//visibility:public"])
{t_ffi_lib}

# 1. Custom foreign_cc build rule
cpan_dist(
    name = "build",
    dist_name = "{dist_name}",
    srcs = glob(["**"], exclude = [
        "BUILD.bazel",
        "BUILD",
        "WORKSPACE.bazel",
        "WORKSPACE",
        "MODULE.bazel",
    ] + {exclude_srcs}, allow_empty = True),
    deps = {build_deps},
    configure_args = {configure_args},
    env = {env},
    exclude_srcs = {exclude_srcs},
    tools = {tools},
)

# 2. Wrapped install directory into perl_library
perl_library(
    name = "dist",
    data = {runtime_data},
    includes = ["build/lib/perl5", "build/lib/perl5/x86_64-linux-thread-multi"],
    deps = [":build"] + {runtime_deps},
)

{dist_alias}
# Helper library providing distribution runtime and test helper sources
perl_library(
    name = "test_lib",
    srcs = glob(["t/**/*.pm", "t/*.pm"], allow_empty = True),
    data = glob(["**"], exclude = [
        "BUILD.bazel",
        "BUILD",
        "WORKSPACE.bazel",
        "WORKSPACE",
        "MODULE.bazel",
    ] + {exclude_srcs}, allow_empty = True),
    includes = {test_includes},
    deps = [":dist"],
)

# 3. Unit test targets for .t files in t/
{test_blocks}

test_suite(
    name = "test",{suite_tags}
    tests = [{tests_joined}],
)
""".format(
        dist_name = ctx.attr.dist_name,
        cc_load = cc_load,
        t_ffi_lib = t_ffi_lib,
        cc_deps = json.encode(list(ctx.attr.cc_deps)),
        dist_alias = dist_alias,
        build_deps = json.encode(resolved_build_deps),
        tools = json.encode(tools),
        runtime_data = json.encode(resolved_runtime_data),
        runtime_deps = json.encode(resolved_runtime_deps),
        test_includes = json.encode(test_includes),
        test_blocks = "\n\n".join(test_blocks),
        suite_tags = suite_tags,
        tests_joined = ", ".join(test_target_names),
        exclude_srcs = json.encode(list(ctx.attr.exclude_srcs)),
        configure_args = json.encode(list(ctx.attr.configure_args)),
        env = json.encode(dict(ctx.attr.env)),
    )

    if has_t_ffi:
        ctx.file("include/ffi_platypus_config.h", """#define SIZEOF_VOIDP 8
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include <stddef.h>
#include <unistd.h>
#include <stdbool.h>
""")
    ctx.file("BUILD.bazel", build_content)

cpan_dist_repo = repository_rule(
    doc = "Downloads and builds a CPAN distribution in an isolated repository using custom rules_foreign_cc.",
    implementation = _cpan_dist_repo_impl,
    attrs = {
        "all_dists": attr.string(
            doc = "JSON-encoded mapping of all distribution names to repo names in this hub.",
            default = "{}",
        ),
        "cc_deps": attr.string_list(
            doc = "List of native C/C++ dependencies to pass to cpan_dist and runtime data.",
            default = [],
        ),
        "tools": attr.string_list(
            doc = "List of executable tool targets to inject into PATH during build.",
            default = [],
        ),
        "configure_args": attr.string_list(
            doc = "Command-line arguments passed to Makefile.PL or Build.PL.",
            default = [],
        ),
        "dependencies": attr.string(
            doc = "JSON-encoded dependencies dictionary from lockfile.",
            default = "{}",
        ),
        "dist_name": attr.string(
            doc = "CPAN distribution name.",
            mandatory = True,
        ),
        "env": attr.string_dict(
            doc = "Environment variables exported during build/configure phase.",
            default = {},
        ),
        "exclude_srcs": attr.string_list(
            doc = "Patterns or files to exclude from distribution sources.",
            default = [],
        ),
        "hub_name": attr.string(
            doc = "CPAN hub name.",
            default = "cpan",
        ),
        "is_xs": attr.bool(
            doc = "Whether distribution contains XS code.",
            default = False,
        ),
        "manual_tests": attr.string(
            doc = "JSON-encoded list of manual test patterns or filenames.",
            default = "[]",
        ),
        "native_deps": attr.string_list(
            doc = "Alias for cc_deps: list of native C/C++ dependencies.",
            default = [],
        ),
        "patch_strip": attr.int(
            doc = "Strip prefix level for patch application (default 1).",
            default = 1,
        ),
        "patches": attr.label_list(
            doc = "Patch files to apply to the distribution source.",
            default = [],
        ),
        "provides": attr.string_list(
            doc = "Packages provided by this distribution.",
            default = [],
        ),
        "sha256": attr.string(
            doc = "SHA256 checksum of upstream archive.",
            mandatory = True,
        ),
        "strip_prefix": attr.string(
            doc = "Strip prefix for extracting the archive.",
            default = "",
        ),
        "url": attr.string(
            doc = "Upstream archive URL.",
            mandatory = True,
        ),
        "version": attr.string(
            doc = "Distribution version.",
            default = "",
        ),
    },
)

def _cpan_hub_repo_impl(ctx):
    direct_set = {d: True for d in ctx.attr.direct_deps}
    has_direct = len(direct_set) > 0

    root_lines = [
        "# Auto-generated hub repository for rules_cpan (%s)" % ctx.attr.hub_name,
        "",
        "package(default_visibility = [\"//visibility:public\"])",
        "",
    ]

    all_dists_keys = dict(ctx.attr.all_dists)
    declared_tests = []

    for dist_name, repo_name in all_dists_keys.items():
        is_direct = dist_name in direct_set or not has_direct
        vis = '["//visibility:public"]' if is_direct else '["//visibility:private"]'

        actual = "@{repo_name}//:dist".format(repo_name = repo_name)
        actual_test = "@{repo_name}//:test".format(repo_name = repo_name)

        root_lines.append("""alias(
    name = "{dist_name}",
    actual = "{actual}",
    visibility = {vis},
)

test_suite(
    name = "test_{dist_name}",
    tests = ["{actual_test}"],
    visibility = {vis},
)

test_suite(
    name = "{dist_name}_test",
    tests = ["{actual_test}"],
    visibility = {vis},
)
""".format(
            dist_name = dist_name,
            actual = actual,
            actual_test = actual_test,
            vis = vis,
        ))

        declared_tests.append(":{dist_name}_test".format(dist_name = dist_name))

        sub_content = """# Auto-generated package alias for {dist_name}
package(default_visibility = ["//visibility:public"])

alias(
    name = "{dist_name}",
    actual = "{actual}",
    visibility = {vis},
)

test_suite(
    name = "test",
    tests = ["{actual_test}"],
    visibility = {vis},
)
""".format(
            dist_name = dist_name,
            actual = actual,
            actual_test = actual_test,
            vis = vis,
        )
        ctx.file(dist_name + "/BUILD.bazel", sub_content)

    tests_items = ['"%s"' % t for t in sorted(declared_tests)]
    if tests_items:
        tests_str = "\n        " + ",\n        ".join(tests_items) + ",\n    "
    else:
        tests_str = ""

    root_lines.append("""test_suite(
    name = "all_tests",
    tags = ["-manual"],
    tests = [{tests_str}],
)

test_suite(
    name = "test-rules-cpan-modules",
    tags = ["-manual"],
    tests = [{tests_str}],
)
""".format(tests_str = tests_str))

    ctx.file("BUILD.bazel", "\n".join(root_lines))

cpan_hub_repo = repository_rule(
    doc = "Generates a clean hub repository providing distribution aliases with visibility controls.",
    implementation = _cpan_hub_repo_impl,
    attrs = {
        "all_dists": attr.string_dict(
            doc = "Mapping from distribution name to repo name.",
            default = {},
        ),
        "direct_deps": attr.string_list(
            doc = "Direct top-level dependencies exposed with public visibility.",
            default = [],
        ),
        "hub_name": attr.string(
            doc = "Configured name of this hub repository.",
            mandatory = True,
        ),
    },
)
