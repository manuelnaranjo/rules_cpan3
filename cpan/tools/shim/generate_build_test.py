"""Tests for cpan/tools/shim/generate_build.py."""

import unittest

from cpan.tools.shim.generate_build import compute_shard_count, render_dist_build_bazel


class GenerateBuildTest(unittest.TestCase):
    def test_compute_shard_count(self) -> None:
        self.assertEqual(compute_shard_count(0), 1)
        self.assertEqual(compute_shard_count(10), 1)
        self.assertEqual(compute_shard_count(11), 2)
        self.assertEqual(compute_shard_count(25), 3)
        self.assertEqual(compute_shard_count(1000), 50)

    def test_render_requested_dist_no_sharding(self) -> None:
        out = render_dist_build_bazel(
            "Algorithm-Diff",
            "Algorithm-Diff",
            is_requested=True,
            test_files=["t/00-basic.t", "t/01-more.t"],
        )
        self.assertIn('name = "dist"', out)
        self.assertIn('name = "test"', out)
        self.assertIn('main = "@rules_cpan//cpan/tools/shim:prove_runner.pl"', out)
        self.assertIn('"t/00-basic.t"', out)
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
