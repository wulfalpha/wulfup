"""Safety checks using temporary state and no package-manager commands."""
import os
from pathlib import Path
import signal
import subprocess
import tempfile
import time
import unittest

BASH = os.environ.get('TEST_BASH', '/bin/bash')
LIB = Path(__file__).resolve().parents[1] / 'wulfup-lib.sh'


class SafetyTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.env = dict(os.environ, TEST_LIB=str(LIB), XDG_STATE_HOME=str(self.root))
        self.env.pop('WULFUP_LOCK_PARENT', None)

    def run_shell(self, body, **env):
        return subprocess.run([BASH, '-c', 'set -euo pipefail; source "$TEST_LIB"; ' + body],
                              env=dict(self.env, **env), capture_output=True, text=True, timeout=5)

    def test_validation(self):
        for setting in ('AUTO_YES=maybe', 'NALA_MODE=true', 'CACHE_LIMIT=6',
                        'AUR_HELPER=oops', 'PKG_MANAGER=oops', 'MIN_FREE_BYTES=08',
                        'MIN_FREE_BYTES=9999999999999999999', 'WULFUP_OTHER_NPM=typo'):
            with self.subTest(setting=setting):
                result = self.run_shell(setting + '; validate_config')
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn('Invalid', result.stderr)
        result = self.run_shell('PKG_MANAGER=both; MIN_FREE_BYTES=0; validate_config; [[ -z "$PKG_MANAGER" ]]')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_lock_contention_cleanup_and_child(self):
        owner = subprocess.Popen([BASH, '-c', '''set -euo pipefail
source "$TEST_LIB"
acquire_run_lock
WULFUP_LOCK_PARENT=$$ bash -c 'source "$TEST_LIB"; acquire_run_lock' || exit 9
printf 'ready\\n'
read -r release
'''], env=self.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            self.assertEqual(owner.stdout.readline().strip(), 'ready')
            result = self.run_shell('acquire_run_lock')
            self.assertEqual(result.returncode, 2, result.stderr)
            owner.communicate('done\n', timeout=5)
            self.assertEqual(owner.returncode, 0)
            self.assertFalse((self.root / 'wulfup/run.lock').exists())
            self.assertEqual(self.run_shell('acquire_run_lock; exit 37').returncode, 37)
            self.assertFalse((self.root / 'wulfup/run.lock').exists())
        finally:
            if owner.poll() is None:
                owner.kill()
                owner.communicate()

    def test_handled_signals_release_lock_and_preserve_status(self):
        for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            with self.subTest(signal=sig):
                owner = subprocess.Popen([BASH, '-c', '''set -euo pipefail
source "$TEST_LIB"
acquire_run_lock
printf 'ready\\n'
read -r release
'''], env=self.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE, text=True)
                try:
                    self.assertEqual(owner.stdout.readline().strip(), 'ready')
                    owner.send_signal(sig)
                    owner.wait(timeout=5)
                    self.assertEqual(owner.returncode, 128 + sig)
                    self.assertFalse((self.root / 'wulfup/run.lock').exists())
                finally:
                    if owner.poll() is None:
                        owner.kill()
                    owner.communicate()

    def test_stale_lock_is_not_removed(self):
        lock = self.root / 'wulfup/run.lock'
        lock.mkdir(parents=True)
        (lock / 'pid').write_text('99999999\n')
        self.assertEqual(self.run_shell('acquire_run_lock').returncode, 2)
        self.assertTrue(lock.exists())

    def test_retention_scope(self):
        names = ['wulfup-20200101T000000Z-ABC123', 'wulfup-other-20200101-000000.log',
                 'unrelated.log', 'wulfup-20200101T000000Z-XYZ789']
        for name in names:
            p = self.root / name
            p.touch()
            os.utime(p, (time.time() - 40 * 86400,) * 2)
        current = self.root / names[-1]
        link = self.root / 'wulfup-20200101T000000Z-SYM123'
        link.symlink_to(self.root / 'unrelated.log')
        result = self.run_shell('prune_logs', WULFUP_LOG_FILE=str(current), WULFUP_LOG='yes')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((self.root / names[0]).exists())
        self.assertFalse((self.root / names[1]).exists())
        self.assertTrue((self.root / 'unrelated.log').exists())
        self.assertTrue(current.exists())
        self.assertTrue(link.is_symlink())

    def test_retention_disabled_and_invalid(self):
        p = self.root / 'wulfup-20200101T000000Z-ABC123'
        p.touch()
        os.utime(p, (1, 1))
        self.assertEqual(self.run_shell('prune_logs', WULFUP_LOG_KEEP_DAYS='0',
                                       WULFUP_LOG_FILE=str(self.root / 'current')).returncode, 0)
        self.assertTrue(p.exists())
        self.assertEqual(self.run_shell('prune_logs', WULFUP_LOG_KEEP_DAYS='oops').returncode, 1)


if __name__ == '__main__':
    unittest.main()
