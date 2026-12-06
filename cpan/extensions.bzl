"""Module extensions for rules_cpan"""

load(
    "//cpan/private:repo_rules.bzl",
    "cpan_dist_repo",
    "cpan_hub_repo",
    "sanitize_repo_name",
)

def _cpan_impl(module_ctx):
    seen_hubs = {}

    overrides = {}
    for mod in module_ctx.modules:
        all_tags = []
        if hasattr(mod.tags, "override"):
            all_tags.extend(mod.tags.override)
        if hasattr(mod.tags, "inject"):
            all_tags.extend(mod.tags.inject)

        for tag in all_tags:
            dist = getattr(tag, "distribution", None)
            if not dist:
                continue
            hub = getattr(tag, "hub", "cpan")
            key = (hub, dist)
            if key not in overrides:
                overrides[key] = {
                    "build_deps": [],
                    "cc_deps": [],
                    "configure_args": [],
                    "configure_deps": [],
                    "env": {},
                    "exclude_srcs": [],
                    "extra_loads": [],
                    "extra_targets": "",
                    "manual_tests": [],
                    "patch_strip": 1,
                    "patches": [],
                    "runtime_deps": [],
                    "test_data": [],
                    "test_deps": [],
                    "tools": [],
                }
            overrides[key]["patches"].extend(getattr(tag, "patches", []))
            if hasattr(tag, "patch_strip") and tag.patch_strip:
                overrides[key]["patch_strip"] = tag.patch_strip
            overrides[key]["manual_tests"].extend(getattr(tag, "manual_tests", []))
            overrides[key]["extra_loads"].extend(getattr(tag, "extra_loads", []))
            if getattr(tag, "extra_targets", ""):
                overrides[key]["extra_targets"] += "\n" + tag.extra_targets
            overrides[key]["test_data"].extend(getattr(tag, "test_data", []))

            if hasattr(tag, "cc_deps"):
                overrides[key]["cc_deps"].extend([str(d) for d in getattr(tag, "cc_deps", [])])
            if hasattr(tag, "native_deps"):
                overrides[key]["cc_deps"].extend([str(d) for d in getattr(tag, "native_deps", [])])
            if hasattr(tag, "tools"):
                overrides[key]["tools"].extend([str(d) for d in getattr(tag, "tools", [])])

            if hasattr(tag, "configure_args"):
                for arg in getattr(tag, "configure_args", []):
                    if arg not in overrides[key]["configure_args"]:
                        overrides[key]["configure_args"].append(arg)

            if hasattr(tag, "exclude_srcs"):
                for pat in getattr(tag, "exclude_srcs", []):
                    if pat not in overrides[key]["exclude_srcs"]:
                        overrides[key]["exclude_srcs"].append(pat)

            if hasattr(tag, "env"):
                for k, v in getattr(tag, "env", {}).items():
                    overrides[key]["env"][k] = v

            for phase in ["configure", "build", "runtime", "test"]:
                attr_name = phase + "_deps"
                if hasattr(tag, attr_name):
                    overrides[key][attr_name].extend(getattr(tag, attr_name, []))

            if hasattr(tag, "deps"):
                overrides[key]["runtime_deps"].extend(getattr(tag, "deps", []))

            if hasattr(tag, "dependencies"):
                dep_dict = getattr(tag, "dependencies", {})
                for phase, deps in dep_dict.items():
                    if phase in ["cc", "cc_deps", "native", "native_deps"]:
                        overrides[key]["cc_deps"].extend(deps)
                        continue
                    target_phase = phase if phase.endswith("_deps") else phase + "_deps"
                    if target_phase in overrides[key]:
                        overrides[key][target_phase].extend(deps)

            if hasattr(tag, "target") and tag.target:
                overrides[key]["runtime_deps"].append(str(tag.target))

    for mod in module_ctx.modules:
        for install in mod.tags.install:
            hub_name = install.name
            if hub_name in seen_hubs:
                continue
            seen_hubs[hub_name] = True

            distributions = {}
            root_dependencies = []
            if install.lock:
                lock_content = module_ctx.read(install.lock)
                lock_data = json.decode(lock_content)
                distributions = lock_data.get("distributions", {})
                root_dependencies = lock_data.get("root_dependencies", [])

            # Determine direct dependencies (distributions from root_dependencies)
            direct_deps = {}
            for item in root_dependencies:
                dist = item.split(" ")[0]
                if dist in distributions:
                    direct_deps[dist] = True
                else:
                    for d in distributions.keys():
                        if item.startswith(d):
                            direct_deps[d] = True

            all_dists = {}
            for dist_name in distributions.keys():
                all_dists[dist_name] = hub_name + "__" + sanitize_repo_name(dist_name)

            # Declare repository for each distribution in lockfile
            for dist_name, dist_info in distributions.items():
                repo_name = all_dists[dist_name]
                dist_override = overrides.get((hub_name, dist_name), {})

                base_deps = dist_info.get("dependencies", {})
                merged_deps = {}
                for phase in ["configure", "build", "runtime", "test"]:
                    phase_deps = list(base_deps.get(phase, []))
                    extra_deps = dist_override.get(phase + "_deps", [])
                    for d in extra_deps:
                        if d not in phase_deps:
                            phase_deps.append(d)
                    merged_deps[phase] = phase_deps

                cpan_dist_repo(
                    name = repo_name,
                    dist_name = dist_name,
                    version = dist_info.get("version", ""),
                    url = dist_info.get("url", ""),
                    sha256 = dist_info.get("sha256", ""),
                    strip_prefix = dist_info.get("strip_prefix", ""),
                    is_xs = dist_info.get("is_xs", False),
                    provides = dist_info.get("provides", []),
                    dependencies = json.encode(merged_deps),
                    all_dists = json.encode(all_dists),
                    manual_tests = json.encode(dist_override.get("manual_tests", dist_info.get("manual_tests", []))),
                    patches = dist_override.get("patches", []),
                    patch_strip = dist_override.get("patch_strip", 1),
                    cc_deps = dist_override.get("cc_deps", []),
                    tools = dist_override.get("tools", []),
                    configure_args = dist_override.get("configure_args", []),
                    env = dist_override.get("env", {}),
                    exclude_srcs = dist_override.get("exclude_srcs", []),
                    extra_loads = dist_override.get("extra_loads", []),
                    extra_targets = dist_override.get("extra_targets", ""),
                    test_data = dist_override.get("test_data", []),
                    hub_name = hub_name,
                )

            # Instantiate hub repository rule
            cpan_hub_repo(
                name = hub_name,
                hub_name = hub_name,
                direct_deps = direct_deps.keys(),
                all_dists = all_dists,
            )

    return module_ctx.extension_metadata(
        reproducible = True,
    )

