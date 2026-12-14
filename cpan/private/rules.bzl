"""Internal implementation rules for rules_cpan"""

load("@bazel_skylib//lib:new_sets.bzl", "sets")
load("@bazel_skylib//lib:paths.bzl", "paths")
load("@rules_cc//cc:defs.bzl", "CcInfo", "cc_common")
load("@rules_cc//cc:find_cc_toolchain.bzl", "find_cc_toolchain")

# buildifier: disable=bzl-visibility
load("@rules_perl//perl/private:perl_tool.bzl", "PerlToolInfo")

_MACOS_LINKOPTS = [
    "-undefined",
    "dynamic_lookup",
]

_MSVC_COMPILERS = ["msvc-cl", "clang-cl", "cl"]

def _has_constraint(ctx, constraint):
    return ctx.target_platform_has_constraint(constraint[platform_common.ConstraintValueInfo])

def _is_msvc(compiler):
    return compiler in _MSVC_COMPILERS

def _compile_flags(toolchain, cc_toolchain, is_windows):
    ccflags = toolchain.ccflags
    if is_windows and toolchain.cc and _is_msvc(toolchain.cc) != _is_msvc(cc_toolchain.compiler):
        ccflags = [flag for flag in ccflags if flag.startswith("-D")]
        if _is_msvc(cc_toolchain.compiler):
            ccflags.append("-D__inline__=__inline")
    raw_flags = ccflags + toolchain.cccdlflags
    clean_flags = []
    for flag in raw_flags:
        if flag.startswith("-I/usr") or flag.startswith("-I/opt"):
            continue
        clean_flags.append(flag)
    return clean_flags

def _dlext(toolchain, is_windows, is_macos):
    if toolchain.dlext:
        return "." + toolchain.dlext
    if is_windows:
        return ".dll"
    if is_macos:
        return ".bundle"
    return ".so"

def _libperl(ctx, toolchain):
    if toolchain.libperl == None:
        fail((
            "{}: the resolved perl toolchain has no import library for perl's shared " +
            "library (perl_toolchain.libperl), which an XS object on Windows must link against"
        ).format(ctx.label))
    return toolchain.libperl

def _copy_file(ctx, src, dst, is_windows):
    """Copies src to dst using a hermetic action (following symlinks)."""
    if is_windows:
        ctx.actions.run_shell(
            mnemonic = "PerlXsCopy",
            inputs = [src],
            outputs = [dst],
            command = 'copy /Y "%s" "%s" >nul' % (src.path.replace("/", "\\"), dst.path.replace("/", "\\")),
            progress_message = "Copying %s to %s" % (src.short_path, dst.short_path),
            execution_requirements = {"supports-path-mapping": "1"},
        )
    else:
        ctx.actions.run_shell(
            mnemonic = "PerlXsCopy",
            inputs = [src],
            outputs = [dst],
            command = 'cp -fL "$1" "$2"',
            arguments = [src.path, dst.path],
            progress_message = "Copying %s to %s" % (src.short_path, dst.short_path),
            execution_requirements = {"supports-path-mapping": "1"},
        )

def _boot_def_file(ctx, srcs):
    xs_def = ctx.attr._xs_def[PerlToolInfo]
    out = ctx.actions.declare_file(ctx.label.name + ".def")

    args = ctx.actions.args()
    args.add(xs_def.main)
    args.add("--output", out)
    args.add_all(srcs)

    exec_reqs = {"supports-path-mapping": "1"}
    exec_reqs.update(ctx.attr.execution_requirements)

    ctx.actions.run(
        mnemonic = "PerlXsDef",
        outputs = [out],
        inputs = srcs,
        arguments = [args],
        progress_message = "Listing XS exports for %s" % out.short_path,
        executable = xs_def.interpreter,
        tools = xs_def.tools,
        execution_requirements = exec_reqs,
        toolchain = None,
    )

    return out

