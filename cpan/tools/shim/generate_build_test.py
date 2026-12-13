"""Tests for cpan/tools/shim/generate_build.py."""

import tempfile
import unittest
from pathlib import Path

from cpan.tools.shim.generate_build import (
    compute_shard_count,
    discover_test_files,
    render_dist_build_bazel,
)


class GenerateBuildTest(unittest.TestCase):
    def test_compute_shard_count(self) -> None:
        self.assertEqual(compute_shard_count(0), 1)
        self.assertEqual(compute_shard_count(10), 1)
        self.assertEqual(compute_shard_count(11), 2)
        self.assertEqual(compute_shard_count(25), 3)
        self.assertEqual(compute_shard_count(1000), 50)

    def test_discover_test_files_with_top_level_dir(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "Algorithm-Diff-1.201"
            t_dir = root / "t"
            t_dir.mkdir(parents=True)
            (t_dir / "base.t").write_text("1;\n", encoding="utf-8")
            (t_dir / "oo.t").write_text("1;\n", encoding="utf-8")

            dist_root, files = discover_test_files(Path(tmp))
            self.assertEqual(dist_root, "Algorithm-Diff-1.201")
            self.assertEqual(files, ["t/base.t", "t/oo.t"])

    def test_render_requested_dist_no_sharding(self) -> None:
        out = render_dist_build_bazel(
            "Algorithm-Diff",
            "Algorithm-Diff",
            is_requested=True,
            test_files=["t/00-basic.t", "t/01-more.t"],
            dist_root="Algorithm-Diff-1.201",
            runtime_deps=["Exporter"],
            test_deps=["Test-Simple"],
        )
        self.assertIn('name = "dist"', out)
        self.assertIn('name = "test"', out)
        self.assertIn('main = "@rules_cpan//cpan/tools/shim:prove_runner.pl"', out)
        self.assertIn('"--dist-root=Algorithm-Diff-1.201"', out)
        self.assertIn('"t/00-basic.t"', out)
        self.assertIn('"//dists/Exporter:dist"', out)
        self.assertIn('"//dists/Test-Simple:dist"', out)
        self.assertIn('"--dep=Exporter"', out)
        self.assertIn('"--test-dep=Test-Simple"', out)
        self.assertNotIn("shard_count", out)
        self.assertIn('name = "generate_build"', out)
        self.assertIn('name = "update"', out)
        self.assertIn('"--requested"', out)

    def test_render_requested_dist_with_sharding(self) -> None:
        tests = [f"t/{i:02d}-test.t" for i in range(15)]
        out = render_dist_build_bazel(
            "Big-Dist",
            "Big-Dist",
            is_requested=True,
            test_files=tests,
        )
        self.assertIn("shard_count = 2", out)

    def test_render_transitive_dist(self) -> None:
        out = render_dist_build_bazel("Exporter", "Exporter", is_requested=False)
        self.assertIn('name = "dist"', out)
        self.assertNotIn('name = "test"', out)
        self.assertIn('name = "update"', out)


if __name__ == "__main__":
    unittest.main()
