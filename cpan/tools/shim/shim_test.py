"""Tests for Perl build shims (ExtUtils::MakeMaker, Module::Build, Devel::CheckLib, pkg-config)."""

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path


class ShimTest(unittest.TestCase):
    def setUp(self) -> None:
        self.shim_root = Path(__file__).resolve().parent
        self.shim_lib = self.shim_root / "lib"
        self.shim_bin = self.shim_root / "bin"

    def _run_perl(self, script_content: str, filename: str) -> tuple[dict, list[dict]]:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            script = tmp_path / filename
            script.write_text(script_content, encoding="utf-8")
            out_json = tmp_path / "out.json"
            tool_log = tmp_path / "tools.jsonl"

            env = os.environ.copy()
            env["PERL5LIB"] = str(self.shim_lib)
            env["PATH"] = f"{self.shim_bin}:{env.get('PATH', '')}"
            env["CPAN_SHIM_OUT"] = str(out_json)
            env["CPAN_SHIM_TOOL_LOG"] = str(tool_log)

            subprocess.run(["perl", str(script)], env=env, check=True, cwd=tmp_path)
            captured = json.loads(out_json.read_text(encoding="utf-8"))
            tools = []
            if tool_log.exists():
                for line in tool_log.read_text(encoding="utf-8").splitlines():
                    if line.strip():
                        tools.append(json.loads(line))
            return captured, tools

    def test_makemaker_and_checklib_and_pkgconfig(self) -> None:
        makefile_pl = """
use strict;
use warnings;
use Devel::CheckLib qw(check_lib_or_exit);
use ExtUtils::MakeMaker;

check_lib_or_exit(lib => 'z', header => 'zlib.h');
my $cflags = `pkg-config --cflags zlib`;
chomp $cflags;

WriteMakefile(
    NAME         => 'Compress::Raw::Zlib',
    VERSION      => '2.226',
    INC          => $cflags,
    LIBS         => ['-lz'],
    PREREQ_PM    => { 'Exporter' => '0' },
);
"""
        captured, tools = self._run_perl(makefile_pl, "Makefile.PL")
        self.assertEqual(captured["builder"], "ExtUtils::MakeMaker")
        self.assertEqual(len(captured["writes"]), 1)
        write = captured["writes"][0]
        self.assertEqual(write["NAME"], "Compress::Raw::Zlib")
        self.assertEqual(write["INC"], "-I/shim/include")
        self.assertEqual(tools[0]["tool"], "Devel::CheckLib")
        self.assertEqual(tools[1]["tool"], "pkg-config")

    def test_module_build(self) -> None:
        build_pl = """
use strict;
use warnings;
use Module::Build;

my $build = Module::Build->new(
    module_name => 'Foo::Bar',
    requires    => { 'perl' => '5.010' },
);
$build->create_build_script();
"""
        captured, _ = self._run_perl(build_pl, "Build.PL")
        self.assertEqual(captured["builder"], "Module::Build")
        self.assertEqual(captured["writes"][0]["module_name"], "Foo::Bar")


if __name__ == "__main__":
    unittest.main()
