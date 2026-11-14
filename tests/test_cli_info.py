"""Information flags must work before updater initialization."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class InformationFlagsTest(unittest.TestCase):
    def test_information_flags_are_independent_of_runtime_setup(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            updater = root / 'wulfup'
            shutil.copyfile(Path(__file__).resolve().parents[1] / 'wulfup', updater)
            commands = root / 'bin'
            commands.mkdir()
            (commands / 'cat').symlink_to(shutil.which('cat'))
            config = root / 'config' / 'wulfup'
            config.mkdir(parents=True)
            (config / 'config').write_text('echo CONFIG_LOADED >&2\nexit 99\n')
            env = dict(os.environ, PATH=str(commands), HOME=str(root),
                       XDG_CONFIG_HOME=str(root / 'config'),
                       XDG_STATE_HOME=str(root / 'state'))
            env.pop('WULFUP_LOGGED', None)
            # No library, script, sudo, uname, or package managers are available.
            for flag in ('--help', '-h', '--version', '-v'):
                with self.subTest(flag=flag):
                    result = subprocess.run(['/bin/bash', str(updater), flag],
                                            env=env, capture_output=True, text=True,
                                            timeout=5)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(result.stderr, '')
                    self.assertNotIn('\x1b', result.stdout)
                    self.assertNotIn('CONFIG_LOADED', result.stdout)
                    if flag in ('--help', '-h'):
                        self.assertIn('wulfup [OPTIONS]', result.stdout)
                        self.assertIn('--pkg-manager <name>', result.stdout)
                    else:
                        self.assertRegex(result.stdout, r'^wulfup version \d+\.\d+\.\d+\n$')
                    self.assertFalse((root / 'state').exists())


if __name__ == '__main__':
    unittest.main()
