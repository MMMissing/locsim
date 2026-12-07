#!/usr/bin/env python3
"""Writes ChinaOutline.swift: mainland China, and the land of the places around it, as simplified outlines.

  tools/china-outline.py ne_10m_admin_0_countries.geojson > Packages/LocSimCore/Sources/LocSimCore/ChinaOutline.swift

Source: Natural Earth 1:10m Admin 0 – Countries (public domain), naturalearthdata.com, also at
github.com/nvkelso/natural-earth-vector (geojson/ne_10m_admin_0_countries.geojson).
Map apps in mainland China show positions offset (GCJ-02); Hong Kong, Macau, Taiwan and the neighboring
countries are not. Natural Earth draws coasts coarsely, so the app also counts the sea close to the mainland
outline; the outlines of the others keep that margin off their land.
"""
import json, math, sys

TOLERANCE = 0.004      # degrees, about 400 m: the mainland outline may be that far off the border
OTHERS_TOLERANCE = 0.008
MIN_AREA = 0.0004      # square degrees, about 4 km²: smaller islands are left out
SCALE = 10_000         # stored as integers of 1/10,000 degree, about 11 m
# The land of others counts only near the mainland: cut to China's extent and a margin.
BOX = (17.9, 53.8, 73.3, 135.3)  # min lat, max lat, min lon, max lon
# Not offset, and next to the mainland or close to its coast.
OTHERS = {"HKG", "MAC", "TWN", "PRK", "RUS", "MNG", "KAZ", "KGZ", "TJK", "AFG", "PAK", "KAS", "IND", "NPL",
          "BTN", "MMR", "LAO", "VNM"}


def area(ring):
    return abs(sum(x0 * y1 - x1 * y0 for (x0, y0), (x1, y1) in zip(ring, ring[1:] + ring[:1]))) / 2


def simplify(points, tolerance):
    """Douglas-Peucker on an open polyline; the first and last point stay."""
    if len(points) < 3:
        return points
    (x0, y0), (x1, y1) = points[0], points[-1]
    dx, dy = x1 - x0, y1 - y0
    length = math.hypot(dx, dy)
    best, index = 0.0, 0
    for i in range(1, len(points) - 1):
        x, y = points[i]
        d = abs(dy * (x - x0) - dx * (y - y0)) / length if length else math.hypot(x - x0, y - y0)
        if d > best:
            best, index = d, i
    if best <= tolerance:
        return [points[0], points[-1]]
    return simplify(points[:index + 1], tolerance)[:-1] + simplify(points[index:], tolerance)


def clip(ring, box):
    """Sutherland-Hodgman against the region; points are (lon, lat)."""
    min_lat, max_lat, min_lon, max_lon = box
    edges = [
        (lambda p: p[0] >= min_lon, lambda a, b: cut_lon(a, b, min_lon)),
        (lambda p: p[0] <= max_lon, lambda a, b: cut_lon(a, b, max_lon)),
        (lambda p: p[1] >= min_lat, lambda a, b: cut_lat(a, b, min_lat)),
        (lambda p: p[1] <= max_lat, lambda a, b: cut_lat(a, b, max_lat)),
    ]
    for inside, cut in edges:
        if not ring:
            break
        out = []
        prev = ring[-1]
        for cur in ring:
            if inside(cur):
                if not inside(prev):
                    out.append(cut(prev, cur))
                out.append(cur)
            elif inside(prev):
                out.append(cut(prev, cur))
            prev = cur
        ring = out
    return ring


def cut_lon(a, b, lon):
    t = (lon - a[0]) / (b[0] - a[0])
    return (lon, a[1] + t * (b[1] - a[1]))


def cut_lat(a, b, lat):
    t = (lat - a[1]) / (b[1] - a[1])
    return (a[0] + t * (b[0] - a[0]), lat)


def rings(feature, tolerance=TOLERANCE, box=None):
    geometry = feature["geometry"]
    polygons = geometry["coordinates"] if geometry["type"] == "MultiPolygon" else [geometry["coordinates"]]
    out = []
    for polygon in polygons:
        outer = polygon[0]
        if area(outer) < MIN_AREA:
            continue
        for ring in polygon:
            ring = [tuple(p) for p in ring]
            if ring[0] == ring[-1]:
                ring = ring[:-1]
            if box:
                ring = clip(ring, box)
                if len(ring) < 3 or area(ring) < MIN_AREA:
                    continue
            # Split at the point farthest from the first, so the ends of both halves stay fixed.
            far = max(range(len(ring)), key=lambda i: math.hypot(ring[i][0] - ring[0][0], ring[i][1] - ring[0][1]))
            half1 = simplify(ring[:far + 1], tolerance)
            half2 = simplify(ring[far:] + ring[:1], tolerance)
            simple = half1[:-1] + half2[:-1]
            if len(simple) >= 3:
                out.append(simple)
    return out


def encode(ring):
    # Latitude first, as the coordinates in LocSim are; one ring per line.
    return " ".join(f"{round(lat * SCALE)},{round(lon * SCALE)}" for lon, lat in ring)


def overlaps(feature, box):
    min_lat, max_lat, min_lon, max_lon = box
    geometry = feature["geometry"]
    polygons = geometry["coordinates"] if geometry["type"] == "MultiPolygon" else [geometry["coordinates"]]
    return any(min_lon <= lon <= max_lon and min_lat <= lat <= max_lat
               for polygon in polygons for lon, lat in polygon[0])


def main():
    data = json.load(open(sys.argv[1], encoding="utf-8"))
    mainland, others, names = [], [], []
    for feature in data["features"]:
        code = feature["properties"].get("ADM0_A3")
        if code == "CHN":
            mainland = rings(feature)
        elif code in OTHERS and overlaps(feature, BOX):
            found = rings(feature, OTHERS_TOLERANCE, BOX)
            if found:
                others += found
                names.append(code)
    assert mainland and set(names) == OTHERS, set(names) ^ OTHERS
    print("// Generated by tools/china-outline.py from Natural Earth 1:10m Admin 0 – Countries (public domain).")
    print("// Rings of latitude,longitude in 1/10,000 degree, one per line. Do not edit by hand.")
    print()
    print("extension ChinaOffset {")
    print(f"    // Mainland China: {len(mainland)} rings, {sum(len(r) for r in mainland)} points")
    print('    static let mainlandOutline = """')
    for ring in mainland:
        print(f"        {encode(ring)}")
    print('        """')
    print(f"    // Hong Kong, Macau, Taiwan and the land around: {len(others)} rings, {sum(len(r) for r in others)} points")
    print(f"    // ({', '.join(sorted(names))})")
    print('    static let othersOutline = """')
    for ring in others:
        print(f"        {encode(ring)}")
    print('        """')
    print("}")


main()
