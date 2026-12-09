"""Exercise real entry points with only local stub update commands."""
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

BASH = os.environ.get('TEST_BASH', '/bin/bash')
REPO = Path(__file__).resolve().parents[1]


class EntrypointTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        self.config = self.root / 'config/wulfup/config'
        self.config.parent.mkdir(parents=True)
        self.trace = self.root / 'trace'
        self.env = dict(os.environ, HOME=str(self.root),
                        XDG_STATE_HOME=str(self.root / 'state'),
                        XDG_CONFIG_HOME=str(self.root / 'config'),
                        WULFUP_LOG='no', TRACE=str(self.trace),
                        PATH=str(self.bin) + ':/usr/bin:/bin')
        for key in ('WULFUP_LOGGED', 'WULFUP_LOCK_PARENT', 'WULFUP_LOG_FILE'):
            self.env.pop(key, None)
        for name in set(re.findall(r'WULFUP_OTHER_[A-Z_]+', (REPO / 'wulfup-other').read_text())):
            self.env[name] = 'no'

    def stub(self, name, body):
        path = self.bin / name
        path.write_text('#!' + BASH + '\n' + body + '\n')
        path.chmod(0o755)

    def run_script(self, name='wulfup-other', args=(), **env):
        return subprocess.run([BASH, str(REPO / name), *args],
                              env=dict(self.env, **env), capture_output=True,
                              text=True, timeout=10)

    def test_help_and_version_have_no_startup_side_effects(self):
        self.config.write_text('echo CONFIG_EXECUTED\nif\n')
        lock = self.root / 'state/wulfup/run.lock'
        lock.mkdir(parents=True)
        (lock / 'pid').write_text('123\n')
        self.stub('uname', 'echo PLATFORM_CHECKED >&2; exit 99')
        before = sorted(str(p) for p in self.root.rglob('*'))
        for option in ('--help', '-h', '--version', '-v'):
            result = self.run_script('wulfup', ['--clear-databases', option],
                                     WULFUP_LOG='invalid', WULFUP_LOG_KEEP_DAYS='invalid')
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(result.stdout)
            self.assertEqual(result.stderr, '')
        self.assertEqual(before, sorted(str(p) for p in self.root.rglob('*')))

    def test_pacstall_failure_stops_second_step(self):
        self.stub('pacstall', 'echo "$*" >> "$TRACE"; [[ "$1" != -Up ]]')
        result = self.run_script(WULFUP_OTHER_PACSTALL='yes')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(self.trace.read_text().splitlines(), ['-Up'])

    def test_continue_records_failure_and_runs_next_updater(self):
        self.stub('pacstall', 'echo "$*" >> "$TRACE"; exit 42')
        self.stub('rustup', 'echo rustup >> "$TRACE"')
        result = self.run_script(WULFUP_OTHER_PACSTALL='yes', WULFUP_OTHER_RUST='yes',
                                 CONTINUE_ON_ERROR='yes')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(self.trace.read_text().splitlines(), ['-Up', 'rustup'])
        self.assertIn('steps failed', result.stderr)

    def test_appimage_failure_is_not_swallowed_by_loop(self):
        apps = self.root / 'Applications'
        apps.mkdir()
        (apps / 'one.AppImage').touch()
        (apps / 'two.AppImage').touch()
        self.stub('appimageupdatetool', 'echo attempted >> "$TRACE"; exit 42')
        result = self.run_script(WULFUP_OTHER_APPIMAGE='yes')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(self.trace.read_text().splitlines(), ['attempted'])

    def test_doom_exhausted_retries_skip_sync(self):
        self.stub('doom', 'echo "$*" >> "$TRACE"; exit 42')
        self.stub('sleep', 'exit 0')
        result = self.run_script(WULFUP_OTHER_DOOM='yes', CONTINUE_ON_ERROR='yes')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(self.trace.read_text().splitlines(), ['up', 'up', 'up'])

    def test_successful_multistep_updater(self):
        self.stub('pacstall', 'echo "$*" >> "$TRACE"')
        result = self.run_script(WULFUP_OTHER_PACSTALL='yes')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.trace.read_text().splitlines(), ['-Up', '-U'])

    def test_uv_and_pipx_both_update(self):
        self.stub('pipx', 'if [[ "$1" == list ]]; then echo "package example"; else echo "pipx $*" >> "$TRACE"; fi')
        self.stub('uv', 'echo "uv $*" >> "$TRACE"')
        self.env.pop('WULFUP_OTHER_UV')
        result = self.run_script(WULFUP_OTHER_PIPX='yes')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.trace.read_text().splitlines(),
                         ['pipx upgrade-all', 'uv tool upgrade --all'])

    def test_uv_can_be_disabled_in_config(self):
        self.stub('uv', 'echo unexpected >> "$TRACE"; exit 42')
        self.config.write_text('WULFUP_OTHER_UV="no"\n')
        result = self.run_script(WULFUP_OTHER_UV='yes')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.trace.exists())

    def test_uv_failure_is_reported_and_can_continue(self):
        self.stub('uv', 'echo "uv $*" >> "$TRACE"; exit 42')
        self.stub('ya', 'echo "ya $*" >> "$TRACE"')
        result = self.run_script(WULFUP_OTHER_UV='yes', WULFUP_OTHER_YAZI='yes',
                                 CONTINUE_ON_ERROR='yes')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(self.trace.read_text().splitlines(),
                         ['uv tool upgrade --all', 'ya pkg upgrade'])
        self.assertIn('uv', result.stderr)


if __name__ == '__main__':
    unittest.main()
