"""Offline controls for verified downloads, table readers and bridges."""

import hashlib
import io
import json
import sqlite3
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

from experiments.economic_simulation import datasets
from experiments.economic_simulation.bridges import (
    budapest_routing,
    german_input_output,
)
from experiments.economic_simulation.scenario import ScenarioError

MAIN = 'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"'
OFFICE = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"


def entry(content=b"a,b\n1,2\n", **overrides):
    file = {
        "name": "table.csv",
        "url": "https://example.invalid/table.csv",
        "bytes": len(content),
        "md5": hashlib.md5(content).hexdigest(),
    }
    return {
        "id": "sample",
        "kind": "dataset",
        "status": "pinned",
        "version": "1",
        "license": "CC-BY-4.0",
        "license_class": "permissive",
        "origin": "synthetic",
        "url": "https://example.invalid",
        "limits": ["Test fixture."],
        "files": [file | overrides],
    }


def serve(content):
    return lambda url: io.BytesIO(content)


def workbook(rows, sheet="Data"):
    """Minimal XLSX; text uses shared strings and None leaves a gap."""
    strings, body = [], ""
    for number, row in enumerate(rows, 1):
        cells = ""
        for index, value in enumerate(row):
            reference = f"{'' if index < 26 else 'A'}{chr(65 + index % 26)}{number}"
            if isinstance(value, str):
                strings.append(value)
                cells += f'<c r="{reference}" t="s"><v>{len(strings) - 1}</v></c>'
            elif value is not None:
                cells += f'<c r="{reference}"><v>{value}</v></c>'
        body += f'<row r="{number}">{cells}</row>'
    parts = {
        "xl/workbook.xml": f'<workbook {MAIN} xmlns:r="{OFFICE}"><sheets>'
        f'<sheet name="{sheet}" r:id="r1"/></sheets></workbook>',
        "xl/_rels/workbook.xml.rels": "<Relationships>"
        '<Relationship Id="r1" Target="worksheets/other.xml"/></Relationships>',
        "xl/sharedStrings.xml": f"<sst {MAIN}>"
        + "".join(f"<si><r><t>{s}</t></r><rPh><t>x</t></rPh></si>" for s in strings)
        + "</sst>",
        "xl/worksheets/other.xml": f"<worksheet {MAIN}><sheetData>{body}"
        "</sheetData></worksheet>",
    }
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as book:
        for name, text in parts.items():
            book.writestr(name, text)
    return buffer.getvalue()


