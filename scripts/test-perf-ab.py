"""Portable regression checks for the PresentMon CSV and paired report."""

import csv
import importlib.util
import io
from contextlib import redirect_stdout
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("perf_ab", Path(__file__).with_name("perf-ab.py"))
perf_ab = importlib.util.module_from_spec(spec)
spec.loader.exec_module(perf_ab)


class PresentTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.csv = Path(directory.name) / "presents.csv"

    def write(self, records, interval="msBetweenPresents"):
        with self.csv.open("w", newline="", encoding="utf-8-sig") as file:
            csv_writer = csv.writer(file)
            csv_writer.writerow(["ProcessID", "SwapChainAddress", "Runtime", "TimeInSeconds",
                                 "Dropped", interval])
            csv_writer.writerows(records)

    def test_selects_dxgi_pid_and_includes_dropped_intervals(self):
        self.write([
            (42, "a", "DXGI", 0.000, 0, 1000),
            (42, "a", "DXGI", 0.020, 0, 20),
            (42, "a", "DXGI", 0.110, 1, 90),
            (10, "a", "DXGI", 0.600, 0, 600),
            (42, "a", "D3D9", 0.700, 0, 700),
        ])
        result = perf_ab.presents(self.csv, 42, .11)
        self.assertEqual(result["intervals"], 2)
        self.assertEqual(result["dropped_presents"], 1)
        self.assertAlmostEqual(result["fps_mean"], 1000 / 55)
        self.assertEqual(result["p95_ms"], 90)
        self.assertAlmostEqual(result["fps_1pct_low"], 1000 / 90)

    def test_reports_ambiguous_swapchains(self):
        records = [(42, addr, "DXGI", i / 10, 0, 100)
                   for addr in ("a", "b") for i in range(10)]
        self.write(records, interval="MsBetweenPresents")
        with self.assertRaisesRegex(ValueError, "Multiple substantial swap chains"):
            perf_ab.presents(self.csv, 42, 1)
        self.assertEqual(perf_ab.presents(self.csv, 42, 1, swapchain="b")["swapchain"], "b")

    def test_rejects_truncated_run(self):
        self.write([(42, "a", "DXGI", n * .01, 0, 10) for n in range(10)])
        with self.assertRaisesRegex(ValueError, "duration"):
            perf_ab.presents(self.csv, 42, 1)

    def test_rejects_disagreement_in_time_columns(self):
        self.write([(42, "a", "DXGI", n * .1, 0, 5) for n in range(11)])
        with self.assertRaisesRegex(ValueError, "disagree"):
            perf_ab.presents(self.csv, 42, 1)

    def test_keeps_global_tail_instead_of_averaging_window_percentiles(self):
        metrics = perf_ab.distribution([20] * 98 + [200, 400])
        self.assertEqual(metrics["p95_ms"], 20)
        self.assertEqual(metrics["p99_ms"], 200)
        self.assertEqual(metrics["fps_1pct_low"], 2.5)


class ReportTests(unittest.TestCase):
    def test_ignores_invalid_and_unpaired_trials(self):
        with tempfile.TemporaryDirectory() as directory:
            session = Path(directory)
            perf_ab.save(session / "session.json", {"variant": "06"})
            for number, name, ms, valid in (
                (1, "04", 50, True), (1, "06", 40, True),
                (2, "04", 60, True), (2, "06", 10, False), (3, "04", 10, True),
            ):
                target = session / f"{number:02}-{name}"
                target.mkdir()
                perf_ab.save(target / "result.json", {
                    "validation_ok": valid, "order": ["04", "06"],
                    "present": dict(perf_ab.distribution([ms] * 120), dropped_presents=0),
                })
            with redirect_stdout(io.StringIO()):
                perf_ab.report(session)
            result = perf_ab.load(session / "comparison.json")
            self.assertEqual(result["valid_pairs"], 1)
            self.assertEqual(result["median_delta"]["p95_ms"], -10)
            self.assertFalse(result["all_candidate_p95_at_most_33_33_ms"])

    def test_partial_log_keeps_missing_counters_unknown(self):
        result = perf_ab.log_metrics("the card 7029 MB in use of a budget of 6787 MB")
        self.assertEqual(result, {"local_peak_over_budget_reported_mb": 242})


    def test_log_counters_keep_summary_windows_and_cache_samples_distinct(self):
        result = perf_ab.log_metrics(
            "frame times: 7 frames, median 140.2 ms, p95 200.0, p99 300.0\n"
            "frame times: 3 frames, median 241.0 ms, p95 305.0, p99 305.0\n"
            "shaders from the cache and translated so far hits=24 misses=1\n"
            "shaders from the cache and translated so far hits=37 misses=2\n"
            "1.0 fps, 90.0 ms/frame (1.0 preparing: copies 8.0 ms 12.0 MB, "
            "textures 14.0 ms 30.0 MB; 1.0 on the GPU; 9.0 copying back 0.7 MB), "
            "961 draws/frame, dropped 212 without a host pipeline (0 being made) and 299 indirect"
        )
        self.assertEqual(result["frames_in_logged_windows"], 10)
        self.assertEqual(result["frame_window_p95_ms"]["median"], 252.5)
        self.assertEqual(result["shader_cache_last_cumulative_sample"], {"hits": 37, "misses": 2})
        self.assertEqual(result["draws_per_frame"]["median"], 961)
        self.assertEqual(result["shader_copy_back_mb_per_frame"]["median"], 0.7)


if __name__ == "__main__":
    unittest.main()
