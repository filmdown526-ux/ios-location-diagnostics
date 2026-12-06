import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("analyze_jsonl.py")


class ReportTests(unittest.TestCase):
    def test_compares_phase_distances_and_keeps_source_unknown(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "test.jsonl"
            payload = {
                "session_id": "fixture",
                "phase": "simulation",
                "trial_id": 1,
                "accuracy_authorization": "full",
                "authorization_status": "authorized_when_in_use",
            }
            rows = [
                dict(payload, event="set_marker", monotonic_trial_seconds=150),
                dict(payload, event="fix", monotonic_trial_seconds=151,
                     latitude=0.0, longitude=1.0, horizontal_accuracy=5.0,
                     coordinate_valid=True, horizontal_accuracy_valid=True,
                     fix_valid=True, fix_fresh=True, fix_age_seconds=0.5,
                     target_distance_meters=0.0, physical_distance_meters=111195.0,
                     source_information_available=False),
                dict(payload, event="fix", monotonic_trial_seconds=152,
                     latitude=0.0, longitude=1.0, horizontal_accuracy=-1.0,
                     coordinate_valid=True, horizontal_accuracy_valid=False,
                     fix_valid=False, fix_fresh=False, fix_age_seconds=-1.0,
                     target_distance_meters=0.0, source_information_available=True,
                     is_simulated_by_software=True),
                dict(payload, event="trial_complete", reached_target=True),
            ]
            path.write_text("".join(json.dumps(row) + "\n" for row in rows), encoding="utf-8")
            result = subprocess.run(
                [sys.executable, str(SCRIPT), str(path)], capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            report = json.loads(result.stdout)
            session = report["sessions"][0]
            phase = session["phases"][0]
            self.assertEqual(phase["fixes"], 2)
            self.assertEqual(phase["invalid_fixes"], 1)
            self.assertEqual(phase["source_missing"], 1)
            self.assertEqual(phase["simulated_flag_counts"]["true"], 1)
            self.assertEqual(phase["simulated_flag_counts"]["unknown"], 1)
            self.assertEqual(phase["target_distance_meters"]["median"], 0)
            self.assertEqual(phase["horizontal_accuracy_meters"]["median"], 5)
            self.assertEqual(phase["negative_fix_age"], 1)
            self.assertEqual(phase["first_valid_fix_after_marker_seconds"], 1)
            self.assertEqual(session["cycles_completed"], 1)

    def test_reports_partial_final_line_and_keeps_complete_rows(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "partial.jsonl"
            path.write_text(
                '{"session_id":"s","phase":"baseline","event":"timeout","trial_id":1}\n'
                '{"session_id":"s","event":',
                encoding="utf-8",
            )
            result = subprocess.run(
                [sys.executable, str(SCRIPT), str(path)], capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            report = json.loads(result.stdout)
            self.assertEqual(report["ignored_partial_lines"], 1)
            self.assertEqual(report["sessions"][0]["phases"][0]["timeouts"], 1)

    def test_rejects_invalid_rows_followed_by_records(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "corrupt.jsonl"
            path.write_text(
                'invalid\n{"session_id":"s","phase":"baseline","event":"timeout"}\n',
                encoding="utf-8",
            )
            result = subprocess.run(
                [sys.executable, str(SCRIPT), str(path)], capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 2)
            self.assertIn(":1:", result.stderr)


if __name__ == "__main__":
    unittest.main()
