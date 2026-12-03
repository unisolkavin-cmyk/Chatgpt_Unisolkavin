import sys
import unittest
from pathlib import Path
import numpy as np

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"Python"))
from build_dataset import evaluate_ohlc_path

class OHLCOutcomeTests(unittest.TestCase):
    def test_buy_target_before_invalidation(self):
        r=evaluate_ohlc_path(np.array([60,120,180]),np.array([111.,120.,130.]),np.array([110.,112.,115.]),0,110.,100.)
        self.assertEqual(r["direction"],"BUY")
        self.assertTrue(r["reached_2r"])
        self.assertEqual(r["status"],"SUCCESS_2R")

    def test_sell_invalidated_before_target(self):
        r=evaluate_ohlc_path(np.array([60,120,180]),np.array([105.,111.,120.]),np.array([99.,105.,70.]),0,110.,100.)
        self.assertEqual(r["direction"],"SELL")
        self.assertTrue(r["invalidated_before_2r"])

    def test_both_boundaries_same_first_bar_ambiguous(self):
        r=evaluate_ohlc_path(np.array([60]),np.array([112.]),np.array([98.]),0,110.,100.)
        self.assertEqual(r["status"],"AMBIGUOUS_FIRST_BREAKOUT")

    def test_target_and_invalidation_same_bar_ambiguous(self):
        r=evaluate_ohlc_path(np.array([60,120]),np.array([112.,131.]),np.array([105.,99.]),0,110.,100.)
        self.assertEqual(r["status"],"AMBIGUOUS_TARGET_AND_INVALIDATION_SAME_BAR")

    def test_no_breakout_right_censored(self):
        r=evaluate_ohlc_path(np.array([60,120]),np.array([108.,109.]),np.array([102.,101.]),0,110.,100.)
        self.assertEqual(r["status"],"RIGHT_CENSORED")

if __name__=="__main__": unittest.main()
