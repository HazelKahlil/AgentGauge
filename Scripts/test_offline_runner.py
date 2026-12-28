"""Run from the project root: /usr/bin/python3 -I Scripts/test_offline_runner.py"""
import subprocess
import sys
import unittest


class OfflineRunnerTests(unittest.TestCase):
    @staticmethod
    def invoke(child):
        probe = ("import runpy,sys; run = runpy.run_path('Scripts/run_offline_tests.py')['run'];"
                 "sys.exit(run([sys.executable, '-I', '-c', sys.argv[1]]))")
        return subprocess.run([sys.executable, "-I", "-c", probe, child],
                              env={"PATH": "/usr/bin:/bin", "DEEPSEEK_API_KEY": "FAKE_CANARY"},
                              capture_output=True)

    def test_failure_does_not_echo_environment_or_child_diagnostics(self):
        child = """
import os, sys
if 'DEEPSEEK_API_KEY' in os.environ or os.environ['HOME'] != os.environ['CFFIXED_USER_HOME']:
    sys.exit(2)
print("DEEPSEEK_API_KEY=FAKE_CANARY")
print("/Tests/TokenSpendTests.swift:12: error: XCTAssertEqual failed: FAKE_CANARY", file=sys.stderr)
print("continuation: FAKE_CANARY", file=sys.stderr)
sys.exit(7)
"""
        result = self.invoke(child)
        self.assertEqual(result.returncode, 7)
        self.assertTrue(b"TokenSpendTests.swift:12" in result.stdout)
        self.assertFalse(b"FAKE_CANARY" in result.stdout + result.stderr)

    def test_success_suppresses_both_streams_and_binary_diagnostics(self):
        result = self.invoke(r"""
import os
os.write(1, b'FAKE_CANARY\xff\n')
os.write(2, b'/untracked/FAKE_CANARY.swift:2: error: secret\n')
""")
        self.assertEqual(result.returncode, 0)
        self.assertTrue(result.stdout == b"swift test passed\n" and not result.stderr)

    def test_fatal_diagnostic_keeps_only_the_known_location_and_exit_code(self):
        result = self.invoke(r"""
import os, sys
os.write(2, b'/tmp/FAKE_CANARY/NousStore.swift:44:9: fatal error: secret\xff\n')
sys.exit(23)
""")
        self.assertEqual(result.returncode, 23)
        self.assertTrue(result.stdout == b"Test error at NousStore.swift:44\nswift test failed (output withheld)\n")
        self.assertFalse(result.stderr)


if __name__ == "__main__":
    unittest.main()