class TemporaryFolder(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def file(self, name, content):
        path = self.folder / name
        path.write_bytes(content)
        return path


class FetchTests(TemporaryFolder):
    def test_verified_download_writes_exact_bytes_and_receipt(self):
        content = b"a,b\n1,2\n"
        receipt = datasets.fetch(entry(content), self.folder, opener=serve(content))
        saved = self.folder / "sample"
        self.assertEqual((saved / "table.csv").read_bytes(), content)
        self.assertEqual(json.loads((saved / "receipt.json").read_text()), receipt)
        self.assertEqual(
            receipt["files"][0]["sha256"], hashlib.sha256(content).hexdigest()
        )
        self.assertTrue(receipt["files"][0]["matched_publisher_checksum"])

    def test_changed_bytes_leave_neither_data_nor_receipt(self):
        original = b"a,b\n1,2\n"
        for changed in (b"a,b\n9,9\n", b"a,b\n", original + b"3,4\n"):
            with self.subTest(changed=changed):
                with self.assertRaises(ScenarioError):
                    datasets.fetch(entry(original), self.folder, opener=serve(changed))
                self.assertEqual(list((self.folder / "sample").iterdir()), [])

    def test_failed_refresh_keeps_the_previous_verified_file(self):
        content = b"a,b\n1,2\n"
        datasets.fetch(entry(content), self.folder, opener=serve(content))
        with self.assertRaises(ScenarioError):
            datasets.fetch(entry(content), self.folder, opener=serve(b"bad"))
        self.assertEqual((self.folder / "sample/table.csv").read_bytes(), content)

    def test_live_source_is_recorded_as_unmatched(self):
        live = entry(bytes=None, md5=None)
        receipt = datasets.fetch(live, self.folder, opener=serve(b"new"))
        self.assertFalse(receipt["files"][0]["matched_publisher_checksum"])

    def test_limits_apply_before_and_during_download(self):
        def refuse(url):
            raise AssertionError("download started")

        with self.assertRaisesRegex(ScenarioError, "raise the"):
            datasets.fetch(entry(b"12345"), self.folder, 4, refuse)
        with self.assertRaisesRegex(ScenarioError, "exceeds"):
            datasets.fetch(entry(bytes=None, md5=None), self.folder, 4, serve(b"12345"))

    def test_framework_is_not_a_download(self):
        with self.assertRaisesRegex(ScenarioError, "framework"):
            datasets.fetch(entry() | {"kind": "framework"}, self.folder)


class ReaderTests(TemporaryFolder):
    def test_csv_and_zip_member_agree(self):
        text = 'name,note\nx,"a, b"\n'.encode("utf-8-sig")
        plain = self.file("t.csv", text)
        with zipfile.ZipFile(self.folder / "t.zip", "w") as archive:
            archive.writestr("in/t.csv", text)
        expected = [["name", "note"], ["x", "a, b"]]
        self.assertEqual(list(datasets.read_rows(plain)), expected)
        self.assertEqual(
            list(datasets.read_rows(self.folder / "t.zip", member="in/t.csv")), expected
        )

    def test_xlsx_keeps_gaps_and_resolves_sheet_by_relationship(self):
        path = self.file("t.xlsx", workbook([["id", None, "n"], [None, 2.5], []]))
        self.assertEqual(
            list(datasets.read_rows(path)), [["id", None, "n"], [None, "2.5"], []]
        )
        with self.assertRaisesRegex(ScenarioError, "Data"):
            list(datasets.read_rows(path, sheet="missing"))

    def test_sqlite_table_must_exist_and_is_not_interpolated(self):
        path = self.folder / "t.sqlite"
        with sqlite3.connect(path) as db:
            db.execute("CREATE TABLE orders (id INTEGER)")
            db.execute("INSERT INTO orders VALUES (7)")
        db.close()
        self.assertEqual(list(datasets.read_rows(path, sheet="orders")), [["id"], [7]])
        with self.assertRaisesRegex(ScenarioError, "orders"):
            list(datasets.read_rows(path, sheet='orders"; DROP TABLE orders; --'))

    def test_oversized_member_and_unknown_format_are_refused(self):
        path = self.file("t.xlsx", workbook([["id"]]))
        with patch.object(datasets, "MAX_MEMBER_BYTES", 10):
            with self.assertRaisesRegex(ScenarioError, "member limit"):
                list(datasets.read_rows(path))
        with self.assertRaisesRegex(ScenarioError, "no reader"):
            list(datasets.read_rows(self.file("t.rds", b"")))

    def test_preview_stops_early(self):
        path = self.file("t.csv", b"1\n2\n3\n")
        self.assertEqual(datasets.preview(path, 2), [["1"], ["2"]])


class BridgeTests(TemporaryFolder):
    def test_routing_offsets_are_metres_around_the_centroid(self):
        header = ["Name", "Town", "Postcode", "Latitude", "Longitude", "Order Quantity"]
        rows = [["p", "B", "1", 47.0, 19.0, 1], ["q", "B", "1", 47.01, 19.0, 2]]
        path = self.file("b.xlsx", workbook([header, *rows]))
        first, second = budapest_routing(path)["stops"]
        self.assertEqual((first["x"], second["x"]), (0, 0))
        # One hundredth of a degree of latitude is about 1,112 metres.
        self.assertAlmostEqual(second["y"] - first["y"], 1112, delta=1)
        self.assertEqual(second["demand"], 2)

    def test_matrix_keeps_sectors_apart_from_institutions(self):
        codes = [f"S{i}" for i in range(1, 26)]
        header = [None, None, "Version", None, *codes, "HH", "STOCK", "TOTAL"]
        sectors = [
            [None, f"N{i}", "name", code, *[1] * 25, 5, -2, 28]
            for i, code in enumerate(codes)
        ]
        other = [[None, None, None, "STOCK", *[9] * 28]]
        path = self.file(
            "s.xlsx", workbook([["title"], ["note"], header, *sectors, *other])
        )
        result = german_input_output(path, {"N0": -0.5})
        self.assertEqual(len(result["sectors"]), 25)
        self.assertEqual(result["flows"][0], [1.0] * 25)
        self.assertEqual(result["final_demand"], [3.0] * 25)


if __name__ == "__main__":
    unittest.main()