def _cpan_xs_cc_lib(ctx, toolchain, srcs, is_windows, is_macos):
    cc_toolchain = find_cc_toolchain(ctx)
    xs_headers = toolchain.xs_headers

    pkg_includes = ["."] + [f.dirname for f in xs_headers.to_list()]
    sub_includes = []
    for inc in ctx.attr.includes:
        if inc not in pkg_includes:
            pkg_includes.append(inc)
            sub_includes.append(inc)
    textual_hdrs = []
    for hdrs in ctx.attr.textual_hdrs:
        for hdr in hdrs.files.to_list():
            textual_hdrs.append(hdr)
            sp = hdr.short_path
            if sp.startswith("../"):
                parts = sp.split("/", 2)
                if len(parts) > 2:
                    pdir = paths.dirname(parts[2])
                    if pdir and pdir != "." and ".." not in pdir:
                        pkg_includes.append(pdir)
                        sub_includes.append(pdir)
            else:
                pdir = paths.dirname(sp)
                if pdir and pdir != "." and ".." not in pdir:
                    pkg_includes.append(pdir)
                    sub_includes.append(pdir)

    pkg_includes = sets.to_list(sets.make(pkg_includes))
    sub_includes = sets.to_list(sets.make(sub_includes))

    extra_cflags = []
    for s in sub_includes:
        extra_cflags.append("-I" + (paths.join(ctx.label.workspace_root, s) if ctx.label.workspace_root else s))
    seen_dirs = {}
    for f in textual_hdrs + ctx.files.srcs:
        if f.dirname and f.dirname not in seen_dirs:
            seen_dirs[f.dirname] = True
            extra_cflags.append("-I" + f.dirname)
        if f.dirname and "/include/" in f.dirname:
            inc_root = f.dirname.split("/include/", 1)[0] + "/include"
            if inc_root not in seen_dirs:
                seen_dirs[inc_root] = True
                extra_cflags.append("-I" + inc_root)
        for inc in ctx.attr.includes:
            marker = "/" + inc + "/"
            if f.dirname and marker in f.dirname:
                inc_root = f.dirname.split(marker, 1)[0] + "/" + inc
                if inc_root not in seen_dirs:
                    seen_dirs[inc_root] = True
                    extra_cflags.append("-I" + inc_root)

    extra_hdrs = []
    for dep in ctx.attr.deps:
        if CcInfo in dep:
            cc_ctx = dep[CcInfo].compilation_context
            for inc in cc_ctx.includes.to_list():
                if dep.label.workspace_root and not inc.startswith(dep.label.workspace_root):
                    extra_cflags.append("-I" + paths.join(dep.label.workspace_root, inc))
                else:
                    extra_cflags.append("-I" + inc)
        else:
            dep_files = dep[DefaultInfo].files.to_list()
            if dep[DefaultInfo].default_runfiles:
                dep_files = dep_files + dep[DefaultInfo].default_runfiles.files.to_list()
            for f in dep_files:
                if f.extension in ["h", "hpp", "inc", "xsi"]:
                    extra_hdrs.append(f)
                    if f.dirname and f.dirname not in seen_dirs:
                        seen_dirs[f.dirname] = True
                        extra_cflags.append("-I" + f.dirname)
                    parent_dir = paths.dirname(f.dirname)
                    if parent_dir and parent_dir != "." and parent_dir not in seen_dirs and not parent_dir.endswith("/external"):
                        seen_dirs[parent_dir] = True
                        extra_cflags.append("-I" + parent_dir)

    feature_configuration = cc_common.configure_features(
        ctx = ctx,
        cc_toolchain = cc_toolchain,
        requested_features = ctx.features,
        unsupported_features = ctx.disabled_features,
    )

    hdrs = [h for h in textual_hdrs if not h.basename.endswith(".xs") and not h.basename.endswith(".c")]

    # Pass compilation_contexts from deps so headers like zlib.h are available!
    (compilation_context, compilation_outputs) = cc_common.compile(
        actions = ctx.actions,
        name = ctx.label.name,
        feature_configuration = feature_configuration,
        cc_toolchain = cc_toolchain,
        srcs = srcs + ctx.files.cc_srcs,
        defines = ctx.attr.defines,
        public_hdrs = hdrs,
        additional_inputs = textual_hdrs + extra_hdrs,
        private_hdrs = xs_headers.to_list() + extra_hdrs,
        includes = pkg_includes,
        user_compile_flags = _compile_flags(toolchain, cc_toolchain, is_windows) + extra_cflags + ctx.attr.copts,
        compilation_contexts = [dep[CcInfo].compilation_context for dep in ctx.attr.deps if CcInfo in dep],
    )

    linkopts = list(ctx.attr.linkopts)
    additional_inputs = []
    variables_extension = {}
    if is_macos:
        linkopts.extend(_MACOS_LINKOPTS)
    if is_windows:
        libperl = _libperl(ctx, toolchain)
        additional_inputs.append(libperl)
        linkopts.append(libperl.path)

        def_file = _boot_def_file(ctx, srcs)
        additional_inputs.append(def_file)
        variables_extension["def_file_path"] = def_file.path
    else:
        origin_var = "@loader_path" if is_macos else "$ORIGIN"
        linkopts.append("-Wl,-rpath,%s" % origin_var)

    linking_outputs = cc_common.link(
        actions = ctx.actions,
        name = ctx.label.name,
        feature_configuration = feature_configuration,
        cc_toolchain = cc_toolchain,
        compilation_outputs = compilation_outputs,
        user_link_flags = linkopts,
        linking_contexts = [dep[CcInfo].linking_context for dep in ctx.attr.deps if CcInfo in dep],
        additional_inputs = additional_inputs,
        variables_extension = variables_extension,
        output_type = "dynamic_library",
    )

    return CcInfo(
        compilation_context = compilation_context,
        linking_context = cc_common.create_linking_context(
            linker_inputs = depset([cc_common.create_linker_input(
                owner = ctx.label,
                libraries = depset([linking_outputs.library_to_link]),
            )]),
        ),
    )