override_tag = tag_class(
    doc = "Overrides settings for a CPAN distribution (patches, manual tests, dependencies, etc.).",
    attrs = {
        "build_deps": attr.string_list(
            doc = "List of build dependencies (distributions or target labels) to inject.",
            default = [],
        ),
        "cc_deps": attr.label_list(
            doc = "List of native C/C++ target labels to inject for building and runtime data.",
            default = [],
        ),
        "tools": attr.label_list(
            doc = "List of executable tool targets to inject into PATH during build.",
            default = [],
        ),
        "configure_args": attr.string_list(
            doc = "List of command-line arguments to pass to Makefile.PL or Build.PL.",
            default = [],
        ),
        "configure_deps": attr.string_list(
            doc = "List of configure dependencies (distributions or target labels) to inject.",
            default = [],
        ),
        "dependencies": attr.string_list_dict(
            doc = "Dictionary mapping lifecycle phase ('configure', 'build', 'runtime', 'test') to dependency lists.",
            default = {},
        ),
        "deps": attr.string_list(
            doc = "List of runtime dependencies (distributions or target labels) to inject.",
            default = [],
        ),
        "distribution": attr.string(
            doc = "CPAN distribution name.",
            mandatory = True,
        ),
        "env": attr.string_dict(
            doc = "Dictionary of build and configure environment variables.",
            default = {},
        ),
        "exclude_srcs": attr.string_list(
            doc = "List of glob patterns or file paths to exclude from distribution sources.",
            default = [],
        ),
        "hub": attr.string(
            doc = "Name of the hub repository.",
            default = "cpan",
        ),
        "manual_tests": attr.string_list(
            doc = "List of test patterns or filenames to mark manual.",
            default = [],
        ),
        "native_deps": attr.label_list(
            doc = "Alias for cc_deps: list of native C/C++ target labels.",
            default = [],
        ),
        "patch_strip": attr.int(
            doc = "Strip prefix level for patch application (default 1).",
            default = 1,
        ),
        "patches": attr.label_list(
            doc = "List of patch labels to apply to the distribution source.",
            default = [],
        ),
        "runtime_deps": attr.string_list(
            doc = "List of runtime dependencies (distributions or target labels) to inject.",
            default = [],
        ),
        "target": attr.label(
            doc = "Bazel target label to inject as runtime dependency.",
            mandatory = False,
        ),
        "test_deps": attr.string_list(
            doc = "List of test dependencies (distributions or target labels) to inject.",
            default = [],
        ),
        "extra_loads": attr.string_list(
            doc = "List of extra load() statements to inject into the generated BUILD.bazel.",
            default = [],
        ),
        "extra_targets": attr.string(
            doc = "Extra BUILD.bazel target definitions to inject into the generated BUILD.bazel.",
            default = "",
        ),
        "test_data": attr.string_list(
            doc = "List of extra data targets to pass to perl_test rules.",
            default = [],
        ),
    },
)

