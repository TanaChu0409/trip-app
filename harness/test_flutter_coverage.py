from pathlib import Path
import tempfile
import unittest

from harness.flutter_coverage import count_lines


class FlutterCoverageTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.app = Path(tmp.name) / "app"

    def test_counts_unique_app_lines_from_absolute_and_relative_records(self):
        p = self.app / "lib" / "main.dart"
        report = f"""SF:lib/main.dart
DA:1,0
DA:2,5
end_of_record
SF:{p}
DA:1,2
DA:3,0
end_of_record
SF:lib/another.dart
DA:3,1,checksum
end_of_record"""
        self.assertEqual(count_lines(report, self.app), (3, 4))

    def test_excludes_external_and_non_lib_source(self):
        report = """SF:lib/example.dart
DA:1,0
end_of_record
SF:test/example_test.dart
DA:10,3
end_of_record
SF:../other/lib/a.dart
DA:9,80
end_of_record"""
        self.assertEqual(count_lines(report, self.app), (0, 1))

    def test_empty_or_external_only_report_fails(self):
        for report in ("", "SF:../other/lib/a.dart\nDA:9,80\nend_of_record"):
            with self.subTest(report=report):
                with self.assertRaisesRegex(ValueError, "no executable lines"):
                    count_lines(report, self.app)

    def test_negative_hit_count_is_invalid(self):
        with self.assertRaisesRegex(ValueError, "invalid LCOV"):
            count_lines("SF:lib/a.dart\nDA:2,-1\nend_of_record", self.app)
