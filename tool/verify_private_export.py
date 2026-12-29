"""Run with the bundled Python against this checkout; no live services."""

from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "test"))
from private_export_test import PrivateExportTests
from production_visuals_test import VisualTests


if __name__ == "__main__":
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(PrivateExportTests)
    for name in (
        "test_worker_exit_mid_write_recovers_only_that_export",
        "test_replay_still_checks_sources_and_rejects_mismatched_requests",
        "test_scope_rights_and_tampering",
    ):
        suite.addTest(VisualTests(name))
    for _ in range(30):
        suite.addTest(VisualTests("test_concurrent_workers_reuse_stage_and_recover_promoted_file"))
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    sys.exit(0 if result.wasSuccessful() else 1)
