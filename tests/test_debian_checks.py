"""Exercise Debian checks with package fixtures; never run package operations."""
import os
from pathlib import Path
import re
import subprocess
import unittest

SCRIPT = (Path(__file__).resolve().parents[1] / 'wulfup').read_text()
BASH = os.environ.get('TEST_BASH', '/bin/bash')


class DebianChecksTests(unittest.TestCase):
    def run_check(self, name, packages, kernel='6.18.65+rpt-rpi-2712'):
        function = re.search(r'^' + name + r'\(\) \{\n.*?^\}', SCRIPT, re.M | re.S).group()
        body = '''set -euo pipefail
step() { :; }
info() { echo "$*"; }
warn() { echo "WARN: $*"; }
success() { echo "$*"; }
sudo() { :; }
run_sudo() { echo REPAIR; }
mountpoint() { return 1; }
uname() { echo "$KERNEL"; }
dpkg-query() { printf '%s\\n' "$PACKAGES"; }
dpkg() {
    if [[ "$1" == --compare-versions ]]; then
        [[ "$2" != "$4" && "$2" == "$NEWER" ]]
    else
        return 99
    fi
}
CHECK_KERNEL=yes
'''
        return subprocess.run([BASH, '-c', body + function + '\n' + name],
                              env=dict(os.environ, PACKAGES=packages, KERNEL=kernel,
                                       NEWER='6.18.66+rpt-rpi-2712'),
                              capture_output=True, text=True, timeout=5)

    def test_residual_configs_are_healthy(self):
        result = self.run_check('check_dpkg_database', 'rc  linux-image-old\nii  linux-image-current\nh i held')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn('REPAIR', result.stdout)
        self.assertNotIn('WARN:', result.stdout)

    def test_incomplete_states_and_error_flag(self):
        for state in ('iU ', 'iF ', 'iH ', 'iW ', 'it ', 'iiR', 'hU '):
            with self.subTest(state=state):
                result = self.run_check('check_dpkg_database', state + ' broken')
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn('REPAIR', result.stdout)

    def test_kernel_flavours_and_versions(self):
        for release, warning in [('6.18.65', False), ('6.18.66', True), ('6.18.60', False)]:
            with self.subTest(release=release):
                packages = ('ii  linux-image-6.18.99+rpt-rpi-v8\n'
                            'rc  linux-image-6.18.98+rpt-rpi-2712\n'
                            'ii  linux-image-' + release + '+rpt-rpi-2712:arm64')
                result = self.run_check('check_kernel_updates_debian', packages)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual('WARN:' in result.stdout, warning)
                self.assertIn('Latest installed: ' + release + '+rpt-rpi-2712', result.stdout)

    def test_no_matching_flavour(self):
        result = self.run_check('check_kernel_updates_debian', 'ii  linux-image-6.18.99+rpt-rpi-v8')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn('WARN:', result.stdout)
        self.assertNotIn('Latest installed:', result.stdout)

    def test_ubuntu_abi_is_part_of_version_not_flavour(self):
        result = self.run_check('check_kernel_updates_debian',
                                'ii  linux-image-6.8.0-52-generic\nii  linux-image-6.8.0-99-aws',
                                kernel='6.8.0-52-generic')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Latest installed: 6.8.0-52-generic', result.stdout)
        self.assertNotIn('WARN:', result.stdout)
