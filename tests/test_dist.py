"""Verify the source snapshot without requiring a game dump, compiler or signing key."""
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tools import dist


class SourceArchiveTest(unittest.TestCase):
    def test_snapshot(self):
        with tempfile.TemporaryDirectory() as tmp:
            with zipfile.ZipFile(dist.export(Path(tmp))) as z:
                self.assertIsNone(z.testzip())
                prefix = dist.NAME + '/'
                names = {n.removeprefix(prefix) for n in z.namelist()}
                self.assertTrue(dist.NOTICES <= names)
                self.assertIn('tools/local_dist.py', names)
                self.assertIn('runtime/touch.cpp', names)
                self.assertIn(b'd08add74f5c68caa75f328545293d3f9f6161497', z.read(prefix + 'THIRD_PARTY_NOTICES'))
                self.assertIn(z.read(prefix + 'LICENSE').strip(), z.read(prefix + 'THIRD_PARTY_NOTICES'))
                self.assertFalse(any(n.startswith(('.git/', 'mhgu-game/', 'generated/', 'extras/forge-v2.0.0/'))
                                     or n.endswith(('.apk', '.exe', '.dll', '.so', '.pass', '.keystore')) for n in names))
                self.assertEqual(z.read(prefix + 'runtime/touch.cpp'),
                                 (dist.ROOT / 'runtime/touch.cpp').read_bytes().replace(b'\r\n', b'\n'))

    def test_refusals(self):
        for name in ('mhgu-game/exefs/main', 'elsewhere/romfs/file.txt', 'generated/main/unit.c', 'bonus/system',
                     'extras/forge-v2.0.0/text.md', 'runtime/weapon_tree_ui.cpp', 'runtime/hunt_overlay.h',
                     'libmhgugame.so', 'app.apk', 'private.keystore', 'extras/fake.png', 'android/libs/extra.jar'):
            with self.subTest(name=name), self.assertRaises(ValueError):
                dist.source(name, b'unreviewed', {})
        with self.assertRaisesRegex(ValueError, 'checksum'):
            dist.source('android/libs/a.jar', b'changed', {'android/libs/a.jar': '0' * 64})
        with patch.object(dist.subprocess, 'check_output', return_value=b''), self.assertRaisesRegex(ValueError, 'missing notices'):
            dist.export(Path('.'))


if __name__ == '__main__':
    unittest.main()
