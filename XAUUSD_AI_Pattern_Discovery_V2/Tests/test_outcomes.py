import sys
import unittest
from pathlib import Path
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Python"))
from build_dataset import evaluate_path

class OutcomeTests(unittest.TestCase):
    def test_buy_target_before_invalidation(self):
        # Pattern 100-110, range 10, BUY target 130.
        r = evaluate_path(np.array([1000,2000,3000]), np.array([111.,120.,130.]),
                          1000, 110., 100., 10.)
        self.assertEqual(r["first_breakout"], "BUY")
        self.assertTrue(r["reached_2r"])
        self.assertEqual(r["status"], "SUCCESS_2R")

    def test_sell_invalidation_before_target(self):
        r = evaluate_path(np.array([1000,2000,3000]), np.array([99.,105.,70.]),
                          1000, 110., 100., 10.)
        self.assertEqual(r["first_breakout"], "SELL")
        self.assertTrue(r["invalidated_before_2r"])
        self.assertFalse(r["reached_2r"])

    def test_no_boundary_break_is_censored(self):
        r = evaluate_path(np.array([1000,2000]), np.array([105.,107.]),
                          1000, 110., 100., 10.)
        self.assertEqual(r["status"], "RIGHT_CENSORED")

    def test_no_ticks_after_measurement_start(self):
        r = evaluate_path(np.array([1000,2000]), np.array([105.,107.]),
                          3000, 110., 100., 10.)
        self.assertEqual(r["status"], "NO_POST_PATTERN_TICKS")

if __name__ == "__main__":
    unittest.main()
