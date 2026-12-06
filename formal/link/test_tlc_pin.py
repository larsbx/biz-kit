"""Cold/warm cache and substitution controls for pinned TLC acquisition."""
import hashlib
import io
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import link


class TlcPinTests(unittest.TestCase):
    def test_acquisition_and_refusal(self):
        good = b"fixture: authenticated bytes"
        bad = b"fixture: substituted bytes"
        digest = hashlib.sha256(good).hexdigest()
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            expected = home / ".cache/tla" / f"tla2tools-vFixture-{digest}.jar"
            with patch.object(link.Path, "home", return_value=home), \
                 patch.object(link, "TLA", {"version": "vFixture", "sha256": digest}), \
                 patch.object(link.urllib.request, "urlopen") as download:
                download.return_value = io.BytesIO(bad)
                with self.assertRaisesRegex(SystemExit, "checksum mismatch"):
                    link.jar()
                self.assertFalse(expected.exists())
                self.assertEqual(list(expected.parent.iterdir()), [])
                download.return_value = io.BytesIO(good)
                self.assertEqual(link.jar(), expected)
                self.assertEqual(expected.read_bytes(), good)
                self.assertEqual(download.call_count, 2)
                self.assertEqual(link.jar(), expected)
                self.assertEqual(download.call_count, 2)
                expected.write_bytes(bad)
                download.return_value = io.BytesIO(bad)
                with self.assertRaisesRegex(SystemExit, "checksum mismatch"):
                    link.jar()
                self.assertEqual(expected.read_bytes(), bad)
                download.return_value = io.BytesIO(good)
                self.assertEqual(link.jar(), expected)
                self.assertEqual(expected.read_bytes(), good)
                self.assertEqual(list(expected.parent.iterdir()), [expected])


if __name__ == "__main__":
    unittest.main()
