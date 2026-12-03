import importlib.util
from pathlib import Path
import unittest

PATH = Path(__file__).resolve().parents[2] / 'scripts' / 'benchmark-performance.py'
spec = importlib.util.spec_from_file_location('benchmark', PATH)
benchmark = importlib.util.module_from_spec(spec)
spec.loader.exec_module(benchmark)

class PerformanceToolTests(unittest.TestCase):
    def test_cpu_time_parsing(self):
        self.assertEqual(benchmark.cpu_seconds('01:02.50'), 62.5)
        self.assertEqual(benchmark.cpu_seconds('01:02:03'), 3723)
        self.assertEqual(benchmark.cpu_seconds('1-01:00:00'), 90000)

    def test_tree_is_scoped(self):
        rows = {1: {'parent': 0}, 2: {'parent': 1}, 3: {'parent': 2}, 4: {'parent': 0}}
        self.assertEqual(benchmark.descendants(rows, 1), {1, 2, 3})
        self.assertEqual(benchmark.descendants(rows, 100), set())
