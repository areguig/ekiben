"""Tests for the coverage gate's decisions: run with `python3 -m unittest discover -s scripts`."""
import unittest

from coverage import check, gate, percentages, raised


class CheckTests(unittest.TestCase):
    def test_coverage_at_its_floor_passes_and_prints_rounded_down(self):
        lines, failed = check({"Core": 90.69}, {"Core": 90.6})
        self.assertFalse(failed)
        self.assertEqual(lines, ["Core          90.6%  ✔ floor 90.6"])

    def test_coverage_below_its_floor_fails(self):
        lines, failed = check({"Core": 90.39, "CLI": 80.0}, {"Core": 90.6, "CLI": 70.0})
        self.assertTrue(failed)
        self.assertIn("✘ below 90.6", lines[1])

    def test_drift_within_the_tolerance_passes_and_says_so(self):
        lines, failed = check({"Core": 90.72}, {"Core": 90.8})
        self.assertFalse(failed)
        self.assertEqual(lines, ["Core          90.7%  ✔ floor 90.8, 0.1 under within 0.2"])
        _, failed = check({"Core": 90.6}, {"Core": 90.8})
        self.assertFalse(failed)

    def test_a_floor_with_no_measure_fails(self):
        lines, failed = check({"Core": 95.0}, {"Core": 90.6, "MCP": 89.5})
        self.assertTrue(failed)
        self.assertIn("✘ not measured, floor 89.5", lines[1])

    def test_a_measure_with_no_floor_fails(self):
        _, failed = check({"Core": 95.0, "New": 10.0}, {"Core": 90.6})
        self.assertTrue(failed)


class RaiseTests(unittest.TestCase):
    def test_floors_only_go_up_and_unmeasured_ones_are_kept(self):
        floors = raised({"Core": 80.0, "CLI": 71.27, "New": 12.34}, {"Core": 90.6, "CLI": 69.6, "MCP": 89.5})
        self.assertEqual(floors, {"Core": 90.6, "CLI": 71.2, "New": 12.3, "MCP": 89.5})

    def test_raising_writes_floors_that_pass(self):
        _, failed, written = gate({"Core": 95.0, "New": 12.34}, {"Core": 90.6}, raise_floors=True)
        self.assertFalse(failed)
        self.assertEqual(written, {"Core": 95.0, "New": 12.3})

    def test_raising_writes_nothing_when_a_package_lost_its_measure(self):
        _, failed, written = gate({"Core": 95.0}, {"Core": 90.6, "MCP": 89.5}, raise_floors=True)
        self.assertTrue(failed)
        self.assertIsNone(written)

    def test_checking_writes_nothing(self):
        _, failed, written = gate({"Core": 95.0}, {"Core": 90.6}, raise_floors=False)
        self.assertFalse(failed)
        self.assertIsNone(written)

    def test_a_package_with_no_lines_gets_no_measure(self):
        self.assertEqual(percentages({"Core": {"a.swift": (3, 4)}, "Empty": {"b.swift": (0, 0)}}), {"Core": 75.0})


if __name__ == "__main__":
    unittest.main()