def _cpan_xs_implementation(ctx):
    toolchain = ctx.toolchains["@rules_perl//perl:toolchain_type"].perl_runtime

    if not toolchain.supports_xs:
        fail((
            "{}: the resolved perl toolchain cannot load XS. " +
            "On Linux set --@rules_perl//perl/settings:xs=true"
        ).format(ctx.label))

    is_windows = _has_constraint(ctx, ctx.attr._windows_constraint)
    is_macos = _has_constraint(ctx, ctx.attr._macos_constraint)

    xsubpp = ctx.attr._xsubpp[PerlToolInfo]

    gen = []

    exec_reqs = {"supports-path-mapping": "1"}
    exec_reqs.update(ctx.attr.execution_requirements)

    dep_typemaps = []
    dep_includes = []
    for dep in ctx.attr.deps:
        if CcInfo in dep:
            continue
        if DefaultInfo in dep:
            for f in dep[DefaultInfo].default_runfiles.files.to_list():
                if f.basename == "typemap":
                    dep_typemaps.append(f)
                elif f.extension in ("xsi", "xs") or f.basename == "Driver.xst":
                    dep_includes.append(f)

    is_cxx = "-x" in ctx.attr.copts and "c++" in ctx.attr.copts
    c_ext = ".cpp" if is_cxx else ".c"
    for src in ctx.files.srcs:
        c_execpath = paths.replace_extension(src.path, c_ext)
        out = ctx.actions.declare_file(paths.join("_xs", c_execpath))

        args = ctx.actions.args()
        args.add(ctx.file._xsubpp_runner)
        args.add_all(ctx.files.typemaps + dep_typemaps, before_each = "--typemap")
        args.add_all(ctx.files.textual_hdrs + dep_includes, before_each = "--include")
        args.add("--output", out)
        args.add(src)

        # Include textual_hdrs as inputs so xsubpp's INCLUDE directive can find included .xs files
        ctx.actions.run(
            mnemonic = "PerlTranslitterate",
            outputs = [out],
            inputs = [src, ctx.file._xsubpp_runner] + ctx.files.typemaps + dep_typemaps + ctx.files.textual_hdrs + dep_includes,
            arguments = [args],
            progress_message = "Translitterating %s to %s" % (src.short_path, out.short_path),
            executable = xsubpp.interpreter,
            tools = xsubpp.tools,
            execution_requirements = exec_reqs,
            toolchain = None,
        )

        gen.append(out)

    cc_info = _cpan_xs_cc_lib(ctx, toolchain, gen, is_windows, is_macos)
    lib = cc_info.linking_context.linker_inputs.to_list()[0].libraries[0]
    dyn_lib = lib.dynamic_library

    ext = _dlext(toolchain, is_windows, is_macos)
    if ctx.attr.output_loc:
        output_loc = ctx.attr.output_loc
        if "." not in paths.basename(output_loc):
            output_loc = output_loc + ext
    else:
        output_loc = ctx.label.name + ext

    if dyn_lib.path == paths.join(ctx.bin_dir.path, ctx.label.workspace_root, ctx.label.package, output_loc):
        output = dyn_lib
    else:
        output = ctx.actions.declare_file(output_loc)
        ctx.actions.symlink(output = output, target_file = dyn_lib)

    output_dir = paths.dirname(output_loc)
    copied_libs = []
    seen_lib_names = {}
    rf_files = [output]
    for dep in ctx.attr.deps:
        if CcInfo in dep:
            for li in dep[CcInfo].linking_context.linker_inputs.to_list():
                for lib_item in li.libraries:
                    if lib_item.dynamic_library:
                        ext_lib = lib_item.dynamic_library
                        rf_files.append(ext_lib)
                        if ext_lib.basename not in seen_lib_names:
                            seen_lib_names[ext_lib.basename] = True
                            dst_path = paths.join(output_dir, ext_lib.basename) if output_dir else ext_lib.basename
                            if ext_lib.path != paths.join(ctx.bin_dir.path, ctx.label.workspace_root, ctx.label.package, dst_path):
                                copied_lib = ctx.actions.declare_file(dst_path)
                                _copy_file(ctx, ext_lib, copied_lib, is_windows)
                                copied_libs.append(copied_lib)
                                rf_files.append(copied_lib)
                    if lib_item.resolved_symlink_dynamic_library:
                        rf_files.append(lib_item.resolved_symlink_dynamic_library)

    runfiles = ctx.runfiles(files = rf_files)
    for dep in ctx.attr.deps:
        runfiles = runfiles.merge(dep[DefaultInfo].default_runfiles)

    return [
        cc_info,
        DefaultInfo(
            files = depset([output] + copied_libs),
            runfiles = runfiles,
        ),
    ]

