#!/usr/bin/env python3
"""OpenStreetMap 도로망/용도지역 → 격자 도시 데이터 (city.json)

실제 지도를 격자에 래스터화한다. 우리 타일러는 4방향 연결만 다루므로
선분을 4-연결(supercover) 로 그린다 — 대각선만 닿는 칸이 생기면 도로가 끊긴다.
"""
import json, math, sys, urllib.request, urllib.parse, argparse
from collections import defaultdict

UA = "eulji-run-citygen/1.0 (local godot experiment)"
MIRRORS = ["https://overpass-api.de/api/interpreter",
           "https://overpass.kumi.systems/api/interpreter"]

ROAD_BASE = "motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street"
ROAD_ALLEY = "|service|pedestrian"   # 일본·구시가의 좁은 골목
# 간선일수록 굵게 (칸 단위 반폭)
RANK = {"motorway": 1, "trunk": 1, "primary": 1, "secondary": 1,
        "tertiary": 0, "unclassified": 0, "residential": 0, "living_street": 0}
ZONE_TAG = {"commercial": "C", "retail": "C", "industrial": "I", "railway": "I",
            "residential": "R", "residential;retail": "R"}
# 건물 태그로 용도 추정 (landuse 만으로는 커버가 너무 성기다)
BLD_ZONE = {"commercial": "C", "retail": "C", "office": "C", "hotel": "C", "supermarket": "C",
            "industrial": "I", "warehouse": "I", "factory": "I",
            "house": "R", "detached": "R", "residential": "R", "apartments": "R",
            "semidetached_house": "R", "terrace": "R", "bungalow": "R", "dormitory": "R"}


import os, time, hashlib

def overpass(q, tag=""):
    """미러 순회 + 재시도 + 원본 캐시 (같은 쿼리는 다시 안 받는다)"""
    os.makedirs(".osmcache", exist_ok=True)
    cf = os.path.join(".osmcache", hashlib.md5(q.encode()).hexdigest() + ".json")
    if os.path.exists(cf):
        print(f"    캐시 사용 {tag}")
        return json.load(open(cf))
    for attempt in range(3):
        for url in MIRRORS:
            try:
                req = urllib.request.Request(url, data=q.encode(),
                                             headers={"User-Agent": UA, "Content-Type": "text/plain"})
                with urllib.request.urlopen(req, timeout=180) as r:
                    d = json.load(r)
                json.dump(d, open(cf, "w"))
                return d
            except Exception as ex:
                print(f"    {url.split('/')[2]} 실패({tag}): {ex}", file=sys.stderr)
        time.sleep(5 * (attempt + 1))
    raise SystemExit(f"Overpass 실패: {tag}")


def line_cells(a, b):
    """4-연결 직선 (대각선 점프 없음)"""
    x0, y0 = a; x1, y1 = b
    dx, dy = abs(x1 - x0), abs(y1 - y0)
    sx = 1 if x1 > x0 else -1
    sy = 1 if y1 > y0 else -1
    err = dx - dy
    out = [(x0, y0)]
    x, y = x0, y0
    while (x, y) != (x1, y1):
        e2 = 2 * err
        if e2 > -dy and e2 < dx:      # 대각선이 될 자리 → 가로 먼저, 세로 나중
            err -= dy; x += sx
            out.append((x, y))
            err += dx; y += sy
        elif e2 > -dy:
            err -= dy; x += sx
        else:
            err += dx; y += sy
        out.append((x, y))
    return out


