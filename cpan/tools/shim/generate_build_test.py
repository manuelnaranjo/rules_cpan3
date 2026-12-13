"""Tests for cpan/tools/shim/generate_build.py."""

import unittest

from cpan.tools.shim.generate_build import render_dist_build_bazel


class GenerateBuildTest(unittest.TestCase):
    def test_render_requested_dist(self) -> None:
        out = render_dist_build_bazel(
            "Algorithm-Diff",
            "Algorithm-Diff",
            is_requested=True,
            test_files=["t/00-basic.t"],
        )
        self.assertIn('name = "dist"', out)
        self.assertIn('name = "test_0"', out)
        self.assertIn('main = "t/00-basic.t"', out)
        self.assertIn('name = "test"', out)
        self.assertIn('name = "generate_build"', out)
        self.assertIn('name = "update"', out)
        self.assertIn('"--requested"', out)

    def test_render_transitive_dist(self) -> None:
        out = render_dist_build_bazel("Exporter", "Exporter", is_requested=False)
        self.assertIn('name = "dist"', out)
        self.assertNotIn('name = "test"', out)
        self.assertIn('name = "update"', out)


if __name__ == "__main__":
    unittest.main()
