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


if __name__ == '__main__':
    unittest.main()
