"""Tests for multi-platform Config snapshots and select() emission."""

import unittest

from cpan.tools.shim.config_snapshots import PLATFORMS
from cpan.tools.shim.select_emitter import emit_select


class SelectEmitterTest(unittest.TestCase):
    def test_platforms_present(self) -> None:
        self.assertEqual(
            set(PLATFORMS.keys()),
            {"linux_x86_64", "linux_arm64", "macos_arm64", "macos_x86_64"},
        )
        self.assertEqual(PLATFORMS["linux_x86_64"]["osname"], "linux")
        self.assertEqual(PLATFORMS["macos_arm64"]["osname"], "darwin")

    def test_uniform_list(self) -> None:
        result = emit_select({
            "linux_x86_64": ["-DFOO"],
            "linux_arm64": ["-DFOO"],
            "macos_arm64": ["-DFOO"],
            "macos_x86_64": ["-DFOO"],
        })
        self.assertNotIn("select(", result)
        self.assertIn('"-DFOO"', result)

    def test_os_split_select(self) -> None:
        result = emit_select({
            "linux_x86_64": ["-DLINUX"],
            "linux_arm64": ["-DLINUX"],
            "macos_arm64": ["-DMACOS"],
            "macos_x86_64": ["-DMACOS"],
        })
        self.assertIn("select({", result)
        self.assertIn('"@platforms//os:linux"', result)
        self.assertIn('"@platforms//os:macos"', result)
        self.assertIn('"-DLINUX"', result)
        self.assertIn('"-DMACOS"', result)


if __name__ == "__main__":
    unittest.main()
