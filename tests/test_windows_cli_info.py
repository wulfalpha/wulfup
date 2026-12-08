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
                       ProgramData=str(root / 'program-data'),
                       WULFUP_TEST_LIB=str(Path(__file__).resolve().parents[1] / 'wulfup-lib.ps1'),
                       NO_COLOR='1')
            env.pop('WULFUP_LOGGED', None)
            # Exercise the real loader without depending on runner elevation,
            # installed package managers, or the updater's main entry point.
            harness = root / 'load-config.ps1'
            harness.write_text("""$ErrorActionPreference = 'Stop'
. $env:WULFUP_TEST_LIB
$script:RUN_OTHER_UPDATES = 'no'
$script:RUN_DOCTOR = 'no'
Import-WulfupConfig @('RUN_OTHER_UPDATES', 'RUN_DOCTOR')
Write-Output "RUN_OTHER_UPDATES=$script:RUN_OTHER_UPDATES"
Write-Output "RUN_DOCTOR=$script:RUN_DOCTOR"
""")
            return subprocess.run(
                [PWSH, '-NoProfile', '-NonInteractive', '-File', str(harness)],
                env=env, capture_output=True, text=True, timeout=60)

    def test_bash_style_config_is_reported(self):
        result = self.run_with_config('config', 'RUN_OTHER_UPDATES="yes"\n')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('reads only config.psd1', result.stdout)
        self.assertIn('RUN_OTHER_UPDATES=no', result.stdout)

    def test_psd1_config_is_loaded(self):
        result = self.run_with_config('config.psd1', "@{ RUN_DOCTOR = 'yes' }\n")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('Loaded config:', result.stdout)
        self.assertIn('RUN_DOCTOR=yes', result.stdout)
        self.assertNotIn('reads only config.psd1', result.stdout)


@unittest.skipUnless(PWSH and os.name == 'nt', 'needs pwsh on Windows')
class WindowsElevationTest(unittest.TestCase):
    def test_elevated_run_is_rejected(self):
        import ctypes
        if not ctypes.windll.shell32.IsUserAnAdmin():
            self.skipTest('requires an elevated Windows runner')
        with tempfile.TemporaryDirectory() as directory:
            env = dict(os.environ, XDG_STATE_HOME=directory)
            env.pop('WULFUP_LOGGED', None)
            updater = Path(__file__).resolve().parents[1] / 'wulfup.ps1'
            result = subprocess.run(
                [PWSH, '-NoProfile', '-NonInteractive', '-File', str(updater),
                 '--dry-run', '--no-scoop', '--no-choco', '--no-winget'],
                env=env, capture_output=True, text=True, timeout=60)
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn('Do not run wulfup from an elevated shell',
                          result.stdout + result.stderr)


if __name__ == '__main__':
    unittest.main()
