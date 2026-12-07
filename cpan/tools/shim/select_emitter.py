"""Emit Starlark lists or select() expressions from multi-platform shim outputs."""

from __future__ import annotations


def format_starlark_list(items: list[str], indent: int = 4) -> str:
    """Format a Python list of strings as a Starlark list."""
    if not items:
        return "[]"
    pad = " " * indent
    inner = "\n".join(f'{pad}"{item}",' for item in items)
    return f"[\n{inner}\n{' ' * (indent - 4)}]"


def emit_select(per_platform: dict[str, list[str]], indent: int = 4) -> str:
    """Emit a plain list if all platforms match, or a select() expression if they differ."""
    linux_x86 = per_platform.get("linux_x86_64", [])
    linux_arm = per_platform.get("linux_arm64", [])
    macos_arm = per_platform.get("macos_arm64", [])
    macos_x86 = per_platform.get("macos_x86_64", [])

    if linux_x86 == linux_arm == macos_arm == macos_x86:
        return format_starlark_list(linux_x86, indent=indent)

    pad = " " * indent
    if linux_x86 == linux_arm and macos_arm == macos_x86:
        linux_str = format_starlark_list(linux_x86, indent=indent + 4)
        macos_str = format_starlark_list(macos_arm, indent=indent + 4)
        return (
            "select({\n"
            f'{pad}"@platforms//os:linux": {linux_str},\n'
            f'{pad}"@platforms//os:macos": {macos_str},\n'
            f"{' ' * (indent - 4)}}})"
        )

    entries = []
    for key, label in [
        ("linux_x86_64", "@platforms//os:linux"),
        ("macos_arm64", "@platforms//os:macos"),
    ]:
        val_str = format_starlark_list(per_platform.get(key, []), indent=indent + 4)
        entries.append(f'{pad}"{label}": {val_str},')
    return "select({\n" + "\n".join(entries) + f"\n{' ' * (indent - 4)}}})"
