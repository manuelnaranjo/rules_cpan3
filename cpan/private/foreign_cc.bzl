"""Custom foreign_cc build rule for CPAN distributions using hermetic perl and ape tools."""

load("@bazel_skylib//lib:paths.bzl", "paths")
load("@rules_cc//cc:action_names.bzl", "ACTION_NAMES")
load("@rules_cc//cc:defs.bzl", "CcInfo", "cc_common")
load("@rules_cc//cc:find_cc_toolchain.bzl", "find_cc_toolchain")
load("@rules_foreign_cc//foreign_cc:providers.bzl", "ForeignCcArtifactInfo", "ForeignCcDepsInfo")
load("@rules_perl//perl:perl_info.bzl", "PerlInfo")

CpanToolsInfo = provider(
    doc = "Propagates build-time executable tools across CPAN dependencies.",
    fields = {
        "tools": "depset of executable tool files to inject into PATH",
    },
)

_DEFAULT_APE_TOOLS = [
    "@ape//ape:make",
    "@ape//ape:sed",
    "@ape//ape:grep",
    "@ape//ape:awk",
    "@ape//ape:tar",
    "@ape//ape:patch",
    "@ape//ape:cat",
    "@ape//ape:cp",
    "@ape//ape:mv",
    "@ape//ape:rm",
    "@ape//ape:mkdir",
    "@ape//ape:diff",
    "@ape//ape:find",
    "@ape//ape:uname",
    "@ape//ape:echo",
]

def _cpan_tools_aspect_impl(target, ctx):
    if CpanToolsInfo in target:
        return []
    transitive_tools = []
    if hasattr(ctx.rule.attr, "deps"):
        for dep in ctx.rule.attr.deps:
            if CpanToolsInfo in dep:
                transitive_tools.append(dep[CpanToolsInfo].tools)
    return [CpanToolsInfo(tools = depset(transitive = transitive_tools))]

cpan_tools_aspect = aspect(
    implementation = _cpan_tools_aspect_impl,
    attr_aspects = ["deps"],
)

