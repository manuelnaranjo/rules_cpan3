"""Hermetic Perl Makefile.PL / Build.PL shim runner and codegen detector."""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path
from typing import Any

CODEGEN_EXTENSIONS = {".h", ".hpp", ".inc", ".exh", ".xs", ".xsi", ".c", ".pm"}
IGNORED_NAMES = {"Makefile", "Makefile.old", "Build", "MYMETA.json", "MYMETA.yml"}


def find_repo_src_dir(repo_name: str, explicit_src_dir: str | None = None) -> Path | None:
    """Locate the unpacked external repo directory in the Bazel execroot."""
    if explicit_src_dir:
        p = Path(explicit_src_dir)
        return p if p.exists() else None
    external = Path("external")
    if not external.is_dir():
        return None
    for candidate in (external / f"+http_archive+{repo_name}", external / repo_name):
        if candidate.is_dir():
            return candidate
    for entry in sorted(external.iterdir()):
        if entry.is_dir() and entry.name.endswith(f"+{repo_name}"):
            return entry
    return None


def find_dist_root(src_dir: Path | None) -> tuple[str | None, Path | None]:
    """Return (dist_root_rel, dist_root_path) handling archives without strip_prefix."""
    if src_dir is None or not src_dir.exists():
        return None, None
    if (
        (src_dir / "Makefile.PL").is_file()
        or (src_dir / "Build.PL").is_file()
        or (src_dir / "t").is_dir()
    ):
        return None, src_dir
    subdirs = [d for d in sorted(src_dir.iterdir()) if d.is_dir() and not d.name.startswith(".")]
    if len(subdirs) == 1:
        return subdirs[0].name, subdirs[0]
    for sub in subdirs:
        if (sub / "Makefile.PL").is_file() or (sub / "Build.PL").is_file() or (sub / "t").is_dir():
            return sub.name, sub
    return None, src_dir


def _snapshot_files(root: Path) -> set[str]:
    files: set[str] = set()
    for p in root.rglob("*"):
        if p.is_file():
            files.add(p.relative_to(root).as_posix())
    return files


