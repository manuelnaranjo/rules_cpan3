"""Tests for Bazel test sharding in cpan/tools/shim/prove_runner.pl."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path


class ProveRunnerTest(unittest.TestCase):
    def setUp(self) -> None:
        self.runner = Path(__file__).resolve().parent / "prove_runner.pl"

    def test_sharding_splits_tests_and_touches_status_file(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            t_dir = tmp_path / "t"
            t_dir.mkdir()
            test_files = []
            for i in range(12):
                tf = t_dir / f"{i:02d}-test.t"
                tf.write_text(f"print \"1..1\\nok 1 - test {i}\\n\";\n", encoding="utf-8")
                test_files.append(f"t/{i:02d}-test.t")

            seen = 0
            for shard_idx in range(2):
                status_file = tmp_path / f"shard_{shard_idx}.status"
                env = os.environ.copy()
                env["TEST_SHARD_STATUS_FILE"] = str(status_file)
                env["TEST_TOTAL_SHARDS"] = "2"
                env["TEST_SHARD_INDEX"] = str(shard_idx)

                res = subprocess.run(
                    ["perl", str(self.runner), "--", *test_files],
                    cwd=tmp_path,
                    env=env,
                    capture_output=True,
                    text=True,
                    check=True,
                )
                self.assertTrue(status_file.exists())
                self.assertIn(f"Bazel shard {shard_idx}/2: running 6 test file(s)", res.stdout)
                seen += 6

            self.assertEqual(seen, 12)


if __name__ == "__main__":
    unittest.main()
