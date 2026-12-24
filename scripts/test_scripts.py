"""Checks the parts of the CI scripts that work without Xcode: python3 scripts/test_scripts.py"""
import json
import pathlib
import tempfile
import unittest

from PIL import Image

import check_ipa
import ci_summary
import screenshots


class ScriptTests(unittest.TestCase):
    def test_reads_every_screen_from_the_app(self):
        screens = screenshots.swift_screens(screenshots.SCREENS_FILE.read_text())
        for _, _, _, _, wanted in sum(screenshots.PLANS.values(), []):
            self.assertLessEqual(set(wanted or []), set(screens))
        source = "enum Screen: String {\n case a, b // note\n /// words\n case c\n }\n var isDemo: Bool"
        self.assertEqual(screenshots.swift_screens(source), ["a", "b", "c"])
        with self.assertRaises(SystemExit):
            screenshots.swift_screens('enum Screen: String {\n case a = "b"\n }')

    def test_settling(self):
        screen = Image.new("RGB", (400, 800), "white")
        self.assertTrue(screenshots.blank(screen))
        screen.paste("black", (0, 0, 400, 40))
        self.assertTrue(screenshots.blank(screen), "a status bar alone is still the launch screen")
        moved = screen.copy()
        moved.paste("black", (50, 300, 150, 400))
        self.assertFalse(screenshots.blank(moved))
        self.assertFalse(screenshots.same(screen, moved))
        caret = moved.copy()
        caret.paste("blue", (200, 300, 202, 320))
        self.assertTrue(screenshots.same(moved, caret))

    def test_crash_report(self):
        body = {
            "pid": 7, "exception": {"type": "EXC_BREAKPOINT"}, "asi": {"libswiftCore.dylib": ["Fatal error: boom"]},
            "usedImages": [{"name": "LastWave"}],
            "threads": [{"frames": []}, {"triggered": True, "frames": [
                {"imageIndex": 0, "symbol": "HomeView.body", "sourceFile": "HomeView.swift", "sourceLine": 12}]}],
        }
        text = '{"app_name":"LastWave"}\n' + json.dumps(body)
        self.assertIsNone(screenshots.crash_report(text, 8))
        self.assertIn("Fatal error: boom\n  LastWave  HomeView.body (HomeView.swift:12)", screenshots.crash_report(text, 7))

    def test_errors_have_file_and_line(self):
        url = f"file://{ci_summary.ROOT}/LastWave/App/A%20B.swift#EndingLineNumber=4&StartingLineNumber=4"
        results = {"errors": [{"message": "no", "sourceURL": url}, {"message": "link"}]}
        self.assertEqual(ci_summary.compiler_errors(results), [("LastWave/App/A B.swift", 5, "no"), ("", None, "link")])
        failure = {"nodeType": "Failure Message", "name": "ContractTests.swift:16: Expectation failed: a == b"}
        tests = {"testNodes": [{"nodeType": "Test Suite", "children": [
            {"nodeType": "Test Case", "name": "badges()", "children": [failure]}]}]}
        expected = ("LastWaveTests/Contracts/ContractTests.swift", 16, "badges(): Expectation failed: a == b")
        self.assertEqual(ci_summary.failed_tests(tests), [expected])

    def test_finds_a_leaked_secret(self):
        with tempfile.TemporaryDirectory() as name:
            folder = pathlib.Path(name)
            (folder / "clean").write_bytes(b"nothing")
            (folder / "app").mkdir()
            (folder / "app/plain").write_bytes(b"\0\1s3cret\0")
            (folder / "app/wide").write_bytes("s3cret".encode("utf-16-le"))
            self.assertEqual(check_ipa.files_with("s3cret", folder), ["app/plain", "app/wide"])


if __name__ == "__main__":
    unittest.main()
