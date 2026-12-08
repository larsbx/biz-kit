#!/usr/bin/env python3
import importlib.util
from pathlib import Path
import shutil
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("embedding", HERE / "embed_quint_boundary.py")
embedding = importlib.util.module_from_spec(spec)
spec.loader.exec_module(embedding)


class EmbeddingTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        for name in (*embedding.pins.REQUIRED,
                     "formal/link/semantic/source_pins.json", embedding.OUTPUT):
            p = self.root / name
            p.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(embedding.ROOT / name, p)

    def test_exact(self):
        embedding.check(self.root)
        self.assertEqual(embedding.generate(self.root), embedding.generate(self.root))

    def test_source_body_substitution(self):
        p = self.root / embedding.SOURCE
        old = p.read_bytes()
        changed = old.replace(b"appended' = appended + 1,", b"appended' = appended + 2,")
        self.assertNotEqual(old, changed)
        p.write_bytes(changed)
        with self.assertRaisesRegex(ValueError, "source substitution"):
            embedding.check(self.root)

    def test_stale_embedding(self):
        p = self.root / embedding.OUTPUT
        p.write_bytes(p.read_bytes() + b"\n")
        with self.assertRaisesRegex(ValueError, "stale"):
            embedding.check(self.root)

    def test_missing_embedding(self):
        (self.root / embedding.OUTPUT).unlink()
        with self.assertRaisesRegex(ValueError, "missing"):
            embedding.check(self.root)

    def test_symlink_embedding(self):
        p = self.root / embedding.OUTPUT
        target = self.root / "copy"
        p.rename(target)
        p.symlink_to(target)
        with self.assertRaisesRegex(ValueError, "symlink|missing"):
            embedding.check(self.root)


if __name__ == "__main__":
    unittest.main()