def poly_hit(poly, px, py):
    inside = False
    n = len(poly)
    for i in range(n):
        x1, y1 = poly[i]; x2, y2 = poly[(i + 1) % n]
        if (y1 > py) != (y2 > py):
            xx = x1 + (py - y1) * (x2 - x1) / (y2 - y1)
            if px < xx:
                inside = not inside
    return inside


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bbox", required=True, help="s,w,n,e")
    ap.add_argument("--cell", type=float, default=11.0, help="칸 한 변 = 실제 몇 m")
    ap.add_argument("--name", default="")
    ap.add_argument("--alley", action="store_true", help="service/pedestrian 골목까지 포함")
    ap.add_argument("--out", default="city.json")
    a = ap.parse_args()
    s, w, n, e = [float(v) for v in a.bbox.split(",")]
    road_re = "^(" + ROAD_BASE + (ROAD_ALLEY if a.alley else "") + ")$"

    print(f"[1/4] OSM 내려받는 중  bbox={s},{w},{n},{e}")
    els = []
    for tag, body in [
        ("도로", f'way["highway"~"{road_re}"]({s},{w},{n},{e});'),
        ("용도지역", f'way["landuse"]({s},{w},{n},{e});'
                     f'way["natural"="water"]({s},{w},{n},{e});'
                     f'way["waterway"="riverbank"]({s},{w},{n},{e});'),
        ("건물", f'way["building"~"^(commercial|retail|office|hotel|supermarket|industrial|'
                 f'warehouse|factory|house|detached|residential|apartments|semidetached_house|'
                 f'terrace|bungalow|dormitory)$"]({s},{w},{n},{e});'),
    ]:
        d = overpass(f'[out:json][timeout:180];({body});out geom;', tag)
        els += d["elements"]
        print(f"    {tag}: {len(d['elements'])}개")

    # 위경도 → 로컬 미터 (중심 기준 등거리 근사). y 는 남쪽이 +  (게임 +Z)
    lat0, lon0 = (s + n) / 2, (w + e) / 2
    mx = 111320.0 * math.cos(math.radians(lat0))
    my = 110540.0
    def to_cell(pt):
        return (int(round((pt["lon"] - lon0) * mx / a.cell)),
                int(round((lat0 - pt["lat"]) * my / a.cell)))

    print(f"[2/4] 래스터화  (1칸 = {a.cell}m)")
    roads, ranks = set(), {}
    zones_poly, water_poly, bld_poly = [], [], []
    for el in els:
        g = el.get("geometry")
        if not g:
            continue
        t = el.get("tags", {})
        if "highway" in t:
            r = RANK.get(t["highway"], 0)
            cs = [to_cell(p) for p in g]
            for i in range(len(cs) - 1):
                for c in line_cells(cs[i], cs[i + 1]):
                    roads.add(c)
                    ranks[c] = max(ranks.get(c, 0), r)
        elif "landuse" in t:
            z = ZONE_TAG.get(t["landuse"])
            if z:
                zones_poly.append((z, [to_cell(p) for p in g]))
        elif "building" in t:
            z = BLD_ZONE.get(t["building"])
            if z is None:
                z = BLD_ZONE.get(t.get("building:use", ""))
            if z is None and t.get("shop"):
                z = "C"
            if z:
                bld_poly.append((z, [to_cell(p) for p in g]))
        else:
            water_poly.append([to_cell(p) for p in g])

    # OSM 은 bbox 에 걸친 way 를 통째로 주므로 요청 범위로 잘라낸다
    cx0 = int(round((w - lon0) * mx / a.cell)); cx1 = int(round((e - lon0) * mx / a.cell))
    cy0 = int(round((lat0 - n) * my / a.cell)); cy1 = int(round((lat0 - s) * my / a.cell))
    def inb(c):
        return cx0 <= c[0] <= cx1 and cy0 <= c[1] <= cy1
    roads = {c for c in roads if inb(c)}
    ranks = {c: v for c, v in ranks.items() if inb(c)}

    xs = [c[0] for c in roads]; ys = [c[1] for c in roads]
    x0, y0 = min(xs), min(ys)
    W = max(xs) - x0 + 1; H = max(ys) - y0 + 1
    roads = {(c[0] - x0, c[1] - y0) for c in roads}
    ranks = {(c[0] - x0, c[1] - y0): v for c, v in ranks.items()}
    zones_poly = [(z, [(p[0] - x0, p[1] - y0) for p in poly]) for z, poly in zones_poly]
    bld_poly = [(z, [(p[0] - x0, p[1] - y0) for p in poly]) for z, poly in bld_poly]
    water_poly = [[(p[0] - x0, p[1] - y0) for p in poly] for poly in water_poly]

    print(f"[3/4] 정리  격자 {W}×{H}, 도로칸 {len(roads)}")
    # 굵은 도로 덩어리 정리: 이웃이 4개면서 대각까지 도로면 잉여 칸
    for _ in range(2):
        drop = set()
        for (x, y) in roads:
            nb = sum(1 for d in ((1,0),(-1,0),(0,1),(0,-1)) if (x+d[0], y+d[1]) in roads)
            dg = sum(1 for d in ((1,1),(1,-1),(-1,1),(-1,-1)) if (x+d[0], y+d[1]) in roads)
            if nb == 4 and dg >= 3 and ranks.get((x, y), 0) == 0:
                drop.add((x, y))
        if not drop:
            break
        # 한 번에 다 지우면 끊길 수 있으니 체크무늬로만
        roads -= {c for c in drop if (c[0] + c[1]) % 2 == 0}

    # 용도지역: 칸마다 폴리곤 판정
    zone = [["." for _ in range(W)] for _ in range(H)]
    for z, poly in zones_poly:
        if len(poly) < 3:
            continue
        pxs = [p[0] for p in poly]; pys = [p[1] for p in poly]
        for yy in range(max(0, min(pys)), min(H, max(pys) + 1)):
            for xx in range(max(0, min(pxs)), min(W, max(pxs) + 1)):
                if poly_hit(poly, xx, yy):
                    zone[yy][xx] = z
    for z, poly in bld_poly:          # 건물은 landuse 보다 구체적이므로 덮어쓴다
        if len(poly) < 3:
            continue
        pxs = [p[0] for p in poly]; pys = [p[1] for p in poly]
        cxm = sum(pxs) // len(pxs); cym = sum(pys) // len(pys)
        if 0 <= cxm < W and 0 <= cym < H:
            zone[cym][cxm] = z
        for yy in range(max(0, min(pys)), min(H, max(pys) + 1)):
            for xx in range(max(0, min(pxs)), min(W, max(pxs) + 1)):
                if poly_hit(poly, xx, yy):
                    zone[yy][xx] = z

    # 태그 없는 칸은 가장 가까운 용도로 확산 (BFS)
    from collections import deque
    dq = deque((x, y) for y in range(H) for x in range(W) if zone[y][x] != ".")
    while dq:
        x, y = dq.popleft()
        for dx, dy in ((1,0),(-1,0),(0,1),(0,-1)):
            nx, ny = x + dx, y + dy
            if 0 <= nx < W and 0 <= ny < H and zone[ny][nx] == ".":
                zone[ny][nx] = zone[y][x]
                dq.append((nx, ny))

    water = [["." for _ in range(W)] for _ in range(H)]
    for poly in water_poly:
        if len(poly) < 3:
            continue
        pxs = [p[0] for p in poly]; pys = [p[1] for p in poly]
        for yy in range(max(0, min(pys)), min(H, max(pys) + 1)):
            for xx in range(max(0, min(pxs)), min(W, max(pxs) + 1)):
                if poly_hit(poly, xx, yy):
                    water[yy][xx] = "W"

    out = {
        "name": a.name, "bbox": [s, w, n, e], "cell_m": a.cell,
        "w": W, "h": H,
        "roads": sorted([[c[0], c[1]] for c in roads]),
        "main": sorted([[c[0], c[1]] for c, v in ranks.items() if v > 0]),
        "zone": ["".join(r) for r in zone],
        "water": ["".join(r) for r in water],
    }
    json.dump(out, open(a.out, "w"))
    zc = defaultdict(int)
    for r in out["zone"]:
        for ch in r:
            zc[ch] += 1
    wc = sum(r.count("W") for r in out["water"])
    print(f"[4/4] 저장 {a.out}")
    print(f"  격자 {W}×{H} · 도로 {len(roads)}칸 (간선 {len(out['main'])}) "
          f"· 용도 R{zc['R']} C{zc['C']} I{zc['I']} · 물 {wc}")


if __name__ == "__main__":
    main()
