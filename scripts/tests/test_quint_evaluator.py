"""scripts/quint-evaluator.sh: Quint's Rust evaluator from its release download, whole or not at all."""
import io
import os
import re
import shutil
import subprocess
import tarfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory

SCRIPT = Path(__file__).resolve().parents[1] / "quint-evaluator.sh"
VERSION = "v0.6.0"
URL = re.compile(rf"https://github\.com/informalsystems/quint/releases/download/evaluator/{VERSION}/"
                 r"quint_evaluator-[\w-]+\.tar\.gz")
EVALUATOR = b"#!/bin/sh\n# " + os.urandom(48 * 1024).hex().encode() + b"\n"


def tarball():
    """The release asset: a gzipped tar of one executable, quint_evaluator."""
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode="w:gz") as tar:
        info = tarfile.TarInfo("quint_evaluator")
        info.size, info.mode = len(EVALUATOR), 0o755
        tar.addfile(info, io.BytesIO(EVALUATOR))
    return out.getvalue()


ASSET = tarball()
# A stub curl: logs its arguments, writes the first STUB_BYTES of the asset to its -o file, or to stdout
# without one, and exits STUB_STATUS.
STUB = """#!/usr/bin/env bash
printf '%s\\n' "$*" >>"$STUB_LOG"
out=/dev/stdout
while (($#)); do [[ $1 == -o ]] && out=$2; shift; done
head -c "$STUB_BYTES" "$STUB_ASSET" >"$out"
exit "$STUB_STATUS"
"""
# A curl that fetches the release URL from a local server instead, through the real curl.
LOCAL = """#!/usr/bin/env bash
printf '%s\\n' "$*" >>"$STUB_LOG"
exec {curl} --noproxy '*' "${{@/https:\\/\\/github.com\\/*/$STUB_URL}}"
"""
# A tar that extracts through the real one, then hard-links the evaluator it wrote to $STUB_KEEP.
TAR = """#!/usr/bin/env bash
{tar} "$@" || exit
while (($#)); do [[ $1 == -C ]] && dir=$2; shift; done
ln "$dir/quint_evaluator" "$STUB_KEEP"
"""