def _cpan_dist_impl(ctx):
    out_dir = ctx.actions.declare_directory(ctx.label.name)

    perl_toolchain = ctx.toolchains["@rules_perl//perl:toolchain_type"].perl_runtime
    perl_interpreter = perl_toolchain.interpreter
    perl_runtime = perl_toolchain.runtime

    # Gather inputs
    transitive_inputs = [
        perl_runtime,
        depset([perl_interpreter]),
        depset(ctx.files._tools),
        depset(ctx.files.srcs),
    ]

    dep_artifacts = []
    dep_include_paths = []
    dep_cc_infos = []
    cc_include_paths = []
    cc_lib_paths = []
    native_lib_links = []
    pc_libs = {}
    for dep in ctx.attr.deps:
        transitive_inputs.append(dep[DefaultInfo].files)
        transitive_inputs.append(dep[DefaultInfo].default_runfiles.files)
        if ForeignCcDepsInfo in dep:
            dep_artifacts.append(dep[ForeignCcDepsInfo].artifacts)
        if PerlInfo in dep:
            for inc in dep[PerlInfo].includes.to_list():
                dep_include_paths.append(inc)
        if CcInfo in dep:
            cc_info = dep[CcInfo]
            dep_cc_infos.append(cc_info)
            transitive_inputs.append(cc_info.compilation_context.headers)
            for inc in (
                cc_info.compilation_context.includes.to_list() +
                cc_info.compilation_context.quote_includes.to_list() +
                cc_info.compilation_context.system_includes.to_list()
            ):
                if inc not in cc_include_paths:
                    cc_include_paths.append(inc)
            if dep.label.workspace_root and dep.label.workspace_root not in cc_include_paths:
                cc_include_paths.append(dep.label.workspace_root)
            for li in cc_info.linking_context.linker_inputs.to_list():
                for lib in li.libraries:
                    dyn_lib = lib.dynamic_library
                    if dyn_lib:
                        native_lib_links.append('cp -fL "$(pwd)/{path}" "$NATIVE_LIBS_DIR/{basename}"'.format(
                            path = dyn_lib.path,
                            basename = dyn_lib.basename,
                        ))
                        resolved_dyn = lib.resolved_symlink_dynamic_library
                        if resolved_dyn and resolved_dyn.basename != dyn_lib.basename:
                            native_lib_links.append('ln -sf "{basename}" "$NATIVE_LIBS_DIR/{resolved_basename}"'.format(
                                basename = dyn_lib.basename,
                                resolved_basename = resolved_dyn.basename,
                            ))
                        name_for_pc = resolved_dyn.basename if resolved_dyn else dyn_lib.basename
                        so_base = None
                        if name_for_pc.startswith("lib") and name_for_pc.endswith(".so"):
                            so_base = name_for_pc[:-3]
                        elif name_for_pc.startswith("lib") and ".so." in name_for_pc:
                            so_base = name_for_pc.split(".so.", 1)[0]
                            native_lib_links.append('ln -sf "{basename}" "$NATIVE_LIBS_DIR/{so_base}.so"'.format(
                                basename = dyn_lib.basename,
                                so_base = so_base,
                            ))
                        if so_base:
                            stripped_name = so_base[3:]
                            lib_flag = "-l" + stripped_name
                            pc_libs[so_base] = [lib_flag]
                            if stripped_name not in pc_libs:
                                pc_libs[stripped_name] = [lib_flag]
                            label_pc_name = dep.label.name.split("/")[-1]
                            if label_pc_name and label_pc_name not in pc_libs:
                                pc_libs[label_pc_name] = [lib_flag]
                            if stripped_name.startswith("lib"):
                                native_lib_links.append('ln -sf "{basename}" "$NATIVE_LIBS_DIR/{alias}.so"'.format(
                                    basename = dyn_lib.basename,
                                    alias = stripped_name,
                                ))
                        transitive_inputs.append(depset([dyn_lib]))
                        if dyn_lib.dirname not in cc_lib_paths:
                            cc_lib_paths.append(dyn_lib.dirname)
                    if lib.resolved_symlink_dynamic_library:
                        transitive_inputs.append(depset([lib.resolved_symlink_dynamic_library]))
                        if lib.resolved_symlink_dynamic_library.dirname not in cc_lib_paths:
                            cc_lib_paths.append(lib.resolved_symlink_dynamic_library.dirname)
                    if lib.interface_library:
                        transitive_inputs.append(depset([lib.interface_library]))
                        if lib.interface_library.dirname not in cc_lib_paths:
                            cc_lib_paths.append(lib.interface_library.dirname)

        # Also collect directories from DefaultInfo files and runfiles
        for f in dep[DefaultInfo].files.to_list() + dep[DefaultInfo].default_runfiles.files.to_list():
            if f.is_directory or f.basename == "build":
                dep_include_paths.append(f.path + "/lib/perl5")
                transitive_inputs.append(depset([f]))
            elif f.extension == "pm":
                transitive_inputs.append(depset([f]))
                idx = f.path.find("/lib/")
                if idx != -1:
                    dep_include_paths.append(f.path[:idx + 4])
                elif f.dirname and f.dirname.count("/") <= 3:
                    dep_include_paths.append(f.dirname)

    all_artifacts = depset(transitive = dep_artifacts)
    for art in all_artifacts.to_list():
        dep_include_paths.append(art.gen_dir.path + "/lib/perl5")
        transitive_inputs.append(depset([art.gen_dir]))
        if art.include_dir_name:
            inc_path = art.gen_dir.path + "/" + art.include_dir_name
            if inc_path not in cc_include_paths:
                cc_include_paths.append(inc_path)
        if art.lib_dir_name:
            lib_path = art.gen_dir.path + "/" + art.lib_dir_name
            if lib_path not in cc_lib_paths:
                cc_lib_paths.append(lib_path)

    seen_paths = {}
    unique_include_paths = []
    for inc in dep_include_paths:
        if inc not in seen_paths:
            seen_paths[inc] = True
            unique_include_paths.append(inc)

    # Locate source directory containing top-level Makefile.PL or Build.PL
    src_root = ""
    min_depth = 999999
    for f in ctx.files.srcs:
        if f.basename in ["Makefile.PL", "Build.PL"]:
            depth = len(f.dirname.split("/")) if f.dirname else 0
            if depth < min_depth:
                min_depth = depth
                src_root = f.dirname

    if not src_root and ctx.files.srcs:
        min_depth = 999999
        for f in ctx.files.srcs:
            depth = len(f.dirname.split("/")) if f.dirname else 0
            if depth < min_depth:
                min_depth = depth
                src_root = f.dirname

    tool_links = []
    for tool in ctx.files._tools:
        tool_links.append('ln -sf "$(pwd)/{path}" "$TOOLS_DIR/{basename}"'.format(
            path = tool.path,
            basename = tool.basename,
        ))

    script_lines = [
        "#!/usr/bin/env bash",
        "set -euo pipefail",
        "",
        "# Set up hermetic tools from @ape and rules_perl",
        'TOOLS_DIR="$(mktemp -d -t cpan_tools_XXXXXX)"',
        'BUILD_DIR="$(mktemp -d -t cpan_build_XXXXXX)"',
        'OUT_ABS="$(readlink -f "{out_dir}")"'.format(out_dir = out_dir.path),
        'mkdir -p "$OUT_ABS/lib/perl5"',
        'cleanup() { rm -rf "$TOOLS_DIR" "$BUILD_DIR"; }',
        "trap cleanup EXIT",
        "",
    ]
    script_lines.extend(tool_links)
    script_lines.extend([
        'if [ -f "$TOOLS_DIR/make" ] && [ ! -f "$TOOLS_DIR/gmake" ]; then',
        '    ln -sf "$TOOLS_DIR/make" "$TOOLS_DIR/gmake"',
        "fi",
        'ln -sf "$(pwd)/{perl}" "$TOOLS_DIR/perl"'.format(perl = perl_interpreter.path),
        'ln -sf "$(pwd)/{perl}" "$TOOLS_DIR/perl5"'.format(perl = perl_interpreter.path),
        'cat > "$TOOLS_DIR/pod2markdown" <<\'EOF\'\n#!/usr/bin/env bash\nexit 0\nEOF',
        'chmod +x "$TOOLS_DIR/pod2markdown"',
    ])
    transitive_tools = [depset(ctx.files.tools)]
    for dep in ctx.attr.deps:
        if CpanToolsInfo in dep:
            transitive_tools.append(dep[CpanToolsInfo].tools)
    all_tools = depset(transitive = transitive_tools)

    for tool in all_tools.to_list():
        if "/share/" in tool.path or "/doc/" in tool.path:
            continue
        script_lines.append('if [ -x "$(pwd)/{path}" ] && [ ! -d "$(pwd)/{path}" ]; then ln -sf "$(pwd)/{path}" "$TOOLS_DIR/{name}"; fi'.format(
            path = tool.path,
            name = tool.basename,
        ))
    script_lines.extend([
        'export PATH="$TOOLS_DIR:$PATH"',
        "",
        "# Force Alien::Build to use system libraries and disable Alien::Build::Plugin::Download::*",
        "export ALIEN_INSTALL_TYPE=system",
        "",
        "# Allow inc::Module::Install and local config files in @INC (Perl 5.26+ compatibility)",
        "export PERL_USE_UNSAFE_INC=1",
        "export PERL_AUTOINSTALL=--skipdeps",
        "export PERL_MM_USE_DEFAULT=1",
        "",
        "# Setup PERL5LIB for dependent CPAN modules",
        "PERL5LIB_DIRS=()",
    ])

    if unique_include_paths:
        for inc in unique_include_paths:
            script_lines.append("""if [ -d "{inc}" ]; then
    PERL5LIB_DIRS+=("$(pwd)/{inc}")
elif [ -d "external/{inc}" ]; then
    PERL5LIB_DIRS+=("$(pwd)/external/{inc}")
fi""".format(inc = inc))

        script_lines.extend([
            "if [ ${#PERL5LIB_DIRS[@]} -gt 0 ]; then",
            '    export PERL5LIB="$(IFS=:; echo "${PERL5LIB_DIRS[*]}"):${PERL5LIB:-}"',
            "fi",
            "",
        ])

    if cc_include_paths:
        script_lines.append("# Setup C include paths for native dependencies (skip private/sub-headers that shadow libc)")
        script_lines.append("CC_INC_DIRS=()")
        for inc in cc_include_paths:
            if inc.endswith("/include/private") or inc.endswith("/include/openssl") or inc.endswith("/include/internal"):
                continue
            script_lines.append("""if [ -d "{inc}" ]; then
    CC_INC_DIRS+=("$(pwd)/{inc}")
elif [ -d "external/{inc}" ]; then
    CC_INC_DIRS+=("$(pwd)/external/{inc}")
fi""".format(inc = inc))
        script_lines.extend([
            "if [ ${#CC_INC_DIRS[@]} -gt 0 ]; then",
            '    export CPATH="$(IFS=:; echo "${CC_INC_DIRS[*]}"):${CPATH:-}"',
            '    export C_INCLUDE_PATH="$(IFS=:; echo "${CC_INC_DIRS[*]}"):${C_INCLUDE_PATH:-}"',
            '    export INCLUDE="$(IFS=:; echo "${CC_INC_DIRS[*]}"):${INCLUDE:-}"',
            "fi",
            "",
        ])

    cc_toolchain = find_cc_toolchain(ctx)
    feature_configuration = cc_common.configure_features(
        ctx = ctx,
        cc_toolchain = cc_toolchain,
        requested_features = ctx.features,
        unsupported_features = ctx.disabled_features,
    )
    dynamic_runtime_libs = cc_toolchain.dynamic_runtime_lib(feature_configuration = feature_configuration)
    transitive_inputs.append(dynamic_runtime_libs)
    transitive_inputs.append(cc_toolchain.all_files)

    c_tool = cc_common.get_tool_for_action(
        feature_configuration = feature_configuration,
        action_name = ACTION_NAMES.c_compile,
    )
    cpp_tool = cc_common.get_tool_for_action(
        feature_configuration = feature_configuration,
        action_name = ACTION_NAMES.cpp_compile,
    )
    cpp_ld_tool = cc_common.get_tool_for_action(
        feature_configuration = feature_configuration,
        action_name = ACTION_NAMES.cpp_link_dynamic_library,
    )
    exe_ld_tool = cc_common.get_tool_for_action(
        feature_configuration = feature_configuration,
        action_name = ACTION_NAMES.cpp_link_executable,
    )

    c_compile_vars = cc_common.create_compile_variables(
        cc_toolchain = cc_toolchain,
        feature_configuration = feature_configuration,
        user_compile_flags = [
            "-fPIC",
            "-Wno-error=implicit-function-declaration",
            "-Wno-error=int-conversion",
        ],
    )
    c_compile_flags = cc_common.get_memory_inefficient_command_line(
        feature_configuration = feature_configuration,
        action_name = ACTION_NAMES.c_compile,
        variables = c_compile_vars,
    )
    c_compile_env = cc_common.get_environment_variables(
        feature_configuration = feature_configuration,
        action_name = ACTION_NAMES.c_compile,
        variables = c_compile_vars,
    )

    cpp_compile_vars = cc_common.create_compile_variables(
        cc_toolchain = cc_toolchain,
        feature_configuration = feature_configuration,
        user_compile_flags = [
            "-fPIC",
            "-Wno-register",
        ],
    )
    cpp_compile_flags = cc_common.get_memory_inefficient_command_line(
        feature_configuration = feature_configuration,
        action_name = ACTION_NAMES.cpp_compile,
        variables = cpp_compile_vars,
    )
    cpp_compile_env = cc_common.get_environment_variables(
        feature_configuration = feature_configuration,
        action_name = ACTION_NAMES.cpp_compile,
        variables = cpp_compile_vars,
    )

    cpp_link_vars = cc_common.create_link_variables(
        cc_toolchain = cc_toolchain,
        feature_configuration = feature_configuration,
        is_linking_dynamic_library = True,
        user_link_flags = ["-shared"],
    )
    cpp_link_flags = cc_common.get_memory_inefficient_command_line(
        feature_configuration = feature_configuration,
        action_name = ACTION_NAMES.cpp_link_dynamic_library,
        variables = cpp_link_vars,
    )
    cpp_link_env = cc_common.get_environment_variables(
        feature_configuration = feature_configuration,
        action_name = ACTION_NAMES.cpp_link_dynamic_library,
        variables = cpp_link_vars,
    )

    exe_link_vars = cc_common.create_link_variables(
        cc_toolchain = cc_toolchain,
        feature_configuration = feature_configuration,
        is_linking_dynamic_library = False,
    )
    exe_link_flags = cc_common.get_memory_inefficient_command_line(
        feature_configuration = feature_configuration,
        action_name = ACTION_NAMES.cpp_link_executable,
        variables = exe_link_vars,
    )
    exe_link_env = cc_common.get_environment_variables(
        feature_configuration = feature_configuration,
        action_name = ACTION_NAMES.cpp_link_executable,
        variables = exe_link_vars,
    )

    def _abs_flag(flag):
        for p in ("external/", "bazel-out/"):
            if flag.startswith(p):
                return '"$EXEC_ROOT/{}"'.format(flag)
            if "=" + p in flag:
                k, v = flag.split("=", 1)
                return '"{}=""$EXEC_ROOT/{}"'.format(k, v)
            for sep in ("-L", "-B", "-I", "-isystem"):
                if flag.startswith(sep + p):
                    return '"{}""$EXEC_ROOT/{}"'.format(sep, flag[len(sep):])
        return "'{}'".format(flag.replace("'", "'\\''"))

    def _env_exports(env_dict):
        return [
            "export {}={}".format(k, _abs_flag(v))
            for k, v in sorted(env_dict.items())
        ]

    c_flags_str = " ".join([_abs_flag(f) for f in c_compile_flags])
    cpp_flags_str = " ".join([_abs_flag(f) for f in cpp_compile_flags])
    cpp_ld_flags_str = " ".join([_abs_flag(f) for f in cpp_link_flags])
    exe_ld_flags_str = " ".join([_abs_flag(f) for f in exe_link_flags])
    rt_link_flags = " ".join([
        '"$OUT_ABS/lib/{}"'.format(rt.basename)
        for rt in dynamic_runtime_libs.to_list()
        if rt.basename.endswith(".so") or ".so." in rt.basename
    ])
    script_lines.extend([
        'EXEC_ROOT="$(pwd)"',
        'CC_WRAPPER_DIR="$BUILD_DIR/_cc_wrapper"',
        'mkdir -p "$CC_WRAPPER_DIR"',
        'cat > "$CC_WRAPPER_DIR/cc" <<CC_EOF',
        "#!/bin/bash",
        "is_compile=0",
        "is_cxx=0",
        'prev=""',
        "args=()",
        'for a in "\\$@"; do',
        '    [ "\\$a" = "-c" ] && is_compile=1',
        '    if [ "\\$prev" = "-x" ] && [ "\\$a" = "c++" ]; then is_cxx=1; fi',
        '    case "\\$a" in -xc++|*.cpp|*.cc|*.cxx|*.C) is_cxx=1 ;; esac',
        '    prev="\\$a"',
        '    case "\\$a" in',
        "        -I/usr/include|-I/usr/include/x86_64-linux-gnu|-L/usr/lib|-L/usr/lib/x86_64-linux-gnu) continue ;;",
        '        -lcrypt) [ -f "$OUT_ABS/lib/libcrypt.so" ] || continue ;;',
        "    esac",
        '    args+=("\\$a")',
        "done",
        'if [ "\\$is_compile" -eq 1 ]; then',
        '    if [ "\\$is_cxx" -eq 1 ]; then',
    ] + ["    " + line for line in _env_exports(cpp_compile_env)] + [
        '        exec "$EXEC_ROOT/{cpp_tool}" {cpp_flags} "\\${{args[@]}}"'.format(
            cpp_tool = cpp_tool,
            cpp_flags = cpp_flags_str,
        ),
        "    else",
    ] + ["    " + line for line in _env_exports(c_compile_env)] + [
        '        exec "$EXEC_ROOT/{c_tool}" {c_flags} "\\${{args[@]}}"'.format(
            c_tool = c_tool,
            c_flags = c_flags_str,
        ),
        "    fi",
        "else",
        '    if [ "\\$is_cxx" -eq 1 ]; then',
    ] + ["    " + line for line in _env_exports(cpp_compile_env)] + ["    " + line for line in _env_exports(exe_link_env)] + [
        "        rt_args=()",
        "        for rt in {rt_flags}; do".format(rt_flags = rt_link_flags),
        '            [ -f "\\$rt" ] && rt_args+=("\\$rt")',
        "        done",
        '        exec "$EXEC_ROOT/{exe_ld_tool}" {cpp_flags} {exe_ld_flags} "\\${{args[@]}}" "\\${{rt_args[@]}}"'.format(
            exe_ld_tool = exe_ld_tool,
            cpp_flags = cpp_flags_str,
            exe_ld_flags = exe_ld_flags_str,
        ),
        "    else",
    ] + ["    " + line for line in _env_exports(c_compile_env)] + ["    " + line for line in _env_exports(exe_link_env)] + [
        '        exec "$EXEC_ROOT/{c_tool}" {c_flags} {exe_ld_flags} "\\${{args[@]}}"'.format(
            c_tool = c_tool,
            c_flags = c_flags_str,
            exe_ld_flags = exe_ld_flags_str,
        ),
        "    fi",
        "fi",
        "CC_EOF",
        'chmod +x "$CC_WRAPPER_DIR/cc"',
        'cat > "$CC_WRAPPER_DIR/cxx" <<CXX_EOF',
        "#!/bin/bash",
        "is_compile=0",
        "args=()",
        'for a in "\\$@"; do',
        '    [ "\\$a" = "-c" ] && is_compile=1',
        '    case "\\$a" in',
        "        -I/usr/include|-I/usr/include/x86_64-linux-gnu|-L/usr/lib|-L/usr/lib/x86_64-linux-gnu|-lstdc++) continue ;;",
        '        -lcrypt) [ -f "$OUT_ABS/lib/libcrypt.so" ] || continue ;;',
        "    esac",
        '    args+=("\\$a")',
        "done",
        'if [ "\\$is_compile" -eq 1 ]; then',
    ] + ["    " + line for line in _env_exports(cpp_compile_env)] + [
        '    exec "$EXEC_ROOT/{cpp_tool}" {cpp_flags} "\\${{args[@]}}"'.format(
            cpp_tool = cpp_tool,
            cpp_flags = cpp_flags_str,
        ),
        "else",
    ] + ["    " + line for line in _env_exports(cpp_compile_env)] + ["    " + line for line in _env_exports(exe_link_env)] + [
        "    rt_args=()",
        "    for rt in {rt_flags}; do".format(rt_flags = rt_link_flags),
        '        [ -f "\\$rt" ] && rt_args+=("\\$rt")',
        "    done",
        '    exec "$EXEC_ROOT/{exe_ld_tool}" {cpp_flags} {exe_ld_flags} "\\${{args[@]}}" "\\${{rt_args[@]}}"'.format(
            exe_ld_tool = exe_ld_tool,
            cpp_flags = cpp_flags_str,
            exe_ld_flags = exe_ld_flags_str,
        ),
        "fi",
        "CXX_EOF",
        'chmod +x "$CC_WRAPPER_DIR/cxx"',
        'cat > "$CC_WRAPPER_DIR/ld" <<LD_EOF',
        "#!/bin/bash",
        "has_cxx=0",
        "args=()",
        'for a in "\\$@"; do',
        '    if [ "\\$a" = "-lstdc++" ]; then',
        "        has_cxx=1",
        "    else",
        '        case "\\$a" in',
        "            -L/usr/lib|-L/usr/lib/x86_64-linux-gnu) continue ;;",
        '            -lcrypt) [ -f "$OUT_ABS/lib/libcrypt.so" ] || continue ;;',
        "        esac",
        '        args+=("\\$a")',
        "    fi",
        "done",
    ] + _env_exports(cpp_link_env) + [
        "rt_args=()",
        'if [ "\\$has_cxx" -eq 1 ]; then',
        "    for rt in {rt_flags}; do".format(rt_flags = rt_link_flags),
        '        [ -f "\\$rt" ] && rt_args+=("\\$rt")',
        "    done",
        "fi",
        'exec "$EXEC_ROOT/{cpp_ld_tool}" {cpp_ld_flags} -Wl,-z,lazy "\\${{args[@]}}" "\\${{rt_args[@]}}"'.format(
            cpp_ld_tool = cpp_ld_tool,
            cpp_ld_flags = cpp_ld_flags_str,
        ),
        "LD_EOF",
        'chmod +x "$CC_WRAPPER_DIR/ld"',
        'export CC="$CC_WRAPPER_DIR/cc"',
        'export CXX="$CC_WRAPPER_DIR/cxx"',
        'export LD="$CC_WRAPPER_DIR/ld"',
    ])
    cc_toolchain_config_args = ' --config cc="$CC_WRAPPER_DIR/cc" --config ld="$CC_WRAPPER_DIR/ld"'
    cc_toolchain_make_args = ' CC="$CC_WRAPPER_DIR/cc" LD="$CC_WRAPPER_DIR/ld"'

    if native_lib_links or cc_lib_paths:
        script_lines.append("# Setup C library paths for native dependencies under $OUT_ABS/lib (/usr/lib layout)")
        script_lines.append('NATIVE_LIBS_DIR="$OUT_ABS/lib"')
        script_lines.append('mkdir -p "$NATIVE_LIBS_DIR" "$OUT_ABS/include"')
        script_lines.append('export CPATH="${CPATH:+$CPATH:}$OUT_ABS/include"')
        for rt_lib in dynamic_runtime_libs.to_list():
            script_lines.append('cp -fL "$(pwd)/{path}" "$NATIVE_LIBS_DIR/{basename}" 2>/dev/null || true'.format(
                path = rt_lib.path,
                basename = rt_lib.basename,
            ))
        script_lines.extend(native_lib_links)
        script_lines.append('CC_LIB_DIRS=("$NATIVE_LIBS_DIR")')
        for lib_path in cc_lib_paths:
            script_lines.append("""if [ -d "{lib_path}" ]; then
    CC_LIB_DIRS+=("$(pwd)/{lib_path}")
elif [ -d "external/{lib_path}" ]; then
    CC_LIB_DIRS+=("$(pwd)/external/{lib_path}")
fi""".format(lib_path = lib_path))
        script_lines.extend([
            "if [ ${#CC_LIB_DIRS[@]} -gt 0 ]; then",
            '    export LIBRARY_PATH="$(IFS=:; echo "${CC_LIB_DIRS[*]}"):${LIBRARY_PATH:-}"',
            '    export LD_LIBRARY_PATH="$NATIVE_LIBS_DIR:${LD_LIBRARY_PATH:-}"',
            "fi",
            "",
        ])

    if pc_libs:
        script_lines.extend([
            "# Generate pkg-config .pc files from CcInfo",
            'PKG_CONFIG_DIR="$BUILD_DIR/_pkgconfig"',
            'mkdir -p "$PKG_CONFIG_DIR"',
            'PC_CFLAGS=""',
            'for d in "${CC_INC_DIRS[@]:-}"; do',
            '    [ -n "$d" ] && PC_CFLAGS="$PC_CFLAGS -I$d"',
            "done",
        ])
        for pc_name, lib_flags in pc_libs.items():
            flags_str = " ".join(lib_flags)
            extra_vars = "vendor=MIT\n" if pc_name == "krb5" else ""
            script_lines.append("""cat > "$PKG_CONFIG_DIR/{pc_name}.pc" <<EOF
prefix=/usr
libdir=$NATIVE_LIBS_DIR
includedir=/usr/include
{extra_vars}
Name: {pc_name}
Description: Bazel CcInfo generated pkg-config for {pc_name}
Version: 99.0.0
Libs: -L$NATIVE_LIBS_DIR {flags}
Cflags:$PC_CFLAGS
EOF""".format(pc_name = pc_name, flags = flags_str, extra_vars = extra_vars))
        script_lines.extend([
            'export PKG_CONFIG_PATH="$PKG_CONFIG_DIR:${PKG_CONFIG_PATH:-}"',
            "",
        ])

    script_lines.extend([
        "# Non-interactive automated build flags",
        "export PERL_MM_USE_DEFAULT=1",
        "export AUTOMATED_TESTING=1",
        "export NONINTERACTIVE_TESTING=1",
        "export NO_NETWORK_TESTING=1",
        "",
    ])

    if ctx.attr.env:
        script_lines.append("# Custom build environment variables")
        for k, v in sorted(ctx.attr.env.items()):
            script_lines.append("export {}='{}'".format(k, v.replace("'", "'\\''")))
        script_lines.append("")

    script_lines.extend([
        "# Prepare build tree",
        'SRC_ROOT="$(pwd)/{src_root}"'.format(src_root = src_root),
        'cp -RL "$SRC_ROOT/." "$BUILD_DIR/"',
        'cd "$BUILD_DIR"',
        "chmod -R u+w .",
        "",
    ])

    if ctx.attr.exclude_srcs:
        script_lines.append("# Remove excluded sources from build directory")
        script_lines.append("shopt -s globstar nullglob")
        for pat in ctx.attr.exclude_srcs:
            script_lines.append("rm -rf {}".format(pat))
        script_lines.append("")

    configure_args_str = ""
    if ctx.attr.configure_args:
        configure_args_str = " " + " ".join([
            "'{}'".format(arg.replace("'", "'\\''"))
            for arg in ctx.attr.configure_args
        ])

    script_lines.extend([
        "# Include output directory in PERL5LIB so post-install hooks (e.g. XML::SAX) can find just-installed modules",
        'export PERL5LIB="$OUT_ABS/lib/perl5:${PERL5LIB:-}"',
        'if [ "$(uname -s)" = "Darwin" ]; then',
        '    RPATH_DIRS="@loader_path:@loader_path/../../..:@loader_path/../../../..:@loader_path/../../../../..:@loader_path/../../../../../..:@loader_path/../../../../../../.."',
        '    RPATH_FLAG="-Wl,-rpath,$RPATH_DIRS"',
        '    RUN_PATH_VAL="$RPATH_DIRS"',
        '    RPATH_MAKE_FLAG="-Wl,-rpath,$RPATH_DIRS"',
        '    RUN_PATH_MAKE_VAL="$RPATH_DIRS"',
        "else",
        "    RPATH_DIRS='$ORIGIN:$ORIGIN/../../..:$ORIGIN/../../../..:$ORIGIN/../../../../..:$ORIGIN/../../../../../..:$ORIGIN/../../../../../../..'",
        '    RPATH_FLAG="-Wl,-rpath,$RPATH_DIRS"',
        '    RUN_PATH_VAL="$RPATH_DIRS"',
        "    RPATH_MAKE_DIRS='\\$$ORIGIN:\\$$ORIGIN/../../..:\\$$ORIGIN/../../../..:\\$$ORIGIN/../../../../..:\\$$ORIGIN/../../../../../..:\\$$ORIGIN/../../../../../../..'",
        '    RPATH_MAKE_FLAG="${NATIVE_LIBS_DIR:+-L$NATIVE_LIBS_DIR }-Wl,-rpath,$RPATH_MAKE_DIRS"',
        '    RUN_PATH_MAKE_VAL="$RPATH_MAKE_DIRS"',
        "fi",
        "# Run configure and build without running tests",
        "if [ -f Makefile.PL ]; then",
        '    perl Makefile.PL INSTALL_BASE="$OUT_ABS" INSTALLMAN1DIR=none INSTALLMAN3DIR=none{cc_args}{configure_args} < /dev/null'.format(
            cc_args = cc_toolchain_make_args,
            configure_args = configure_args_str,
        ),
        '    EXISTING_OTHERLDFLAGS=$(grep -m1 "^OTHERLDFLAGS = " Makefile 2>/dev/null | sed "s/^OTHERLDFLAGS = //" || true)',
        '    make LD_RUN_PATH="$RUN_PATH_MAKE_VAL" OTHERLDFLAGS="$EXISTING_OTHERLDFLAGS $RPATH_MAKE_FLAG" < /dev/null',
        '    make LD_RUN_PATH="$RUN_PATH_MAKE_VAL" OTHERLDFLAGS="$EXISTING_OTHERLDFLAGS $RPATH_MAKE_FLAG" install < /dev/null',
        "elif [ -f Build.PL ]; then",
        '    export LD_RUN_PATH="$RUN_PATH_VAL"',
        '    perl Build.PL --install_base="$OUT_ABS" --install_path bindoc=none --install_path libdoc=none{cc_args}{configure_args} < /dev/null'.format(
            cc_args = cc_toolchain_config_args,
            configure_args = configure_args_str,
        ),
        "    perl ./Build < /dev/null",
        "    perl ./Build install < /dev/null",
        "elif [ -d lib ]; then",
        '    cp -RL lib/. "$OUT_ABS/lib/perl5/"',
        "else",
        '    echo "Error: Neither Makefile.PL nor Build.PL found in $(pwd)" >&2',
        "    exit 1",
        "fi",
        "",
        'if [ -d "$OUT_ABS/lib" ]; then',
        '    for share_dir in "$OUT_ABS/lib/perl5/auto/share/dist/"* "$OUT_ABS/lib/perl5"/*/auto/share/dist/*; do',
        '        if [ -d "$share_dir" ]; then',
        '            mkdir -p "$share_dir/lib"',
        '            cp -L "$OUT_ABS/lib"/*.so* "$share_dir/lib/" 2>/dev/null || true',
        '            cp -L "$OUT_ABS/lib"/*.dylib "$share_dir/lib/" 2>/dev/null || true',
        "        fi",
        "    done",
        "fi",
        "if command -v patchelf >/dev/null 2>&1; then",
        '    find "$OUT_ABS/lib/perl5" "$OUT_ABS/blib/arch" -type f -name "*.so" 2>/dev/null | while read -r so_file; do',
        '        patchelf --set-rpath "$RPATH_DIRS" "$so_file" 2>/dev/null || true',
        "    done",
        "fi",
    ])

    ctx.actions.run_shell(
        outputs = [out_dir],
        inputs = depset(transitive = transitive_inputs + [all_tools]),
        command = "\n".join(script_lines),
        mnemonic = "CpanDistBuild",
        progress_message = "Building CPAN distribution %{label}",
        execution_requirements = {
            "block-network": "",
        },
    )

    workspace_name = ctx.label.workspace_name
    if not workspace_name:
        workspace_name = ctx.workspace_name

    include_path = paths.normalize("{}/{}/lib/perl5".format(workspace_name, out_dir.basename))
    transitive_includes = [dep[PerlInfo].includes for dep in ctx.attr.deps if PerlInfo in dep]

    this_art = ForeignCcArtifactInfo(
        gen_dir = out_dir,
        bin_dir_name = "bin",
        lib_dir_name = "lib/perl5",
        include_dir_name = "include",
        dll_dir_name = "",
    )

    rf = ctx.runfiles(files = [out_dir])
    for dep in ctx.attr.deps:
        rf = rf.merge(dep[DefaultInfo].default_runfiles)

    providers = [
        DefaultInfo(
            files = depset([out_dir]),
            runfiles = rf,
        ),
        PerlInfo(
            transitive_perl_sources = depset(),
            includes = depset([include_path], transitive = transitive_includes),
        ),
        this_art,
        ForeignCcDepsInfo(
            artifacts = depset([this_art], transitive = dep_artifacts),
        ),
        CpanToolsInfo(
            tools = all_tools,
        ),
    ]
    if dep_cc_infos:
        providers.append(cc_common.merge_cc_infos(cc_infos = dep_cc_infos))
    return providers