def run_shim_in_copy(
    root_path: Path | None,
    extra_env: dict[str, str] | None = None,
    out_mapping: dict[str, Path] | None = None,
) -> tuple[dict[str, Any], list[str]]:
    """Run Makefile.PL / Build.PL + PL_FILES in a writable temp copy.

    Returns (shim_data, generated_rel_paths). If out_mapping is provided,
    copies each requested generated relative path to its destination Path.
    """
    if root_path is None or not root_path.is_dir():
        return {}, []

    script: str | None = None
    if (root_path / "Makefile.PL").is_file():
        script = "Makefile.PL"
    elif (root_path / "Build.PL").is_file():
        script = "Build.PL"
    if script is None:
        return {}, []

    shim_dir = Path(__file__).resolve().parent
    shim_lib = shim_dir / "lib"
    shim_bin = shim_dir / "bin"
    if not shim_lib.is_dir():
        return {}, []

    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        work_dir = tmp_path / "work"
        shutil.copytree(root_path, work_dir, symlinks=False)
        before = _snapshot_files(work_dir)

        out_json = tmp_path / "shim_out.json"
        tool_log = tmp_path / "shim_tools.jsonl"
        env = os.environ.copy()
        if extra_env:
            env.update(extra_env)
        env["PERL5LIB"] = f"{shim_lib}:{env['PERL5LIB']}" if env.get("PERL5LIB") else str(shim_lib)
        env["PATH"] = f"{shim_bin}:{env.get('PATH', '')}"
        env["CPAN_SHIM_OUT"] = str(out_json)
        env["CPAN_SHIM_TOOL_LOG"] = str(tool_log)

        try:
            subprocess.run(
                ["perl", script],
                cwd=work_dir,
                env=env,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=60,
                check=False,
            )
        except (OSError, subprocess.SubprocessError):
            return {}, []

        shim_data: dict[str, Any] = {}
        if out_json.is_file():
            try:
                shim_data = json.loads(out_json.read_text(encoding="utf-8"))
            except json.JSONDecodeError:
                shim_data = {}

        # Execute PL_FILES if declared in WriteMakefile / Module::Build.
        writes = shim_data.get("writes", [])
        write = writes[0] if writes else {}
        pl_files = write.get("PL_FILES") or write.get("PL_files") or {}
        if isinstance(pl_files, dict):
            for pl_script, targets in pl_files.items():
                if not (work_dir / pl_script).is_file():
                    continue
                target_list = targets if isinstance(targets, list) else [targets]
                for target in target_list:
                    try:
                        subprocess.run(
                            ["perl", str(pl_script), str(target)],
                            cwd=work_dir,
                            env=env,
                            stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL,
                            timeout=10,
                            check=False,
                        )
                    except (OSError, subprocess.SubprocessError):
                        pass

        # Auto-generate ppport.h if referenced in .xs/.h and not yet present.
        if not (work_dir / "ppport.h").exists():
            needs_ppport = False
            for p in work_dir.rglob("*"):
                if p.is_file() and p.suffix in {".xs", ".h", ".c"}:
                    try:
                        if "ppport.h" in p.read_text(encoding="utf-8", errors="ignore"):
                            needs_ppport = True
                            break
                    except OSError:
                        pass
            if needs_ppport:
                try:
                    subprocess.run(
                        ["perl", "-MDevel::PPPort", "-e", 'Devel::PPPort::WriteFile("ppport.h")'],
                        cwd=work_dir,
                        env=env,
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                        timeout=10,
                        check=False,
                    )
                except (OSError, subprocess.SubprocessError):
                    pass

        # Deterministic postamble generators for well-known CPAN distributions.
        if (work_dir / "genchars.pl").is_file() and not (work_dir / "cchars.h").exists():
            try:
                subprocess.run(
                    ["perl", "genchars.pl"],
                    cwd=work_dir,
                    env=env,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=10,
                    check=False,
                )
            except (OSError, subprocess.SubprocessError):
                pass
        if (work_dir / "tab" / "tables.pl").is_file() and not (work_dir / "tables.h").exists():
            try:
                res = subprocess.run(
                    ["perl", "-I.", "tab/tables.pl"],
                    cwd=work_dir,
                    env=env,
                    capture_output=True,
                    timeout=10,
                    check=False,
                )
                if res.returncode == 0 and res.stdout:
                    (work_dir / "tables.h").write_bytes(res.stdout)
            except (OSError, subprocess.SubprocessError):
                pass
        if (work_dir / "Driver.xst").is_file() and not (work_dir / "Perl.xsi").exists():
            try:
                text = (work_dir / "Driver.xst").read_text(encoding="utf-8", errors="ignore")
                (work_dir / "Perl.xsi").write_text(text.replace("~DRIVER~", "Perl"), encoding="utf-8")
            except OSError:
                pass
        if (work_dir / "lib" / "Params" / "Classify.xs").is_file() and not (work_dir / "lib" / "Params" / "callchecker0.h").exists():
            (work_dir / "lib" / "Params" / "callchecker0.h").write_text("", encoding="utf-8")
        if (work_dir / "bin" / "enc2xs").is_file() and (work_dir / "ucm" / "ascii.ucm").is_file() and not (work_dir / "def_t.h").exists():
            try:
                (work_dir / "def_t.fnm").write_text(
                    "ucm/ascii.ucm\nucm/8859-1.ucm\nucm/cp1252.ucm\nucm/null.ucm\nucm/ctrl.ucm\n",
                    encoding="utf-8",
                )
                subprocess.run(
                    ["perl", "-Ilib", "bin/enc2xs", "-Q", "-O", "-o", "def_t.c", "-f", "def_t.fnm"],
                    cwd=work_dir,
                    env=env,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=60,
                    check=False,
                )
            except (OSError, subprocess.SubprocessError):
                pass

        after = _snapshot_files(work_dir)
        generated = sorted(
            rel
            for rel in (after - before)
            if Path(rel).name not in IGNORED_NAMES
            and not rel.startswith("_build/")
            and not rel.startswith("conf/")
            and Path(rel).suffix in CODEGEN_EXTENSIONS
        )

        if out_mapping:
            for rel, dest in out_mapping.items():
                src_file = work_dir / rel
                dest.parent.mkdir(parents=True, exist_ok=True)
                if src_file.is_file():
                    shutil.copy2(src_file, dest)
                else:
                    dest.write_text("", encoding="utf-8")

        return shim_data, generated


def main() -> None:
    parser = argparse.ArgumentParser(description="Materialize generated files from Makefile.PL/Build.PL.")
    parser.add_argument("--dist", required=True, help="CPAN distribution name.")
    parser.add_argument(
        "--gen",
        action="append",
        default=[],
        help="Mapping rel_path:output_path (repeatable).",
    )
    parser.add_argument("--src-dir", default=None, help="Optional source dir override.")
    args = parser.parse_args()

    out_mapping: dict[str, Path] = {}
    for item in args.gen:
        rel, dest = item.split(":", 1)
        out_mapping[rel] = Path(dest)

    from cpan.tools.shim.external_mapping import EXTERNAL_DEPS

    src_dir = find_repo_src_dir(args.dist, args.src_dir)
    _, root_path = find_dist_root(src_dir)
    ext = EXTERNAL_DEPS.get(args.dist, {})
    run_shim_in_copy(root_path, extra_env=ext.get("env"), out_mapping=out_mapping)


if __name__ == "__main__":
    main()
