"""Derive public street geometry and a fictional example route from an OSM XML export.

Only map geometry and road names enter the output. No contributor metadata,
addresses, business identities, private telemetry, or turn-by-turn guidance.
The route is a deterministic connected-road example, not a navigation result
(turn restrictions, closures, speeds, vehicle constraints are not considered).
"""
import hashlib
import heapq
import json
import math
import sys
from collections import defaultdict
from pathlib import Path
from xml.etree import ElementTree as ET

source, output = map(Path, sys.argv[1:3])
raw = source.read_bytes()
root = ET.fromstring(raw)
nodes = {n.get("id"): (round(float(n.get("lon")), 6), round(float(n.get("lat")), 6))
         for n in root.findall("node")}
ways = {w.get("id"): ([n.get("ref") for n in w.findall("nd")],
                       {t.get("k"): t.get("v") for t in w.findall("tag")})
        for w in root.findall("way")}
bounds = root.find("bounds")
bbox = [[float(bounds.get("minlon")), float(bounds.get("minlat"))],
        [float(bounds.get("maxlon")), float(bounds.get("maxlat"))]]
roads, areas, waterways = [], [], []
graph = defaultdict(list)
road_classes = {"motorway", "motorway_link", "trunk", "trunk_link", "primary", "primary_link",
                "secondary", "secondary_link", "tertiary", "tertiary_link", "residential",
                "unclassified", "living_street", "service", "pedestrian", "cycleway", "footway"}
drive_classes = road_classes - {"pedestrian", "cycleway", "footway", "service"}

def feature(geometry_type, coords, **properties):
    return {"type": "Feature", "geometry": {"type": geometry_type, "coordinates": coords},
            "properties": properties}

def dist(a, b):
    # Approximate local distance is only used to select an illustrative path.
    return math.hypot((a[0]-b[0])*math.cos(math.radians(40))*111_320, (a[1]-b[1])*111_320)

for refs, tags in ways.values():
    if len(refs) < 2 or any(r not in nodes for r in refs):
        continue
    coords = [nodes[r] for r in refs]
    highway = tags.get("highway")
    if highway in road_classes and tags.get("area") != "yes":
        tier = ("major" if highway in {"motorway","trunk","primary","secondary"} else
                "minor" if highway in drive_classes else
                "path" if highway in {"pedestrian","footway","cycleway"} else "service")
        roads.append(feature("LineString", coords, tier=tier, name=tags.get("name", "")))
        if highway in drive_classes and tags.get("access") not in {"private", "no"} and tags.get("motor_vehicle") != "no":
            oneway = tags.get("oneway", "yes" if tags.get("junction") == "roundabout" or highway == "motorway" else "no")
            for a, b in zip(refs, refs[1:]):
                cost = dist(nodes[a], nodes[b])
                if oneway != "-1":
                    graph[a].append((cost,b,tags.get("name","")))
                if oneway not in {"yes","1","true"}:
                    graph[b].append((cost,a,tags.get("name","")))
    if tags.get("waterway") == "river":
        waterways.append(feature("LineString",coords))
    if refs[0] == refs[-1] and len(refs) >= 4:
        kind = ("water" if tags.get("natural") == "water" else
                "park" if tags.get("leisure") in {"park","garden","common","pitch"} or tags.get("landuse") in {"grass","recreation_ground"} else
                "building" if tags.get("building") else None)
        if kind:
            areas.append(feature("Polygon",[coords],kind=kind))

# Closed, complete outer rings of the public river multipolygon; omit
# incomplete/complex rings rather than inventing missing geometry.
for relation in root.findall("relation"):
    tags = {t.get("k"):t.get("v") for t in relation.findall("tag")}
    if tags.get("type") != "multipolygon" or not (tags.get("natural") == "water" or tags.get("waterway") == "riverbank"):
        continue
    segments = [ways[m.get("ref")][0][:] for m in relation.findall("member")
                if m.get("type") == "way" and m.get("role") == "outer" and m.get("ref") in ways]
    while segments:
        ring = segments.pop(0)
        while ring and ring[0] != ring[-1]:
            found = False
            for i, segment in enumerate(segments):
                if ring[-1] == segment[0] or ring[-1] == segment[-1]:
                    if ring[-1] == segment[-1]:
                        segment = segment[::-1]
                    ring += segment[1:]
                    segments.pop(i)
                    found = True
                    break
            if not found:
                break
        if len(ring) >= 4 and ring[0] == ring[-1] and all(n in nodes for n in ring):
            areas.append(feature("Polygon",[[nodes[n] for n in ring]],kind="water"))

def nearest(pt):
    return min(graph, key=lambda k: (dist(nodes[k],pt),k))
start = nearest((-83.0064,39.9669))
end = nearest((-82.9961,39.9604))
queue = [(0,start)]
best = {start:0}
prev = {}
while queue:
    cost,a = heapq.heappop(queue)
    if a == end:
        break
    if cost > best[a]:
        continue
    for length,b,name in graph[a]:
        newcost=cost+length
        if newcost < best.get(b,math.inf):
            best[b]=newcost
            prev[b]=(a,name)
            heapq.heappush(queue,(newcost,b))
assert end in best
path = [end]
names=[]
while path[-1] != start:
    a,name=prev[path[-1]]
    names.append(name)
    path.append(a)
path.reverse()
names.reverse()
route = [nodes[n] for n in path]
cumulative=[0]
for a,b in zip(route,route[1:]):
    cumulative.append(cumulative[-1]+dist(a,b))
# Choose exact road vertices; no interpolated location observation.
sample_indices=sorted({min(range(len(route)),key=lambda j:abs(cumulative[j]-cumulative[-1]*i/7)) for i in range(8)})
assert sample_indices[0]==0 and sample_indices[-1]==len(route)-1 and len(sample_indices)>=5
labels=[]
last_names=set()
for i,name in enumerate(names):
    if not name or name in last_names or len(labels)>=5:
        continue
    same=[j for j,v in enumerate(names) if v==name]
    j=same[len(same)//2]
    a,b=route[j],route[j+1]
    labels.append({"name":name,"position":[(a[0]+b[0])/2,(a[1]+b[1])/2]})
    last_names.add(name)
payload={"bounds":bbox,"sourceSha256":hashlib.sha256(raw).hexdigest(),
         "areas":{"type":"FeatureCollection","features":areas},
         "waterways":{"type":"FeatureCollection","features":waterways},
         "roads":{"type":"FeatureCollection","features":roads},
         "route":route,"sampleIndices":sample_indices,"labels":labels}
output.write_text("// Derived public OpenStreetMap geometry, ODbL 1.0. Fictional test route; not navigation.\nexport const mapData="+json.dumps(payload,ensure_ascii=False,separators=(",",":"))+";\n")
print("Features:",len(roads),len(areas),"route vertices:",len(route),"samples:",len(sample_indices),"approx route length m:",round(cumulative[-1]),"road names:",list(dict.fromkeys(names)))