cpan_dist = rule(
    implementation = _cpan_dist_impl,
    attrs = {
        "configure_args": attr.string_list(
            doc = "Arguments passed to Makefile.PL or Build.PL during configure phase",
            default = [],
        ),
        "deps": attr.label_list(
            doc = "Dependent CPAN distribution libraries",
            aspects = [cpan_tools_aspect],
            providers = [],
        ),
        "dist_name": attr.string(
            doc = "Distribution name (e.g. Algorithm-Diff)",
        ),
        "env": attr.string_dict(
            doc = "Environment variables to export during build/configure phase",
            default = {},
        ),
        "tools": attr.label_list(
            doc = "Executable tool targets to inject into PATH during build",
            allow_files = True,
            cfg = "exec",
            default = [],
        ),
        "exclude_srcs": attr.string_list(
            doc = "Patterns or files excluded from sources",
            default = [],
        ),
        "srcs": attr.label_list(
            doc = "Source files of the CPAN distribution",
            allow_files = True,
        ),
        "_tools": attr.label_list(
            default = _DEFAULT_APE_TOOLS,
            cfg = "exec",
        ),
    },
    fragments = ["cpp"],
    toolchains = [
        "@rules_perl//perl:toolchain_type",
        "@rules_cc//cc:toolchain_type",
    ],
)
