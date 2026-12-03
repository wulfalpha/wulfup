"""Information flags of wulfup.ps1 must work before updater initialization."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

PWSH = shutil.which('pwsh')


@unittest.skipUnless(PWSH, 'pwsh (PowerShell 7) is not installed')
class WindowsInformationFlagsTest(unittest.TestCase):
    def test_information_flags_are_independent_of_runtime_setup(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            # Copy only the script: the library must not be needed for these flags.
            updater = root / 'wulfup.ps1'
            shutil.copyfile(Path(__file__).resolve().parents[1] / 'wulfup.ps1', updater)
            config = root / 'config' / 'wulfup'
            config.mkdir(parents=True)
            (config / 'config.psd1').write_text("@{ NOT_A_SETTING = 'CONFIG_LOADED' }\n")
            env = dict(os.environ,
                       XDG_CONFIG_HOME=str(root / 'config'),
                       XDG_STATE_HOME=str(root / 'state'))
            env.pop('WULFUP_LOGGED', None)
            for flag in ('--help', '-h', '--version', '-v'):
                with self.subTest(flag=flag):
                    result = subprocess.run(
                        [PWSH, '-NoProfile', '-NonInteractive', '-File', str(updater), flag],
                        env=env, capture_output=True, text=True, timeout=60)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(result.stderr, '')
                    self.assertNotIn('\x1b', result.stdout)
                    self.assertNotIn('CONFIG_LOADED', result.stdout)
                    if flag in ('--help', '-h'):
                        self.assertIn('wulfup [OPTIONS]', result.stdout)
                        self.assertIn('--winget-user-only', result.stdout)
                    else:
                        self.assertRegex(result.stdout, r'^wulfup version \d+\.\d+\.\d+\n$')
                    self.assertFalse((root / 'state').exists())


@unittest.skipUnless(PWSH and os.name == 'nt', 'needs pwsh on Windows')
class WindowsConfigTest(unittest.TestCase):
    """A Bash-style config must be reported, not silently ignored."""

    def run_with_config(self, filename, content):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            config = root / 'config' / 'wulfup'
            config.mkdir(parents=True)
            (config / filename).write_text(content)
            env = dict(os.environ,
                       XDG_CONFIG_HOME=str(root / 'config'),
                       XDG_STATE_HOME=str(root / 'state'),
                       NO_COLOR='1')
            env.pop('WULFUP_LOGGED', None)
            updater = Path(__file__).resolve().parents[1] / 'wulfup.ps1'
            return subprocess.run(
                [PWSH, '-NoProfile', '-NonInteractive', '-File', str(updater),
                 '--dry-run', '--no-scoop', '--no-choco', '--no-winget'],
                env=env, capture_output=True, text=True, timeout=120)

    def test_bash_style_config_is_reported(self):
        result = self.run_with_config('config', 'RUN_OTHER_UPDATES="yes"\n')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('reads only config.psd1', result.stdout)
        self.assertIn('Other updates:     no', result.stdout)

    def test_psd1_config_is_loaded(self):
        result = self.run_with_config('config.psd1', "@{ RUN_DOCTOR = 'yes' }\n")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('Loaded config:', result.stdout)
        self.assertNotIn('reads only config.psd1', result.stdout)


if __name__ == '__main__':
    unittest.main()