cpan_xs = rule(
    doc = """Builds a Perl XS extension for CPAN distributions with full CcInfo compilation context propagation.""",
    attrs = {
        "cc_srcs": attr.label_list(
            doc = "Additional C or C++ source files compiled and linked into the extension.",
            allow_files = [".c", ".cc"],
        ),
        "copts": attr.string_list(
            doc = "Extra compiler flags passed to the C/C++ compilation.",
        ),
        "defines": attr.string_list(
            doc = "Preprocessor defines (e.g. -DNAME or -DNAME=value) for compilation.",
        ),
        "deps": attr.label_list(
            doc = "Targets providing CcInfo (e.g. cc_library) or Perl headers to link/compile with the extension.",
        ),
        "execution_requirements": attr.string_dict(
            doc = "Execution requirements for Perl actions spawned by this rule (e.g. {'no-remote': '1'}).",
            default = {},
        ),
        "includes": attr.string_list(
            doc = "Additional include directories to pass to the compiler.",
            default = [],
        ),
        "linkopts": attr.string_list(
            doc = "Extra linker flags passed when linking the shared library.",
        ),
        "output_loc": attr.string(
            doc = "Optional output path for the shared library.",
        ),
        "srcs": attr.label_list(
            doc = "Perl XS (.xs) source files.",
            allow_files = [".xs"],
        ),
        "textual_hdrs": attr.label_list(
            doc = "Header files included in the build.",
            allow_files = True,
        ),
        "typemaps": attr.label_list(
            doc = "Typemap files used by xsubpp when translating XS.",
            allow_files = True,
        ),
        "_macos_constraint": attr.label(
            default = Label("@platforms//os:macos"),
        ),
        "_windows_constraint": attr.label(
            default = Label("@platforms//os:windows"),
        ),
        "_xs_def": attr.label(
            cfg = "exec",
            providers = [PerlToolInfo],
            default = Label("@rules_perl//perl/private:xs_def"),
        ),
        "_xsubpp": attr.label(
            cfg = "exec",
            providers = [PerlToolInfo],
            default = Label("@rules_perl//perl/private:xsubpp"),
        ),
        "_xsubpp_runner": attr.label(
            default = Label("//cpan/private:xsubpp_runner.pl"),
            allow_single_file = True,
        ),
    },
    implementation = _cpan_xs_implementation,
    fragments = ["cpp"],
    toolchains = [
        "@rules_perl//perl:toolchain_type",
        "@bazel_tools//tools/cpp:toolchain_type",
    ],
)
