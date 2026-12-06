"""Helper rule to combine CompilationContext from a cc_library with LinkingContext from a cc_import."""

load("@rules_cc//cc/common:cc_info.bzl", "CcInfo")

def _cc_shared_wrapper_impl(ctx):
    return [
        DefaultInfo(files = ctx.attr.shared_import[DefaultInfo].files),
        CcInfo(
            compilation_context = ctx.attr.headers_from[CcInfo].compilation_context,
            linking_context = ctx.attr.shared_import[CcInfo].linking_context,
        ),
    ]

cc_shared_wrapper = rule(
    implementation = _cc_shared_wrapper_impl,
    attrs = {
        "headers_from": attr.label(providers = [CcInfo], mandatory = True),
        "shared_import": attr.label(providers = [CcInfo], mandatory = True),
    },
    provides = [CcInfo],
)
