"""Checksummed downloads and bounded, extraction-free table readers (stdlib only).

Downloaded bytes are untrusted data. Nothing here extracts an archive to disk or
executes its contents.
"""

import csv
import hashlib
import io
import json
import posixpath
import re
import sqlite3
import urllib.request
import xml.etree.ElementTree as ElementTree
import zipfile
from contextlib import closing
from datetime import datetime, timezone
from itertools import islice
from pathlib import Path
from .scenario import ScenarioError

MAX_MEMBER_BYTES = 200_000_000
_CHUNK = 1 << 20
_MAIN = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
_REL = "{http://schemas.openxmlformats.org/officeDocument/2006/relationships}id"


def _open(url):
    request = urllib.request.Request(url, headers={"User-Agent": "dataset-fetch"})
    return urllib.request.urlopen(request, timeout=60)


def _download(file, target, limit, opener):
    """Stream to a partial file; publish the final name only after verification."""
    partial = target.with_name(target.name + ".partial")
    md5, sha256, size = hashlib.md5(usedforsecurity=False), hashlib.sha256(), 0
    try:
        with opener(file["url"]) as response, open(partial, "wb") as output:
            while chunk := response.read(_CHUNK):
                size += len(chunk)
                if size > limit:
                    raise ScenarioError(f"{file['name']}: exceeds {limit} byte limit")
                md5.update(chunk)
                sha256.update(chunk)
                output.write(chunk)
        for field, actual in (("bytes", size), ("md5", md5.hexdigest())):
            if file[field] is not None and file[field] != actual:
                raise ScenarioError(f"{file['name']}: {field} differs from the catalog")
        partial.replace(target)
    finally:
        partial.unlink(missing_ok=True)
    return {
        "name": file["name"],
        "url": file["url"],
        "bytes": size,
        "sha256": sha256.hexdigest(),
        "matched_publisher_checksum": file["md5"] is not None,
    }


def fetch(entry, destination, max_bytes=100_000_000, opener=_open):
    """Download one catalog dataset and write a receipt naming the exact bytes.

    Pinned files must match the publisher checksum. A live source has none, so its
    receipt hash and retrieval time are the only identity of that revision.
    """
    if entry["kind"] != "dataset":
        raise ScenarioError(f"{entry['id']} is a framework; install its extra instead")
    declared = sum(file["bytes"] or 0 for file in entry["files"])
    if declared > max_bytes:
        raise ScenarioError(
            f"{entry['id']} is {declared} bytes; raise the {max_bytes} byte limit"
        )
    folder = Path(destination) / entry["id"]
    folder.mkdir(parents=True, exist_ok=True)
    files, remaining = [], max_bytes
    for file in entry["files"]:
        files.append(_download(file, folder / file["name"], remaining, opener))
        remaining -= files[-1]["bytes"]
    receipt = {
        "schema_version": "economic-dataset-receipt-v1",
        "dataset": entry["id"],
        "status": entry["status"],
        "version": entry["version"],
        "license": entry["license"],
        "license_class": entry["license_class"],
        "origin": entry["origin"],
        "source": entry["url"],
        "retrieved_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "files": files,
        "limits": entry["limits"],
    }
    (folder / "receipt.json").write_text(
        json.dumps(receipt, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    return receipt


def _member(archive, name):
    if archive.getinfo(name).file_size > MAX_MEMBER_BYTES:
        raise ScenarioError(f"{name}: exceeds {MAX_MEMBER_BYTES} byte member limit")
    return archive.read(name)


def _text(element):
    # Phonetic guides (rPh) repeat the cell text and are not part of its value.
    runs = [element, *element.findall(f"{_MAIN}r")]
    return "".join(run.findtext(f"{_MAIN}t") or "" for run in runs)


def _column(reference):
    index = 0
    for letter in re.match(r"[A-Z]+", reference).group():
        index = index * 26 + ord(letter) - 64
    return index - 1


def _xlsx(source, sheet):
    with zipfile.ZipFile(source) as book:
        parts = set(book.namelist())

        def parse(name):
            return ElementTree.fromstring(_member(book, name))

        strings = (
            [_text(item) for item in parse("xl/sharedStrings.xml")]
            if "xl/sharedStrings.xml" in parts
            else []
        )
        targets = {
            r.get("Id"): r.get("Target") for r in parse("xl/_rels/workbook.xml.rels")
        }
        sheets = {
            s.get("name"): targets[s.get(_REL)]
            for s in parse("xl/workbook.xml").iter(f"{_MAIN}sheet")
        }
        name = next(iter(sheets)) if sheet is None else sheet
        if name not in sheets:
            raise ScenarioError(f"unknown sheet {name}; found {sorted(sheets)}")
        root = parse(posixpath.normpath(posixpath.join("/xl", sheets[name]))[1:])
    for row in root.iter(f"{_MAIN}row"):
        cells = {}
        for cell in row.iter(f"{_MAIN}c"):
            value, kind = cell.findtext(f"{_MAIN}v"), cell.get("t")
            if kind == "inlineStr":
                value = _text(cell.find(f"{_MAIN}is"))
            elif kind == "s" and value is not None:
                value = strings[int(value)]
            if value is not None:
                cells[_column(cell.get("r"))] = value
        yield [cells.get(i) for i in range(max(cells, default=-1) + 1)]


def _sqlite(path, table):
    with closing(sqlite3.connect(f"{path.resolve().as_uri()}?mode=ro", uri=True)) as db:
        names = [
            n
            for (n,) in db.execute("SELECT name FROM sqlite_master WHERE type='table'")
        ]
        if table not in names:
            raise ScenarioError(f"choose a table; found {sorted(names)}")
        cursor = db.execute('SELECT * FROM "{}"'.format(table.replace('"', '""')))
        yield [column[0] for column in cursor.description]
        yield from map(list, cursor)


def _csv(stream, delimiter):
    with io.TextIOWrapper(stream, encoding="utf-8-sig", newline="") as text:
        yield from csv.reader(text, delimiter=delimiter)


def read_rows(path, member=None, sheet=None, delimiter=","):
    """Yield rows, header included, from CSV, XLSX, SQLite or a ZIP member.

    Text values stay text: units, missing markers and numeric types belong to the
    dataset's own documentation, so no conversion is guessed. ``sheet`` names an
    XLSX sheet or a SQLite table.
    """
    path = Path(path)
    suffix = Path(member or path).suffix.lower()
    if member is not None:
        with zipfile.ZipFile(path) as archive:
            if member not in archive.namelist():
                raise ScenarioError(f"unknown member; found {archive.namelist()[:50]}")
            if suffix == ".csv":
                yield from _csv(archive.open(member), delimiter)
                return
            source = io.BytesIO(_member(archive, member))
    else:
        source = path
    if suffix == ".xlsx":
        yield from _xlsx(source, sheet)
    elif suffix == ".csv":
        yield from _csv(open(source, "rb"), delimiter)
    elif suffix in (".sqlite", ".db") and member is None:
        yield from _sqlite(source, sheet)
    else:
        raise ScenarioError(f"no reader for {suffix or 'this file'}")


def preview(path, limit=20, **options):
    return list(islice(read_rows(path, **options), limit))
