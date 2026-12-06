"""Independent source-byte substitution controls for the embedding gate."""
import importlib.util
import json
from pathlib import Path
import shutil
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("embed_tla", HERE / "embed_tla.py")
embed = importlib.util.module_from_spec(spec)
spec.loader.exec_module(embed)
ROOT = HERE.parents[2]
MANIFEST = Path("formal/link/semantic/source_pins.json")


class EmbeddingTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        for path in [*embed.pins.REQUIRED, MANIFEST, embed.OUTPUT]:
            out = self.root / path
            out.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / path, out)

    def test_exact_and_deterministic(self):
        embed.check(self.root)
        self.assertEqual(embed.generate(self.root), embed.generate(self.root))
        self.assertEqual(embed.generate(self.root), (self.root / embed.OUTPUT).read_bytes())

    def test_each_source_and_config_byte_substitution(self):
        for _, path in embed.INPUTS:
            with self.subTest(path=path):
                target = self.root / path
                old = target.read_bytes()
                target.write_bytes(old + b"\n")
                with self.assertRaisesRegex(ValueError, "source substitution or drift"):
                    embed.check(self.root)
                target.write_bytes(old)

    def test_repin_cannot_silently_reuse_stale_embedding(self):
        for _, path in embed.INPUTS:
            with self.subTest(path=path):
                target = self.root / path
                old = target.read_bytes()
                manifest = self.root / MANIFEST
                old_manifest = manifest.read_bytes()
                target.write_bytes(old + b"\n")
                doc = json.loads(old_manifest)
                doc["git_blob_sha1"][path] = embed.pins.blob(target.read_bytes())
                manifest.write_text(json.dumps(doc))
                with self.assertRaisesRegex(ValueError, "stale or substituted"):
                    embed.check(self.root)
                target.write_bytes(old)
                manifest.write_bytes(old_manifest)

    def test_generated_lean_substitution(self):
        path = self.root / embed.OUTPUT
        path.write_bytes(path.read_bytes().replace(b'part1Tokens', b'otherTokens', 1))
        with self.assertRaisesRegex(ValueError, "stale or substituted"):
            embed.check(self.root)

    def test_missing_and_symlinked_generated_file_refused(self):
        path = self.root / embed.OUTPUT
        other = self.root / "other.lean"
        path.rename(other)
        with self.assertRaisesRegex(ValueError, "missing"):
            embed.check(self.root)
        path.symlink_to(other)
        with self.assertRaisesRegex(ValueError, "symlinked"):
            embed.check(self.root)


if __name__ == "__main__":
    unittest.main(verbosity=2)
