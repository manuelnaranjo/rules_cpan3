"""Unit tests for tools/seed_index.py."""

import json
import tempfile
import unittest
from pathlib import Path

from tools.seed_index import (
    parse_deps_txt,
    seed_index,
    strip_prefix_from_url,
)


class SeedIndexTest(unittest.TestCase):
    def test_strip_prefix_from_url(self) -> None:
        self.assertEqual(
            strip_prefix_from_url(
                "https://cpan.metacpan.org/authors/id/P/PM/PMQS/Compress-Raw-Zlib-2.226.tar.gz"
            ),
            "Compress-Raw-Zlib-2.226",
        )
        self.assertEqual(
            strip_prefix_from_url("https://example.com/Foo-1.0.tgz"),
            "Foo-1.0",
        )

    def test_parse_deps_txt(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            deps_file = Path(tmp) / "deps.txt"
            deps_file.write_text(
                "# comment\nAlgorithm-Diff 1.201\n\nDevel-PPPort 3.68 # inline\n",
                encoding="utf-8",
            )
            self.assertEqual(parse_deps_txt(deps_file), {"Algorithm-Diff", "Devel-PPPort"})

    def test_seed_index_generates_module_and_stubs(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            lock_path = tmp_path / "cpan.lock.json"
            lock_path.write_text(
                json.dumps({
                    "lock_version": "1.0",
                    "root_dependencies": ["Algorithm-Diff"],
                    "distributions": {
                        "Algorithm-Diff": {
                            "version": "1.201",
                            "url": "https://cpan.metacpan.org/authors/id/R/RJ/RJBS/Algorithm-Diff-1.201.tar.gz",
                            "sha256": "a" * 64,
                            "is_xs": False,
                            "provides": ["Algorithm::Diff"],
                            "dependencies": {
                                "runtime": ["ExtUtils-MakeMaker"],
                                "test": ["Test-Simple"],
                            },
                        },
                        "ExtUtils-MakeMaker": {
                            "version": "7.70",
                            "url": "https://cpan.metacpan.org/authors/id/B/BI/BINGOS/ExtUtils-MakeMaker-7.70.tar.gz",
                            "sha256": "b" * 64,
                            "is_xs": False,
                            "provides": ["ExtUtils::MakeMaker"],
                            "dependencies": {},
                        },
                        "Test-Simple": {
                            "version": "1.302195",
                            "url": "https://cpan.metacpan.org/authors/id/E/EX/EXODIST/Test-Simple-1.302195.tar.gz",
                            "sha256": "c" * 64,
                            "is_xs": False,
                            "provides": ["Test::More"],
                            "dependencies": {},
                        },
                    },
                }),
                encoding="utf-8",
            )
            overrides_path = tmp_path / "overrides.json"
            overrides_path.write_text(
                json.dumps({
                    "Algorithm-Diff": {
                        "patches": ["//patches:alg-diff.patch"],
                    }
                }),
                encoding="utf-8",
            )
            out_dir = tmp_path / "cpan-index"
            seed_index(
                lockfile_paths=[lock_path],
                deps_paths=[],
                overrides_path=overrides_path,
                output_dir=out_dir,
            )

            module_bazel = (out_dir / "MODULE.bazel").read_text(encoding="utf-8")
            self.assertIn('name = "cpan-index"', module_bazel)
            self.assertIn('name = "Algorithm-Diff"', module_bazel)
            self.assertIn('patches = [\n        "//patches:alg-diff.patch",\n    ]', module_bazel)
            self.assertIn('name = "ExtUtils-MakeMaker"', module_bazel)

            top_build = (out_dir / "BUILD.bazel").read_text(encoding="utf-8")
            self.assertIn('"//dists/Algorithm-Diff:update"', top_build)
            self.assertIn('"//dists/ExtUtils-MakeMaker:update"', top_build)

            alg_build = (out_dir / "dists" / "Algorithm-Diff" / "BUILD.bazel").read_text(
                encoding="utf-8"
            )
            self.assertIn('"--requested"', alg_build)
            self.assertIn('"--dep=ExtUtils-MakeMaker"', alg_build)
            self.assertIn('"--test-dep=Test-Simple"', alg_build)
            self.assertIn('"@Algorithm-Diff//:all_files"', alg_build)

            eumm_build = (out_dir / "dists" / "ExtUtils-MakeMaker" / "BUILD.bazel").read_text(
                encoding="utf-8"
            )
            self.assertNotIn('"--requested"', eumm_build)


if __name__ == "__main__":
    unittest.main()