inject_tag = tag_class(
    doc = "Injects or overrides settings for a CPAN distribution (patches, manual tests, dependencies, etc.).",
    attrs = {
        "build_deps": attr.string_list(
            doc = "List of build dependencies (distributions or target labels) to inject.",
            default = [],
        ),
        "cc_deps": attr.label_list(
            doc = "List of native C/C++ target labels to inject for building and runtime data.",
            default = [],
        ),
        "tools": attr.label_list(
            doc = "List of executable tool targets to inject into PATH during build.",
            default = [],
        ),
        "configure_args": attr.string_list(
            doc = "List of command-line arguments to pass to Makefile.PL or Build.PL.",
            default = [],
        ),
        "configure_deps": attr.string_list(
            doc = "List of configure dependencies (distributions or target labels) to inject.",
            default = [],
        ),
        "dependencies": attr.string_list_dict(
            doc = "Dictionary mapping lifecycle phase ('configure', 'build', 'runtime', 'test') to dependency lists.",
            default = {},
        ),
        "deps": attr.string_list(
            doc = "List of runtime dependencies (distributions or target labels) to inject.",
            default = [],
        ),
        "distribution": attr.string(
            doc = "CPAN distribution name.",
            mandatory = False,
        ),
        "env": attr.string_dict(
            doc = "Dictionary of build and configure environment variables.",
            default = {},
        ),
        "exclude_srcs": attr.string_list(
            doc = "List of glob patterns or file paths to exclude from distribution sources.",
            default = [],
        ),
        "hub": attr.string(
            doc = "Name of the hub repository.",
            default = "cpan",
        ),
        "manual_tests": attr.string_list(
            doc = "List of test patterns or filenames to mark manual.",
            default = [],
        ),
        "native_deps": attr.label_list(
            doc = "Alias for cc_deps: list of native C/C++ target labels.",
            default = [],
        ),
        "patch_strip": attr.int(
            doc = "Strip prefix level for patch application (default 1).",
            default = 1,
        ),
        "patches": attr.label_list(
            doc = "List of patch labels to apply to the distribution source.",
            default = [],
        ),
        "runtime_deps": attr.string_list(
            doc = "List of runtime dependencies (distributions or target labels) to inject.",
            default = [],
        ),
        "target": attr.label(
            doc = "Bazel target label to inject as runtime dependency.",
            mandatory = False,
        ),
        "test_deps": attr.string_list(
            doc = "List of test dependencies (distributions or target labels) to inject.",
            default = [],
        ),
        "extra_loads": attr.string_list(
            doc = "List of extra load() statements to inject into the generated BUILD.bazel.",
            default = [],
        ),
        "extra_targets": attr.string(
            doc = "Extra BUILD.bazel target definitions to inject into the generated BUILD.bazel.",
            default = "",
        ),
        "test_data": attr.string_list(
            doc = "List of extra data targets to pass to perl_test rules.",
            default = [],
        ),
    },
)

install_tag = tag_class(
    doc = "Defines a CPAN hub repository and installs dependencies from a lockfile.",
    attrs = {
        "injected": attr.string_keyed_label_dict(
            doc = "Optional mapping for backwards compatibility.",
            default = {},
        ),
        "lock": attr.label(
            doc = "Label to cpan.lock.json lockfile.",
            mandatory = False,
        ),
        "name": attr.string(
            doc = "Name of the hub repository.",
            default = "cpan",
        ),
    },
)

cpan = module_extension(
    doc = "Module extension for hermetic CPAN dependency installation.",
    implementation = _cpan_impl,
    tag_classes = {
        "inject": inject_tag,
        "install": install_tag,
        "override": override_tag,
    },
)
