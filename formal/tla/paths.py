#!/usr/bin/env python3
"""Paths through OperationsChat's full state graph that cover every edge.

TLC dumps the state graph of OperationsChat.cfg (`-dump dot,actionlabels`);
this script reads it and, from the initial state, greedily walks to the
nearest edge not yet taken until every edge is taken. Each path is a list of
steps {action, place, state}, where `state` is TLC's state after the step.
The browser replay (apps/task_host/test/browser/chat_model.cjs) clicks
through every path against the real page and compares the page with each
state. The graph is TLC's: a strict digraph, so its edges are the distinct
(state, successor) pairs, each with one of its action labels.

Usage: paths.py JAR OUT        write the paths
       paths.py JAR OUT --check fail unless OUT is what would be written
"""
import json
import re
import subprocess
import sys
import tempfile
from collections import deque
from pathlib import Path

HERE = Path(__file__).resolve().parent
MAX_STEPS = 24  # a path is one page load; keep each short enough to debug

QUOTED = r'"((?:[^"\\]|\\.)*)"'
NODE = re.compile(r'^(-?\d+) \[label=' + QUOTED, re.M)
EDGE = re.compile(r'^(-?\d+) -> (-?\d+) \[label=' + QUOTED, re.M)
ACTION = re.compile(r'^(\w+)(?:\(\\"(\w+)\\"\))?$')


def value(text):
    text = text.strip()
    if text in ("TRUE", "FALSE"):
        return text == "TRUE"
    if text.startswith("{"):
        return sorted(json.loads(f"[{text[1:-1]}]"))
    return json.loads(text)


def state(label):
    lines = label.replace('\\"', '"').split("\\n")
    pairs = (line.lstrip("/\\ ").split(" = ", 1) for line in lines)
    return {k.strip(): value(v) for k, v in pairs}


def graph(jar):
    with tempfile.TemporaryDirectory() as meta:
        subprocess.run(["java", "-cp", jar, "tlc2.TLC", "-workers", "1", "-noGenerateSpecTE",
                        "-metadir", meta, "-dump", "dot,actionlabels", f"{meta}/graph",
                        "-config", "OperationsChat.cfg", "OperationsChat.tla"],
                       cwd=HERE, check=True, capture_output=True)
        dot = Path(meta, "graph.dot").read_text()
    nodes = {n: state(label) for n, label in NODE.findall(dot)}
    edges = sorted({(a, b, label) for a, b, label in EDGE.findall(dot)},
                   key=lambda e: (json.dumps(nodes[e[0]], sort_keys=True), e[2], json.dumps(nodes[e[1]], sort_keys=True)))
    init = next(n for n, s in nodes.items() if s == {"expanded": [], "chatAt": "none", "parent": "tile",
                                                      "slots": [], "snapshot": True, "lost": False})
    return nodes, edges, init


def cover(nodes, edges, init):
    out = {}
    for e in edges:
        out.setdefault(e[0], []).append(e)
    todo, paths = set(edges), []
    while todo:
        path, at = [], init
        while todo and len(path) < MAX_STEPS:
            # Breadth-first to the nearest untaken edge, preferring untaken ones on the way.
            seen, queue, found = {at}, deque([(at, [])]), None
            while queue and found is None:
                node, route = queue.popleft()
                for e in out.get(node, []):
                    if e in todo:
                        found = route + [e]
                        break
                    if e[1] not in seen:
                        seen.add(e[1])
                        queue.append((e[1], route + [e]))
            if found is None or len(path) + len(found) > MAX_STEPS and path:
                break
            for e in found:
                todo.discard(e)
                action, place = ACTION.match(e[2]).groups()
                path.append({"action": action, "place": place, "state": nodes[e[1]]})
            at = found[-1][1]
        paths.append(path)
    return paths


def main(argv):
    jar, out = argv[1], Path(argv[2])
    nodes, edges, init = graph(jar)
    doc = {"model": "formal/tla/OperationsChat.tla", "config": "OperationsChat.cfg",
           "generator": "formal/tla/paths.py", "states": len(nodes), "edges": len(edges),
           "init": nodes[init], "paths": cover(nodes, edges, init)}
    text = json.dumps(doc, indent=1, sort_keys=True) + "\n"
    if "--check" in argv:
        if not out.exists() or out.read_text() != text:
            sys.exit(f"{out} is stale: run formal/tla/paths.py {jar} {out}")
        print(f"ok: {out} covers all {len(edges)} edges in {len(doc['paths'])} paths")
    else:
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(text)
        print(f"wrote {out}: {len(edges)} edges, {len(doc['paths'])} paths")


if __name__ == "__main__":
    main(sys.argv)