class Server(BaseHTTPRequestHandler):
    """Answers each request with the next of `steps`, then with the asset: a status curl does not retry
    by default (618), or a transfer cut short of its Content-Length."""
    steps, requests = [], []

    def do_GET(self):
        self.requests.append(self.path)
        step = self.steps.pop(0) if self.steps else "asset"
        status, body = (200, ASSET) if step in ("asset", "cut") else (step, b"error")
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body[:len(body) // 2] if step == "cut" else body)

    def log_message(self, *args):
        pass


class QuintEvaluatorTest(unittest.TestCase):
    def setUp(self):
        self.tmp = TemporaryDirectory()
        tmp = Path(self.tmp.name)
        self.home, self.log, self.bin = tmp / "quint-home", tmp / "curl.log", tmp / "bin"
        self.dest = self.home / f"rust-evaluator-{VERSION}"
        cli = tmp / "node_modules/@informalsystems/quint/dist/src/cli.js"
        (cli.parent / "rust").mkdir(parents=True)
        cli.write_text("")
        (cli.parent / "rust/binaryManager.js").write_text(f"exports.QUINT_EVALUATOR_VERSION = '{VERSION}';\n")
        self.quint = tmp / "node_modules/.bin/quint"
        self.quint.parent.mkdir()
        self.quint.symlink_to(cli)
        (tmp / "asset.tar.gz").write_bytes(ASSET)
        self.bin.mkdir()
        self.env = {**os.environ, "PATH": f"{self.bin}:{os.environ['PATH']}", "QUINT_HOME": str(self.home),
                    "STUB_LOG": str(self.log), "STUB_ASSET": str(tmp / "asset.tar.gz"),
                    "STUB_BYTES": str(len(ASSET)), "STUB_STATUS": "0"}
        self.stub("curl", STUB)

    def tearDown(self):
        self.tmp.cleanup()

    def stub(self, tool, text):
        (self.bin / tool).write_text(text)
        (self.bin / tool).chmod(0o755)

    def install(self, **env):
        return subprocess.run(["bash", str(SCRIPT), str(self.quint)], capture_output=True, text=True,
                              env={**self.env, **env})

    def calls(self):
        return self.log.read_text().splitlines() if self.log.exists() else []

    def test_the_release_asset_is_downloaded_to_a_file_with_every_error_retried(self):
        """A retried transfer into a pipe would append to what tar already read; into a file it starts over.
        The file is in a directory of its own in QUINT_HOME, so the evaluator's move into place is a rename."""
        result = self.install()
        self.assertEqual((0, f"Quint evaluator {VERSION} installed at {self.dest}\n"),
                         (result.returncode, result.stdout), result.stderr)
        [call] = self.calls()
        args = call.split()
        self.assertEqual(["-fsSL", "--retry", "3", "--retry-all-errors", "-o"], args[:5])
        self.assertEqual(self.home, Path(args[5]).parent.parent)
        self.assertRegex(args[-1], URL)
        self.assertEqual((EVALUATOR, True), ((self.dest / "quint_evaluator").read_bytes(),
                                             os.access(self.dest / "quint_evaluator", os.X_OK)))
        self.assertEqual([self.dest], list(self.home.iterdir()))

    def test_the_evaluator_tar_wrote_is_renamed_into_place(self):
        """Not copied: Quint never finds an evaluator written part way, nor keeps one a killed run left."""
        extracted = Path(self.tmp.name) / "extracted"
        self.stub("tar", TAR.format(tar=shutil.which("tar")))
        result = self.install(STUB_KEEP=str(extracted))
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertTrue((self.dest / "quint_evaluator").samefile(extracted))

    def test_an_installed_evaluator_is_kept(self):
        self.dest.mkdir(parents=True)
        (self.dest / "quint_evaluator").write_bytes(b"installed")
        (self.dest / "quint_evaluator").chmod(0o755)
        result = self.install()
        self.assertEqual((0, ""), (result.returncode, result.stdout))
        self.assertEqual(([], b"installed"), (self.calls(), (self.dest / "quint_evaluator").read_bytes()))

    def test_a_quint_without_an_evaluator_version_fails(self):
        (self.quint.resolve().parent / "rust/binaryManager.js").write_text("exports.OTHER = 'v0.6.0';\n")
        result = self.install()
        self.assertEqual(1, result.returncode)
        self.assertIn("no evaluator version in", result.stderr)
        self.assertEqual([], self.calls())

    def test_a_failed_or_cut_download_leaves_no_evaluator(self):
        """curl failing (an HTTP error curl does not retry) or a truncated asset: the script fails, and
        Quint, which runs any file at the evaluator's path, finds none."""
        for status in ("22", "0"):
            with self.subTest(status=status):
                shutil.rmtree(self.home, ignore_errors=True)
                result = self.install(STUB_STATUS=status, STUB_BYTES=str(len(ASSET) // 2))
                self.assertNotEqual(0, result.returncode)
                self.assertEqual([], [p for p in self.home.rglob("*") if p.is_file()])
                self.assertEqual((0, EVALUATOR), (self.install().returncode,
                                                  (self.dest / "quint_evaluator").read_bytes()), "a later run installs it")

    def test_curl_retries_a_status_it_would_not_and_a_cut_transfer_and_extracts_the_asset_whole(self):
        """Through the real curl, from a local server: a 618, as a release download once answered, or a
        transfer cut short, then the asset."""
        server = HTTPServer(("127.0.0.1", 0), Server)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        self.stub("curl", LOCAL.format(curl=shutil.which("curl")))
        for first in (618, "cut"):
            with self.subTest(first=first):
                shutil.rmtree(self.home, ignore_errors=True)
                Server.steps, Server.requests = [first], []
                result = self.install(STUB_URL=f"http://127.0.0.1:{server.server_port}/asset.tar.gz")
                self.assertEqual(0, result.returncode, result.stderr)
                self.assertEqual((2, EVALUATOR), (len(Server.requests), (self.dest / "quint_evaluator").read_bytes()))


if __name__ == "__main__":
    unittest.main()
