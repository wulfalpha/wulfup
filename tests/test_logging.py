"""Isolated logging checks; never invoke package managers."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

BASH = os.environ.get('TEST_BASH', '/bin/bash')
LIB = Path(__file__).resolve().parents[1] / 'wulfup-lib.sh'


class LoggingTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.runner = self.root / 'runner with spaces'
        self.runner.write_text('''#!/usr/bin/env bash
set -euo pipefail
source "$TEST_LIB"
start_logging "$@"
printf 'argument: %s\\n' "$1"
printf 'diagnostic\\n' >&2
if [[ ${TEST_CONFIG:-no} == yes ]]; then load_config; fi
exit 37
''')
        self.env = dict(os.environ, TEST_LIB=str(LIB),
                        XDG_CONFIG_HOME=str(self.root / 'config'),
                        WULFUP_LOG_DIR=str(self.root / 'logs'), SHELL='/bin/false')
        self.env.pop('WULFUP_LOGGED', None)
        self.env.pop('WULFUP_LOG', None)

    def run_script(self, **env):
        return subprocess.run([BASH, str(self.runner), "spaces ' $literal;"],
                              env=dict(self.env, **env), capture_output=True,
                              text=True, timeout=10)

    def test_transcript_status_arguments_and_permissions(self):
        for _ in range(2):
            result = self.run_script()
            self.assertEqual(result.returncode, 37, result.stderr)
        logs = list((self.root / 'logs').glob('runner*'))
        self.assertEqual(len(logs), 2)
        for log in logs:
            self.assertEqual(log.stat().st_mode & 0o777, 0o600)
            self.assertIn("argument: spaces ' $literal;", log.read_text())
            self.assertIn('diagnostic', log.read_text())

    def test_recorded_signal_exit_releases_lock(self):
        self.runner.write_text('''#!/usr/bin/env bash
set -euo pipefail
source "$TEST_LIB"
start_logging "$@"
acquire_run_lock
kill -s "$TEST_SIGNAL" "$$"
exit 99
''')
        for signal_name, status in (('INT', 130), ('TERM', 143), ('HUP', 129)):
            with self.subTest(signal=signal_name):
                result = self.run_script(TEST_SIGNAL=signal_name,
                                         XDG_STATE_HOME=str(self.root / 'state'))
                self.assertEqual(result.returncode, status, result.stderr)
                self.assertFalse((self.root / 'state/wulfup/run.lock').exists())

    def test_disabled(self):
        self.assertEqual(self.run_script(WULFUP_LOG='no').returncode, 37)
        self.assertFalse((self.root / 'logs').exists())

    def test_invalid_setting(self):
        result = self.run_script(WULFUP_LOG='maybe')
        self.assertEqual(result.returncode, 1)
        self.assertIn('WULFUP_LOG must', result.stderr)

    def test_unusable_directory(self):
        blocked = self.root / 'file'
        blocked.touch()
        result = self.run_script(WULFUP_LOG_DIR=str(blocked))
        self.assertEqual(result.returncode, 1)
        self.assertIn('Cannot create log', result.stderr)

    def test_broken_configuration_is_recorded_before_execution(self):
        config = self.root / 'config/wulfup/config'
        config.parent.mkdir(parents=True)
        config.write_text('echo SHOULD_NOT_RUN\nif\n')
        result = self.run_script(TEST_CONFIG='yes')
        self.assertEqual(result.returncode, 1)
        log = next((self.root / 'logs').glob('runner*')).read_text()
        self.assertIn('Loading config:', log)
        self.assertIn('Invalid config:', log)
        self.assertNotIn('SHOULD_NOT_RUN', log)

    def test_nested_run_reuses_transcript(self):
        self.assertEqual(self.run_script(WULFUP_LOGGED='1').returncode, 37)
        self.assertFalse((self.root / 'logs').exists())


if __name__ == '__main__':
    unittest.main()
