"""Hermetic wrapper to convert libgraphqlparser's Python 2 ast scripts and generate AST files."""

import lib2to3.refactor
import os
import shutil
import subprocess
import sys
import tempfile

TARGETS = [
    "cxx",
    "cxx_visitor",
    "cxx_impl",
    "c",
    "c_impl",
    "c_visitor_impl",
    "cxx_json_visitor_header",
    "cxx_json_visitor_impl",
]


def main() -> None:
    ast_file = sys.argv[1]
    outs = sys.argv[2:]
    if len(outs) != len(TARGETS):
        raise SystemExit(f"Expected {len(TARGETS)} output paths, got {len(outs)}")

    ast_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "ast")
    with tempfile.TemporaryDirectory() as tmp_dir:
        for entry in os.listdir(ast_dir):
            src = os.path.join(ast_dir, entry)
            if os.path.isfile(src):
                shutil.copy2(src, os.path.join(tmp_dir, entry))

        avail_fixes = lib2to3.refactor.get_fixers_from_package("lib2to3.fixes")
        tool = lib2to3.refactor.RefactoringTool(avail_fixes)
        for entry in os.listdir(tmp_dir):
            if entry.endswith(".py"):
                tool.refactor_file(os.path.join(tmp_dir, entry), write=True)

        ast_py = os.path.join(tmp_dir, "ast.py")
        for lang, out_path in zip(TARGETS, outs):
            with open(out_path, "wb") as out_f:
                subprocess.run(
                    [sys.executable, ast_py, lang, ast_file],
                    stdout=out_f,
                    check=True,
                )


if __name__ == "__main__":
    main()
