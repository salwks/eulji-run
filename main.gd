extends Node3D
## 도로망 시뮬레이터
##  · 타일 연결점/레벨은 roadconn.gd (roadscan.gd 자동 검출) 에서 읽는다
##  · 격자 도로망 자동 생성
##  · 마우스로 도로 칸 추가/제거 → 즉시 재타일링 (연결점 기준 정확 배치)

const TILE := 4.0
const LVSTEP := 0.25           # 지형 한 단(모델 단위) — tile-high 높이와 동일
const LVH := LVSTEP * TILE     # 한 단의 월드 높이

const N := 0
const E := 1
const S := 2
const W := 3



const V_CURVE := ["road-curve", "road-curve-pavement"]

const RB_MAX := 6        # 로터리 최대 개수
const CURVE_MAX := 8     # 2×2 큰 커브 최대 개수 (나머지 모서리는 1칸 벤드)
const CVT_MAX := 6       # 2×2 큰 커브 교차로 최대 개수
const SIDE_MAX := 10      # side 구간 개수
const SIDE_RUN := 4      # 한 구간 길이 (entry + side… + exit)

# 역할별 변형 (같은 연결점 → 무작위로 다양하게)
const V_STRAIGHT := ["road-straight"]   # side는 단독 사용 금지 → 여기 넣지 않음
const V_BEND := ["road-bend", "road-bend-sidewalk", "road-bend-square"]
const V_T := ["road-intersection", "road-intersection-line", "road-intersection-path"]
const V_CROSS := ["road-crossroad", "road-crossroad-line", "road-crossroad-path"]
const V_END := ["road-end", "road-end-round"]

var _road := {}                # Vector2i -> true
var _tiles_root: Node3D
var _cam: Camera3D
var _specs := {}
var _painting := 0             # 1=추가, -1=제거
var _used := {}                # 타일 사용 개수(디버그)
var _bmin := Vector2i.ZERO     # 도로망 경계상자
var _bmax := Vector2i.ZERO
var _turn := {}                # 변형 순환 카운터
var _side_ax := {}             # side 계열 칸 -> 진행축
var _tile_at := {}             # 칸 -> 배치된 타일명 (규칙 검증용)
var _tile_rot := {}            # 칸 -> 배치 회전 (규칙 검증용)
var _joint := {}               # 연결점 위치 -> [[타일명, 레벨], ...]
var _lv := {}                  # 칸 -> 지형 레벨 (0/1/2)
var _ramp := {}                # 램프 칸 -> 올라가는 방향
var _over := {}                # 고가도로가 덮은 칸
var _overpass := false         # O키로 토글
var _bld_root: Node3D          # 건물 루트
var _terr_root: Node3D         # 지반(tile-high) 루트
var _dot_root: Node3D          # 연결점 루트 (B키로 토글)
var _minfo := {}               # "kit/name" -> 모델 실측 정보 캐시
var _zmodels := {}             # 용도지역 -> 배치 가능한 모델 목록
var _bstat := {}               # 건물 통계
var _prop_root: Node3D         # 소품 루트 (P키로 토글)
var _tile_lv := {}             # 칸 -> 배치된 지형 레벨
var _barriers := {}            # 존재하는 가드레일 이름
var _placed := []              # 배치된 건물 [kit, 이름, 중심, 정면, 레벨, 용도, 부지]
var _pstat := {}               # 소품 통계
var _car_root: Node3D          # 차량 루트 (V키로 토글)
var _cstat := {}               # 차량 통계
var _occ := {}                 # 건물·나무가 차지한 칸 (게임에서 충돌로 씀)
var _game: Node3D              # 게임 레이어 (G키)
var _help: Label
var _start_btn: Button
var _ground: MeshInstance3D
var _mat_soil: StandardMaterial3D
var _mat_grass: StandardMaterial3D

# ─── 건물 / 용도지역 ───
enum { Z_RES, Z_COM, Z_IND }

const KITS := {Z_RES: "suburban", Z_COM: "commercial", Z_IND: "industrial"}

const DOWNTOWN := 0.40         # 도심(상업) 반경 비율
const IND_SIZE := 3            # 공단 블록 크기

## 부지 크기 우선순위 — 큰 것부터 채운다
const PLOTS := [Vector2i(3, 2), Vector2i(2, 3), Vector2i(2, 2),
				Vector2i(2, 1), Vector2i(1, 2), Vector2i(1, 1)]

## 언덕: [노드x, 노드y, 정상레벨, 기울기] — 노드 한 칸 멀어질 때마다 기울기만큼 낮아진다
## 한 구간(교차로~교차로)에 사이 칸이 STEP-1개 있으므로 기울기는 그 이하여야 램프가 들어간다
const HILLS := [
	[3, 6, 8, 2], [10, 3, 6, 2], [7, 8, 4, 2], [12, 8, 2, 2],
]

## 차량 — 카킷은 시티킷보다 크게 만들어져 있어 도로 차선(1.33m)에 맞춰 축소한다
const CAR_SCALE := 0.85
const LANE := TILE / 6.0       # 차선 중심 오프셋 (아스팔트 폭 2.67m의 1/4)
const CARS_CITY := ["sedan", "sedan-sports", "hatchback-sports", "suv", "suv-luxury",
					"van", "taxi", "police", "ambulance"]
const CARS_IND := ["truck", "truck-flat", "delivery", "delivery-flat", "garbage-truck",
				   "firetruck", "tractor", "tractor-shovel", "tractor-police"]
const CARS_HOME := ["sedan", "suv", "suv-luxury", "hatchback-sports", "van", "sedan-sports"]

## ─── 구형 행성 ───
## 맵 중심을 북극에 두고 방위등거리로 감는다. 중심에서의 거리는 정확히 보존되고,
## 원주방향만 sin(θ)/θ 만큼 줄어들므로 그만큼 타일을 눌러 이음매를 닫는다.
## MultiMesh 배칭 설정 — 실측 결과(지상 시점 드로우콜):
##   통짜(청크 끔) 142 · 청크160+컬링230 198 · 청크120+컬링150 109 · 청크160+컬링끔 598
## 데스크톱은 통짜가 가장 적고 팝인도 없다. 모바일로 갈 때만 아래 주석 값으로 바꾼다.
const CHUNK_M := 100000.0      # 공간 청크 한 변(m). 모바일 프리셋: 120.0
const CULL_M := 0.0            # 0 = 거리 컬링 끔. 모바일 프리셋: 150.0
##  주의: 거리 컬링은 청크와 반드시 같이 써야 한다. 통짜 MultiMesh 는 AABB 중심이
##       맵 한가운데라 컬링을 켜면 도시 전체가 통째로 사라진다 (실제로 겪음).

const CAP := 0.5               # 지반 윗면 잔디 두께(m)

const DEEP_LOT := 4      # 안쪽 필지가 도로를 찾는 최대 거리(칸)
const TREE_RATE := 3           # 남는 칸 중 나무를 심을 비율 (1/N)
const FRONT_SET := 1.6         # 앞마당 여백(m) — 건물을 도로쪽으로 붙인다

# ─── MultiMesh 배칭 ───
## 노드를 하나씩 심으면 드로우콜이 인스턴스 수만큼 늘어난다.
## 모델을 (메시, 로컬변환) 목록으로 한 번만 뜯어두고, 배치는 변환만 쌓았다가
## 마지막에 메시별 MultiMesh 로 한 번에 굽는다.
var _parts_cache := {}         # glb 경로 -> [[Mesh, Transform3D], ...]
var _bucket := {}              # Mesh -> Array[Transform3D]
var _bld_boxes: Array = []     # 건물 월드 AABB (도로 침범 검사용)
var _dot_meshes := {}          # 레벨별 연결점 구슬 메시
var _dot_bucket := {}          # 구슬 변환 모음
var _cube_soil: BoxMesh        # 지반용 단위 큐브 (재질만 다름)
var _cube_grass: BoxMesh

func _bucket_box(m: Mesh, pos: Vector3, size: Vector3) -> void:
	_put_bucket(m, Transform3D(Basis.from_scale(size), pos))

func _parts(path: String) -> Array:
	if _parts_cache.has(path):
		return _parts_cache[path]
	var out: Array = []
	var ps := load(path) as PackedScene
	if ps != null:
		var inst := ps.instantiate()
		var stack: Array = [inst]
		while stack.size() > 0:
			var x = stack.pop_back()
			if x is MeshInstance3D and (x as MeshInstance3D).mesh != null:
				var t := Transform3D()
				var n = x
				while n != null and n != inst:
					t = (n as Node3D).transform * t
					n = n.get_parent()
				out.append([(x as MeshInstance3D).mesh, t])
			for c in x.get_children():
				stack.append(c)
		inst.free()
	_parts_cache[path] = out
	return out

## 하나의 거대 MultiMesh 는 AABB 가 맵 전체라 절대 컬링되지 않는다.
## 공간 청크로 쪼개 담아야 프러스텀 컬링과 거리 컬링이 동작한다.
func _put_bucket(m: Mesh, xf: Transform3D) -> void:
	var cx := int(floor(xf.origin.x / CHUNK_M))
	var cz := int(floor(xf.origin.z / CHUNK_M))
	var key := "%d|%d|%d" % [m.get_instance_id(), cx, cz]
	if not _bucket.has(key):
		_bucket[key] = {"mesh": m, "xf": []}
	(_bucket[key]["xf"] as Array).append(xf)

func _batch(path: String, xf: Transform3D) -> void:
	for p in _parts(path):
		_put_bucket(p[0], xf * (p[1] as Transform3D))

## 쌓아둔 변환들을 메시별 MultiMeshInstance3D 로 굽는다
func _bake(parent: Node3D, cull: float = 0.0) -> int:
	var n := 0
	for key in _bucket:
		var e: Dictionary = _bucket[key]
		var xs: Array = e["xf"]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = e["mesh"]
		mm.instance_count = xs.size()
		for i in range(xs.size()):
			mm.set_instance_transform(i, xs[i])
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		if cull > 0.0:
			mi.visibility_range_end = cull            # 멀면 아예 그리지 않는다
			mi.visibility_range_end_margin = CHUNK_M * 0.5
		parent.add_child(mi)
		n += 1
	_bucket = {}
	return n

## 회전·스케일·위치를 한 변환으로
func _xf(pos: Vector3, yaw: float, sc: float) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(sc, sc, sc)), pos)

# ─── 방향/회전 ───
func _dv(d: int) -> Vector2i:
	match d:
		N: return Vector2i(0, -1)
		E: return Vector2i(1, 0)
		S: return Vector2i(0, 1)
		_: return Vector2i(-1, 0)

func _rotd(d: int, r: int) -> int:
	var o := d
	for i in range(r):
		o = (o + 3) % 4
	return o

func _opp(d: int) -> int:
	return (d + 2) % 4

func _spec(name: String) -> Dictionary:
	if not _specs.has(name):
		var d: Dictionary = RoadConn.DATA[name]
		_specs[name] = {
			"scene": load("res://models/roads/%s.glb" % name),
			"conns": d.conn,
			"foot": d.foot,
		}
	return _specs[name]

## 타일의 연결방향들이 want와 정확히 일치하는 회전 찾기
func _solve_rot(name: String, want: Array) -> int:
	var conns: Array = _spec(name).conns
	for r in range(4):
		var got: Array = []
		for c in conns:
			got.append(_rotd(c[0], r))
		if got.size() != want.size():
			continue
		var ok := true
		for d in want:
			if not got.has(d):
				ok = false
				break
		if ok:
			return r
	return 0

# ─── 재타일링 ───
## 연결점 구슬 — 기본 SphereMesh 는 하나에 4천 삼각형이라 저폴리로 만들고
## 레벨별 3종만 만들어 MultiMesh 로 묶는다
func _dot_mesh(lv: float) -> Mesh:
	var idx := 0
	var col := Color(1, 0.85, 0.1)
	if lv > 0.4:
		idx = 2; col = Color(1, 0.25, 0.2)
	elif lv > 0.1:
		idx = 1; col = Color(1, 0.55, 0.1)
	if not _dot_meshes.has(idx):
		var sm := SphereMesh.new()
		sm.radius = 0.5
		sm.height = 1.0
		sm.radial_segments = 8
		sm.rings = 4
		var mt := StandardMaterial3D.new()
		mt.albedo_color = col
		mt.emission_enabled = true
		mt.emission = col
		sm.material = mt
		_dot_meshes[idx] = sm
	return _dot_meshes[idx]

func _dot(p: Vector2, lv: float = 0.0) -> void:
	var m := _dot_mesh(lv)
	var key := "%d|dot" % m.get_instance_id()
	if not _dot_bucket.has(key):
		_dot_bucket[key] = {"mesh": m, "xf": []}
	(_dot_bucket[key]["xf"] as Array).append(
		Transform3D(Basis(), Vector3(p.x, 1.1 + lv * TILE, p.y)))

## 벡터 90°×r 회전 (타일 회전과 동일 규칙)
func _rotv(v: Vector2, r: int) -> Vector2:
	var o := v
	for i in range(r):
		o = Vector2(o.y, -o.x)
	return o

## 타일 로컬 기준 연결점 [위치, 레벨] 목록 (칸번호 → 오프셋, 0=타일 정중앙)
func _conn_pts(nm: String, r: int) -> Array:
	var sp := _spec(nm)
	var f: Vector2i = sp.foot
	var out: Array = []
	for c in sp.conns:
		var d: int = c[0]
		var q: int = c[1]
		var off := Vector2.ZERO
		if q > 0:
			var col: int = (q - 1) % f.x
			var row: int = (q - 1) / f.x
			off = Vector2((float(col) - float(f.x - 1) * 0.5) * TILE,
						  (float(row) - float(f.y - 1) * 0.5) * TILE)
		var dvi := _dv(d)
		off += Vector2(float(dvi.x), float(dvi.y)) * (TILE * 0.5)
		out.append([_rotv(off, r), float(c[2])])
	return out

## 칸들이 모두 같은 지형 레벨이고 램프가 아니면 그 레벨, 아니면 -1
func _same_lv(cells: Array) -> int:
	var l: int = _lv.get(cells[0], 0)
	for c in cells:
		if _ramp.has(c) or _lv.get(c, 0) != l:
			return -1
	return l

func _dirs_at(cell: Vector2i) -> Array:
	var dirs: Array = []
	for d in [N, E, S, W]:
		if _road.has(cell + _dv(d)):
			dirs.append(d)
	return dirs

## 칸 좌표 해시 (재빌드해도 안 바뀜)
func _h(cell: Vector2i) -> int:
	var x: int = cell.x * 374761393 + cell.y * 668265263
	x = (x ^ (x >> 13)) * 1274126177
	return absi(x ^ (x >> 16))

func _pick(cell: Vector2i, opts: Array) -> String:
	return opts[_h(cell) % opts.size()]

## 순환 선택 — 개수가 적어도 모든 변형이 반드시 한 번씩 나옴
## (칸 목록이 정렬되어 있으므로 결과는 항상 동일)
func _cyc(key: String, opts: Array) -> String:
	var i: int = _turn.get(key, 0)
	_turn[key] = i + 1
	return opts[i % opts.size()]

## 타일 중심 월드좌표(base)에 배치 + 연결점 표시
func _place(nm: String, r: int, base: Vector2, dots: Dictionary, tl: int = 0) -> void:
	_batch("res://models/roads/%s.glb" % nm,
		   _xf(Vector3(base.x, float(tl) * LVH, base.y), float(r) * PI * 0.5, TILE))
	_used[nm] = _used.get(nm, 0) + 1
	for lp in _conn_pts(nm, r):
		var p: Vector2 = base + (lp[0] as Vector2)
		var lv: float = float(lp[1]) + float(tl) * LVSTEP
		var key := Vector2i(int(round(p.x * 2)), int(round(p.y * 2)))
		# 레벨 일치 검증용으로 이 지점에 모이는 (타일, 레벨) 기록
		if not _joint.has(key):
			_joint[key] = []
		(_joint[key] as Array).append([nm, lv])
		if not dots.has(key):
			dots[key] = true
			_dot(p, lv)

## 멀티칸 타일: 연결점들이 want(월드 오프셋 목록)와 정확히 맞는 회전 찾기
func _fit_rot(nm: String, want: Array) -> int:
	for r in range(4):
		var got: Array = _conn_pts(nm, r)
		if got.size() != want.size():
			continue
		var ok := true
		for w in want:
			var hit := false
			for g in got:
				if ((g[0] as Vector2) - w).length() < 0.01:
					hit = true
			if not hit:
				ok = false
		if ok:
			return r
	return -1

## 연결점을 정확히 맞물려 타일을 이어 붙인다 — 방향뿐 아니라 레벨까지 맞춰야 붙는다.
##   p = 현재 연결점 월드좌표, lvl = 그 지점의 레벨, d = 진행 방향
func _chain(p: Vector2, lvl: float, d: int, names: Array, dots: Dictionary) -> void:
	for nm in names:
		var sp := _spec(nm)
		var conns: Array = sp.conns
		if conns.size() != 2:
			push_error("체인에는 연결점 2개짜리 타일만 쓸 수 있음: %s" % nm)
			return
		var ok := false
		for r in range(4):
			if ok:
				break
			var pts := _conn_pts(nm, r)
			for i in range(2):
				var j: int = 1 - i
				if _rotd(conns[i][0], r) != _opp(d):
					continue
				if absf(float(pts[i][1]) - lvl) > 0.01:
					continue                       # 레벨이 다르면 못 붙인다
				var ctr: Vector2 = p - (pts[i][0] as Vector2)
				_place(nm, r, ctr, dots)
				# 이 타일이 덮는 칸 기록 (건물이 안 들어오게)
				var ft: Vector2i = sp.foot
				var fw: int = ft.x if (r % 2 == 0) else ft.y
				var fh: int = ft.y if (r % 2 == 0) else ft.x
				for a in range(fw):
					for b in range(fh):
						var wc := ctr + Vector2(float(a) - float(fw - 1) * 0.5,
												float(b) - float(fh - 1) * 0.5) * TILE
						_over[Vector2i(int(round(wc.x / TILE)), int(round(wc.y / TILE)))] = true
				p = ctr + (pts[j][0] as Vector2)
				lvl = float(pts[j][1])
				d = _rotd(conns[j][0], r)
				ok = true
				break
		if not ok:
			push_error("이어붙일 회전이 없음: %s (진행 %d, 레벨 %.2f)" % [nm, d, lvl])
			return

## 정차대(bay)가 도로망 "안쪽"을 향하는 회전
func _bay_rot(cell: Vector2i, dirs: Array) -> int:
	var best := N
	for d in [N, E, S, W]:
		if dirs.has(d):
			continue
		best = d
		var p: Vector2i = cell + _dv(d) * 2
		if p.x >= _bmin.x and p.x <= _bmax.x and p.y >= _bmin.y and p.y <= _bmax.y:
			break
	return (3 * best) % 4          # 기본(r=0) bay 방향은 N (모델 z −0.81까지 돌출)

const SIDE_FAM := ["road-side-entry", "road-side", "road-side-exit"]

## 완성된 도로망을 훑어 side 규칙을 검증한다.
##   · side-entry → side(1개 이상) → side-exit 순서여야 함
##   · side 단독 사용 금지 (앞에 entry, 뒤에 exit 없이 못 씀)
##   · side-exit 단독 사용 금지, side보다 앞서 올 수 없음
func _validate_sides() -> void:
	# 배치된 결과에서 side 계열 칸을 직접 수집 — 어떻게 놓였든 결과만 보고 검사
	var fam := {}
	for cell in _tile_at:
		if SIDE_FAM.has(_tile_at[cell]):
			fam[cell] = true
	var seen := {}
	var errs := 0
	var runs := 0
	for cell in fam:
		if seen.has(cell):
			continue
		var r0: int = _tile_rot.get(cell, 0)
		var dv2: Vector2i = _dv(_rotd(W, r0))     # entry → exit 진행방향
		var start: Vector2i = cell
		while fam.has(start - dv2):
			start -= dv2
		var seq: Array = []
		var mixed := false
		var p: Vector2i = start
		while fam.has(p):
			seen[p] = true
			seq.append(_tile_at.get(p, "?"))
			if _tile_rot.get(p, 0) != r0:
				mixed = true                       # 한 구간인데 회전이 섞임
			p += dv2
		var ok: bool = seq.size() >= 3 and not mixed
		if ok:
			ok = seq[0] == "road-side-entry" and seq[seq.size() - 1] == "road-side-exit"
		if ok:
			for i in range(1, seq.size() - 1):
				if seq[i] != "road-side":
					ok = false
		if ok:
			runs += 1
		else:
			errs += 1
			var s := ""
			for t in seq:
				s += String(t).substr(5) + " → "
			push_error("side 규칙 위반: %s (entry → side… → exit 여야 함)" % s)
	print("side 규칙 검사: 구간 %d개 통과, 위반 %d건" % [runs, errs])

## 맞닿은 연결점끼리 레벨이 같은지 검사 (평지끼리 / 고가끼리만 연결 가능)
func _validate_levels() -> void:
	var bad := 0
	var lv_used := {}
	for key in _joint:
		var arr: Array = _joint[key]
		var lv0: float = arr[0][1]
		lv_used[lv0] = lv_used.get(lv0, 0) + 1
		for e in arr:
			if absf(float(e[1]) - lv0) > 0.01:
				bad += 1
				push_error("레벨 불일치 @%s: %s(%.2f) vs %s(%.2f)" % [key, arr[0][0], lv0, e[0], e[1]])
				break
	var s := ""
	for k in lv_used:
		s += "L%d:%d " % [int(round(float(k) / 0.25)), lv_used[k]]
	print("레벨 검사: 접점 %d개 (%s) 불일치 %d건" % [_joint.size(), s.strip_edges(), bad])

## queue_free() 는 지연 삭제라 같은 프레임에 get_children() 이 옛 노드를 돌려준다.
## 검증기가 직후에 도는 만큼 트리에서 즉시 떼어내야 한다.
func _clear(root: Node3D) -> void:
	if root == null:
		return
	for c in root.get_children():
		root.remove_child(c)
		c.queue_free()

func _rebuild(with_bld: bool = true) -> void:
	_clear(_tiles_root)
	_clear(_dot_root)
	_clear(_terr_root)
	var dots := {}                     # 연결점 중복 방지
	_used = {}
	_turn = {}
	_dot_bucket = {}
	_joint = {}
	_over = {}
	_side_ax = {}
	_tile_at = {}
	_tile_rot = {}
	_tile_lv = {}
	var consumed := {}                 # 멀티칸 타일이 삼킨 칸
	var special := {}                  # cell -> [타일명, 회전]
	var sp_lv := {}                    # cell -> 지형 레벨

	var keys := _road.keys()
	keys.sort_custom(func(a, b): return (a.y * 4096 + a.x) < (b.y * 4096 + b.x))

	# 도로망 경계상자 (정차대 방향 판단용)
	_bmin = Vector2i(999999, 999999)
	_bmax = Vector2i(-999999, -999999)
	for cell in keys:
		_bmin = Vector2i(mini(_bmin.x, cell.x), mini(_bmin.y, cell.y))
		_bmax = Vector2i(maxi(_bmax.x, cell.x), maxi(_bmax.y, cell.y))

	# ① 로터리(3×3) — 4방향 교차로 중 사방 2칸 여유 + 대각선 비어있는 곳
	var rb := 0
	for cell in keys:
		if rb >= RB_MAX:
			break
		if _dirs_at(cell).size() != 4:
			continue
		var ok := true
		for d in [N, E, S, W]:
			if not _road.has(cell + _dv(d) * 2):
				ok = false
		for dg in [Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]:
			if _road.has(cell + dg) or consumed.has(cell + dg):
				ok = false
		if not ok:
			continue
		var rcells: Array = []
		for dx in range(-1, 2):
			for dy in range(-1, 2):
				rcells.append(cell + Vector2i(dx, dy))
		for d2 in [N, E, S, W]:
			rcells.append(cell + _dv(d2) * 2)      # 물리는 상대 칸도 같은 레벨이어야
		var rl := _same_lv(rcells)
		if rl < 0:
			continue                                   # 단차/램프를 걸치면 안 놓는다
		special[cell] = ["road-roundabout", 0]
		sp_lv[cell] = rl
		for dx in range(-1, 2):
			for dy in range(-1, 2):
				consumed[cell + Vector2i(dx, dy)] = true
		consumed.erase(cell)
		rb += 1

	# ② 큰 커브 교차로(2×2) — 직선 관통 + 크게 도는 분기
	var ci := 0
	for cell in keys:
		if ci >= CVT_MAX:
			break
		if consumed.has(cell) or special.has(cell) or _ramp.has(cell):
			continue
		var td := _dirs_at(cell)
		if td.size() != 3:
			continue
		# 관통축(마주보는 두 방향)과 분기 찾기
		var br := -1
		for d in [N, E, S, W]:
			if td.has(d) and not td.has(_opp(d)):
				br = d
		if br < 0:
			continue
		var bv: Vector2i = _dv(br)
		for t in [N, E, S, W]:
			if ci >= CVT_MAX:
				break
			if t == br or t == _opp(br) or not td.has(t):
				continue
			var tv: Vector2i = _dv(t)
			var blk2 := [cell, cell + tv, cell + bv, cell + tv + bv]
			if _road.has(cell + tv + bv):                       # 대각선은 비어야
				continue
			if not (_road.has(cell + tv) and _road.has(cell + tv * 2)):
				continue
			if not (_road.has(cell + bv) and _road.has(cell + bv * 2)):
				continue
			var busy2 := false
			for q in blk2:
				if consumed.has(q) or special.has(q):
					busy2 = true
			if busy2:
				continue
			var ctr2 := Vector2(float(cell.x) + float(tv.x + bv.x) * 0.5,
								float(cell.y) + float(tv.y + bv.y) * 0.5) * TILE
			var ov: Vector2i = _dv(_opp(t))
			var want2 := [
				Vector2(float(cell.x + tv.x), float(cell.y + tv.y)) * TILE
					+ Vector2(float(tv.x), float(tv.y)) * (TILE * 0.5) - ctr2,
				Vector2(float(cell.x), float(cell.y)) * TILE
					+ Vector2(float(ov.x), float(ov.y)) * (TILE * 0.5) - ctr2,
				Vector2(float(cell.x + bv.x), float(cell.y + bv.y)) * TILE
					+ Vector2(float(bv.x), float(bv.y)) * (TILE * 0.5) - ctr2,
			]
			var r2 := _fit_rot("road-curve-intersection", want2)
			if r2 < 0:
				continue
			var cl2 := _same_lv(blk2 + [cell + tv * 2, cell + bv * 2, cell + _dv(_opp(t))])
			if cl2 < 0:
				continue
			special[cell] = ["road-curve-intersection", r2, ctr2]
			sp_lv[cell] = cl2
			for q in blk2:
				consumed[q] = true
			consumed.erase(cell)
			ci += 1

	# ③ 큰 커브(2×2) — L코너를 2×2로 크게 돌기
	var cv := 0
	for cell in keys:
		if cv >= CURVE_MAX:
			break
		if consumed.has(cell) or special.has(cell) or _ramp.has(cell):
			continue
		var bd := _dirs_at(cell)
		if bd.size() != 2 or bd[0] == _opp(bd[1]):
			continue                                    # 코너(벤드)만
		var a: Vector2i = _dv(bd[0])
		var b: Vector2i = _dv(bd[1])
		var blk := [cell, cell + a, cell + b, cell + a + b]
		if _road.has(cell + a + b):                     # 대각선은 비어 있어야 함
			continue
		if not (_road.has(cell + a * 2) and _road.has(cell + b * 2)):
			continue                                    # 양쪽으로 도로가 이어져야 함
		var busy := false
		for q in blk:
			if consumed.has(q) or special.has(q):
				busy = true
		if busy:
			continue
		# 커브 중심 = 2×2 블록 중심
		var ctr := Vector2(float(cell.x) + float(a.x + b.x) * 0.5,
						   float(cell.y) + float(a.y + b.y) * 0.5) * TILE
		# 필요한 연결점 2개 (블록 중심 기준 오프셋)
		var want: Array = []
		for dv2 in [a, b]:
			var cc := Vector2(float(cell.x + dv2.x), float(cell.y + dv2.y)) * TILE
			want.append(cc + Vector2(float(dv2.x), float(dv2.y)) * (TILE * 0.5) - ctr)
		var cnm := _cyc("curve", V_CURVE)
		var cr := _fit_rot(cnm, want)
		if cr < 0:
			continue
		var cl := _same_lv(blk + [cell + a * 2, cell + b * 2])
		if cl < 0:
			continue
		special[cell] = [cnm, cr, ctr]
		sp_lv[cell] = cl
		for q in blk:
			consumed[q] = true
		consumed.erase(cell)
		cv += 1

	# ④ side 구간 — 반드시 side-entry → side(1개 이상) → side-exit 통짜로만 배치.
	#    side / side-exit 단독 사용 금지, exit이 side보다 앞서는 것도 금지.
	var sd := 0
	for cell in keys:
		if sd >= SIDE_MAX:
			break
		for ax in [E, S]:
			if sd >= SIDE_MAX:
				break
			var dv2: Vector2i = _dv(ax)
			if _side_ax.has(cell - dv2):
				continue                                   # 앞 칸이 이미 side 구간
			var run: Array = []
			var p: Vector2i = cell
			while run.size() < SIDE_RUN:
				if consumed.has(p) or special.has(p) or not _road.has(p):
					break
				var dd := _dirs_at(p)
				if dd.size() != 2 or not (dd.has(ax) and dd.has(_opp(ax))):
					break                                  # 곧게 뻗은 직선 구간만
				run.append(p)
				p += dv2
			if run.size() < 3:
				continue                                   # entry+side+exit 최소 3칸
			if _side_ax.has(p):
				continue                                   # 뒤 칸이 이미 side 구간
			var sl := _same_lv(run + [run[0] - dv2, p])
			if sl < 0:
				continue                                   # 단차를 걸치면 안 놓는다
			var rr := _bay_rot(run[0], [ax, _opp(ax)])     # 구간 전체가 같은 쪽으로
			# 이 회전에서 타일이 넓어지는 방향(entry→exit 진행방향).
			# rot=0 기준 진행방향은 W 이므로 회전을 먹여 구한다.
			var cd := _rotd(W, rr)
			var fwd: bool = (cd == ax)                     # 배열 순서와 진행방향이 같은가
			for i in range(run.size()):
				var t := "road-side"
				var first: bool = (i == 0) if fwd else (i == run.size() - 1)
				var last: bool = (i == run.size() - 1) if fwd else (i == 0)
				if first:
					t = "road-side-entry"
				elif last:
					t = "road-side-exit"
				special[run[i]] = [t, rr]
				sp_lv[run[i]] = sl
				_side_ax[run[i]] = ax
			sd += 1

	# ⑤ 나머지 칸 자동 타일링 (역할별 변형)
	for cell in keys:
		if consumed.has(cell):
			continue
		var wc := Vector2(float(cell.x), float(cell.y)) * TILE
		if special.has(cell):
			var sp: Array = special[cell]
			_tile_at[cell] = sp[0]
			_tile_rot[cell] = sp[1]
			_tile_lv[cell] = sp_lv.get(cell, 0)
			_place(sp[0], sp[1], sp[2] if sp.size() > 2 else wc, dots, sp_lv.get(cell, 0))
			continue
		var dirs := _dirs_at(cell)
		var sz := dirs.size()
		var tl: int = _lv.get(cell, 0)
		# 램프 칸: 낮은 쪽 레벨에 slant 를 놓아 한 단 올린다
		if _ramp.has(cell):
			var up: int = _ramp[cell]
			_tile_at[cell] = "road-slant"
			_tile_rot[cell] = (3 * up + 1) % 4
			_tile_lv[cell] = tl
			_place("road-slant", (3 * up + 1) % 4, wc, dots, tl)
			continue
		var nm := ""
		var r := 0
		if sz <= 1:
			nm = _cyc("end", V_END)                       # 막다른
		elif sz == 2:
			if dirs[0] == _opp(dirs[1]):
				var near := false
				for d in dirs:
					if _dirs_at(cell + _dv(d)).size() >= 3:
						near = true
				nm = "road-crossing" if (near and _h(cell) % 3 == 0) else _pick(cell, V_STRAIGHT)
			else:
				nm = _cyc("bend", V_BEND)                 # 1칸 코너
		elif sz == 3:
			nm = _cyc("t", V_T)                           # T자
		else:
			nm = _cyc("x", V_CROSS)                       # 4방향
		if sz >= 1 and sz <= 3:
			r = _solve_rot(nm, dirs)
		_tile_at[cell] = nm
		_tile_rot[cell] = r
		_tile_lv[cell] = tl
		_place(nm, r, wc, dots, tl)

	if _overpass and _road.size() > 50:
		# 남→북 고가도로: 램프(0→L2) → 다리(L2) → 램프(L2→0)
		_chain(Vector2(3.0, 8.5) * TILE, 0.0, N,
			["road-slant-curve", "road-bridge", "road-bridge", "road-slant-curve"], dots)
	var dc_road := _bake(_tiles_root, CULL_M)      # 도로는 여기서 굽는다 (건물 굽기에 딸려가지 않게)
	var keep := _bucket
	_bucket = _dot_bucket
	_bake(_dot_root)
	_dot_bucket = {}
	_bucket = keep
	_validate_sides()
	_validate_levels()
	if with_bld:
		_place_buildings()

	_build_terrain()
	var dc_terr := _bake(_terr_root, CULL_M)

	var names := _used.keys()
	names.sort()
	var line := ""
	for k in names:
		line += "%s×%d  " % [String(k).substr(5), _used[k]]
	print("타일 사용 (%d종): %s" % [names.size(), line])
	print("드로우콜: 도로 %d · 지반 %d" % [dc_road, dc_terr])

## 레벨이 있는 칸 아래에 tile-high 를 쌓아 지반을 만든다
func _build_terrain() -> void:
	var n := 0
	for cell in _lv:
		var L: int = _lv[cell]
		if L <= 0:
			continue
		if cell.x < _bmin.x or cell.x > _bmax.x or cell.y < _bmin.y or cell.y > _bmax.y:
			continue
		var top: float = float(L) * LVH
		# 단위 큐브를 변환으로 늘려 쓴다 (크기별로 메시를 만들면 고유 메시가 폭발)
		_bucket_box(_cube_soil, Vector3(float(cell.x) * TILE, (top - CAP) * 0.5, float(cell.y) * TILE),
					Vector3(TILE, top - CAP, TILE))
		_bucket_box(_cube_grass, Vector3(float(cell.x) * TILE, top - CAP * 0.5, float(cell.y) * TILE),
					Vector3(TILE, CAP, TILE))
		n += 1
	print("지반 블록 %d개" % n)

func _spec_t(nm: String) -> PackedScene:
	if not _specs.has(nm):
		_specs[nm] = {"scene": load("res://models/roads/%s.glb" % nm)}
	return _specs[nm].scene

# ─── 건물 배치 ───

## 인스턴스 전체를 훑어 실제 AABB를 구한다 (자식 변환 반영)
func _node_aabb(root: Node) -> AABB:
	var ab := AABB()
	var first := true
	var stack: Array = [root]
	while stack.size() > 0:
		var x = stack.pop_back()
		if x is MeshInstance3D:
			var a: AABB = (x as MeshInstance3D).get_aabb()
			var t := Transform3D()
			var n = x
			while n != null and n != root:
				t = (n as Node3D).transform * t
				n = n.get_parent()
			a = t * a
			if first:
				ab = a
				first = false
			else:
				ab = ab.merge(a)
		for c in x.get_children():
			stack.append(c)
	return ab

## 모델 실측 정보 (크기 / 원점 어긋남 / 차지하는 칸 수)
func _mi(kit: String, nm: String) -> Dictionary:
	var key := kit + "/" + nm
	if _minfo.has(key):
		return _minfo[key]
	var ps: PackedScene = load("res://models/%s/%s.glb" % [kit, nm])
	var inst := ps.instantiate()
	var ab := _node_aabb(inst)
	inst.free()
	var d := {
		"scene": ps,
		"size": Vector2(ab.size.x, ab.size.z),
		# 모델 원점이 중심에서 얼마나 어긋났는지 (industrial 다수가 어긋나 있음)
		"center": Vector2(ab.position.x + ab.size.x * 0.5, ab.position.z + ab.size.z * 0.5),
		"foot": Vector2i(maxi(1, ceili(ab.size.x - 0.001)), maxi(1, ceili(ab.size.z - 0.001))),
	}
	_minfo[key] = d
	return d

func _load_catalog() -> void:
	# export 된 빌드에서는 DirAccess 로 .glb 를 나열할 수 없다 → 정적 목록 사용
	_barriers = {}
	for nm in ModelIndex.KITS["roads"]:
		if String(nm).ends_with("-barrier"):
			_barriers[nm] = true
	_zmodels = {Z_RES: [], Z_COM: [], Z_IND: []}
	for z in [Z_RES, Z_COM, Z_IND]:
		var kit: String = KITS[z]
		var ns: Array = ModelIndex.KITS[kit]
		for nm in ns:
			# 건물만 — 소품(detail-*, chimney-*)과 저폴리 배경(low-detail-*)은 제외
			if not nm.begins_with("building-"):
				continue
			_zmodels[z].append(nm)

## 칸이 속한 블록의 용도지역
func _zone_at(cell: Vector2i) -> int:
	if not _ozone.is_empty():
		if cell.y >= 0 and cell.y < _ozone.size():
			var row: String = _ozone[cell.y]
			if cell.x >= 0 and cell.x < row.length():
				match row[cell.x]:
					"C": return Z_COM
					"I": return Z_IND
					"R": return Z_RES
		return Z_RES
	var nx: int = GW / STEP
	var ny: int = GH / STEP
	var bi: int = clampi(cell.x / STEP, 0, nx - 1)
	var bj: int = clampi(cell.y / STEP, 0, ny - 1)
	# 북동 / 남서 공단
	if (bi >= nx - IND_SIZE and bj < IND_SIZE) or (bi < IND_SIZE and bj >= ny - IND_SIZE):
		return Z_IND
	var dx: float = (float(bi) - float(nx - 1) * 0.5) / maxf(float(nx - 1) * 0.5, 1.0)
	var dy: float = (float(bj) - float(ny - 1) * 0.5) / maxf(float(ny - 1) * 0.5, 1.0)
	if sqrt(dx * dx + dy * dy) < DOWNTOWN:
		return Z_COM            # 도심
	return Z_RES

func _free(cell: Vector2i, occ: Dictionary) -> bool:
	if _road.has(cell) or occ.has(cell) or _over.has(cell):
		return false
	return cell.x >= _bmin.x and cell.x <= _bmax.x and cell.y >= _bmin.y and cell.y <= _bmax.y

## 도로에 직접 안 닿는 안쪽 필지: 가장 가까운 도로 쪽을 바라본다 (없으면 -1)
func _near_road(o: Vector2i, sz: Vector2i) -> int:
	var best := -1
	var bd := 99
	for d in [S, E, N, W]:
		var dv := _dv(d)
		for k in range(2, DEEP_LOT + 1):
			var hit := false
			for i in range(sz.x):
				for j in range(sz.y):
					if _road.has(o + Vector2i(i, j) + dv * k):
						hit = true
			if hit:
				if k < bd:
					bd = k
					best = d
				break
	return best

## 부지가 접한 도로 방향 (건물이 바라볼 쪽). 없으면 -1
func _frontage(o: Vector2i, sz: Vector2i) -> int:
	var best := -1
	var best_n := 0
	for d in [S, E, N, W]:
		var dv := _dv(d)
		var cnt := 0
		for i in range(sz.x):
			for j in range(sz.y):
				var c := o + Vector2i(i, j)
				# 그 방향 가장자리 칸만 검사
				if d == N and j != 0: continue
				if d == S and j != sz.y - 1: continue
				if d == W and i != 0: continue
				if d == E and i != sz.x - 1: continue
				if _road.has(c + dv):
					cnt += 1
		if cnt > best_n:
			best_n = cnt
			best = d
	return best

func _put(kit: String, nm: String, ctr: Vector2, f: int, y: float = 0.0, tl: int = 0) -> void:
	var mi := _mi(kit, nm)
	var r: int = (3 * f + 2) % 4                       # 모델 정면 +Z(S) → f 방향으로
	var c: Vector2 = mi.center                         # 원점 어긋남 보정
	var pivot := Transform3D(Basis(Vector3.UP, float(r) * PI * 0.5),
							 Vector3(ctr.x, y + float(tl) * LVH, ctr.y))
	var local := Transform3D(Basis.from_scale(Vector3(TILE, TILE, TILE)),
							 Vector3(-c.x * TILE, 0, -c.y * TILE))
	var xf := pivot * local
	_batch("res://models/%s/%s.glb" % [kit, nm], xf)
	# 도로 침범 검사용 월드 AABB 기록 (노드가 없으니 직접 남긴다)
	var sz2: Vector2 = mi.size
	var half := Vector3(sz2.x * TILE * 0.5, 0.1, sz2.y * TILE * 0.5)
	var wc2: Vector3 = pivot.origin
	if r % 2 == 1:
		half = Vector3(half.z, half.y, half.x)
	_bld_boxes.append(AABB(wc2 - half, half * 2.0))
	_bstat[nm] = _bstat.get(nm, 0) + 1

func _place_buildings() -> void:
	_clear(_bld_root)
	_bstat = {}
	_placed = []
	_bld_boxes = []
	var occ := {}
	var trees_yard := 0
	for sz in PLOTS:
		for y in range(_bmin.y, _bmax.y + 1):
			for x in range(_bmin.x, _bmax.x + 1):
				var o := Vector2i(x, y)
				var ok := true
				for i in range(sz.x):
					for j in range(sz.y):
						if not _free(o + Vector2i(i, j), occ):
							ok = false
				if not ok:
					continue
				var f := _frontage(o, sz)
				if f < 0:
					f = _near_road(o, sz)               # 블록 안쪽 — 가까운 도로를 향해
				if f < 0:
					continue                            # 진짜 맹지
				# 부지가 단차를 걸치면 건너뛴다 (건물이 공중에 뜨거나 파묻힘)
				var tl: int = _lv.get(o, 0)
				var flat := true
				for i in range(sz.x):
					for j in range(sz.y):
						if _lv.get(o + Vector2i(i, j), 0) != tl:
							flat = false
				if not flat:
					continue
				var ctr := Vector2(float(o.x) + float(sz.x - 1) * 0.5,
								   float(o.y) + float(sz.y - 1) * 0.5) * TILE
				var z := _zone_at(o)
				var kit: String = KITS[z]
				# 회전 후 발자국이 부지와 정확히 일치하는 모델만
				var cands: Array = []
				for nm in _zmodels[z]:
					var ft: Vector2i = _mi(kit, nm).foot
					var eff := ft if (f == N or f == S) else Vector2i(ft.y, ft.x)
					if eff == sz:
						cands.append(nm)
				if cands.is_empty():
					continue
				var nm: String = cands[_h(o) % cands.size()]
				var mi := _mi(kit, nm)
				# 부지 깊이/폭 (도로를 바라보는 축 기준, 월드 단위)
				var deep: float = float(sz.y if (f == N or f == S) else sz.x) * TILE
				var wide: float = float(sz.x if (f == N or f == S) else sz.y) * TILE
				var mdeep: float = (mi.size as Vector2).y * TILE
				# 앞마당 FRONT_SET 만 남기고 도로쪽으로 — 뒷마당이 생긴다
				var room: float = maxf(0.0, deep * 0.5 - mdeep * 0.5)
				var shift: float = clampf(room - FRONT_SET, -room, room)
				var dvf := _dv(f)
				var fv := Vector2(float(dvf.x), float(dvf.y))
				_put(kit, nm, ctr + fv * shift, f, 0.0, tl)
				_placed.append([kit, nm, ctr + fv * shift, f, tl, z, sz, ctr])
				# 마당 소품 (주거지만) — 뒷마당 나무 + 앞 진입로
				if z == Z_RES and deep >= 2.0 * TILE:
					var side: float = 1.0 if (_h(o) / 3) % 2 == 0 else -1.0
					var pv := Vector2(-fv.y, fv.x) * (wide * 0.5 - 1.4) * side
					_put("suburban", "tree-large" if _h(o) % 2 == 0 else "tree-small",
						 ctr - fv * (deep * 0.5 - 1.4) + pv, f, 0.0, tl)
					_put("suburban", "driveway-short",
						 ctr + fv * (deep * 0.5 - 1.0) - pv * 0.55, f, 0.02, tl)
					trees_yard += 1
				for i in range(sz.x):
					for j in range(sz.y):
						occ[o + Vector2i(i, j)] = true
	# 남는 칸에 나무
	var trees := 0
	for y in range(_bmin.y, _bmax.y + 1):
		for x in range(_bmin.x, _bmax.x + 1):
			var c2 := Vector2i(x, y)
			if not _free(c2, occ):
				continue
			if _h(c2) % TREE_RATE != 0:
				continue
			var t := "tree-large" if (_h(c2) / 7) % 2 == 0 else "tree-small"
			_put("suburban", t, Vector2(float(c2.x), float(c2.y)) * TILE, S, 0.0, _lv.get(c2, 0))
			occ[c2] = true
			trees += 1
	var total := 0
	for k in _bstat:
		total += _bstat[k]
	_occ = occ
	var dcb := _bake(_bld_root, CULL_M)
	print("드로우콜: 건물 %d" % dcb)
	print("건물 %d동 · 마당나무 %d · 빈칸나무 %d · 종류 %d" % [total, trees_yard, trees, _bstat.size()])
	_validate_buildings()
	_place_props()
	_place_cars()

## 배치된 건물이 도로 칸을 침범하는지 실제 AABB로 검사
func _validate_buildings() -> void:
	var bad := 0
	var worst := 0.0
	for ab in _bld_boxes:
		var x0: float = (ab as AABB).position.x
		var x1: float = (ab as AABB).position.x + (ab as AABB).size.x
		var z0: float = (ab as AABB).position.z
		var z1: float = (ab as AABB).position.z + (ab as AABB).size.z
		# 겹칠 수 있는 칸만 훑는다
		var cx0 := int(floor((x0 + TILE * 0.5) / TILE))
		var cx1 := int(floor((x1 + TILE * 0.5) / TILE))
		var cz0 := int(floor((z0 + TILE * 0.5) / TILE))
		var cz1 := int(floor((z1 + TILE * 0.5) / TILE))
		for cx in range(cx0, cx1 + 1):
			for cz in range(cz0, cz1 + 1):
				if not _road.has(Vector2i(cx, cz)):
					continue
				var rx := float(cx) * TILE
				var rz := float(cz) * TILE
				var ox: float = minf(x1, rx + TILE * 0.5) - maxf(x0, rx - TILE * 0.5)
				var oz: float = minf(z1, rz + TILE * 0.5) - maxf(z0, rz - TILE * 0.5)
				if ox > 0.01 and oz > 0.01:
					bad += 1
					worst = maxf(worst, minf(ox, oz))
	if bad > 0:
		push_error("건물이 도로를 침범: %d건 (최대 %.2fm)" % [bad, worst])
	else:
		print("도로 침범 검사: 이상 없음")

# ─── 소품 ───
func _prop(kit: String, nm: String, pos: Vector2, y: float, r: int) -> void:
	var key := kit + "/" + nm
	if not _specs.has(key):
		_specs[key] = {"scene": load("res://models/%s/%s.glb" % [kit, nm])}
	_batch("res://models/%s/%s.glb" % [kit, nm],
		   _xf(Vector3(pos.x, y, pos.y), float(r) * PI * 0.5, TILE))
	_pstat[nm] = _pstat.get(nm, 0) + 1

func _wc(cell: Vector2i) -> Vector2:
	return Vector2(float(cell.x), float(cell.y)) * TILE

func _place_props() -> void:
	_clear(_prop_root)
	_pstat = {}

	# ① 가드레일 — 램프 위, 단차 옆, 도시 외곽
	for cell in _tile_at:
		var bn: String = String(_tile_at[cell]) + "-barrier"
		if not _barriers.has(bn):
			continue
		var tl: int = _tile_lv.get(cell, 0)
		var need := _ramp.has(cell)
		if not need:
			for d in [N, E, S, W]:
				var nb: Vector2i = cell + _dv(d)
				if _road.has(nb):
					continue
				if _lv.get(nb, 0) < tl:
					need = true                        # 옆이 낭떠러지
				elif nb.x < _bmin.x or nb.x > _bmax.x or nb.y < _bmin.y or nb.y > _bmax.y:
					need = true                        # 도시 바깥 경계
		if need:
			_prop("roads", bn, _wc(cell), float(tl) * LVH, _tile_rot.get(cell, 0))

	# ② 가로등 — 인도 위, 팔은 도로를 향하게
	for cell in _tile_at:
		var nm: String = _tile_at[cell]
		if nm != "road-straight" and nm != "road-crossing":
			continue
		if _h(cell) % 3 != 0:
			continue
		var dirs := _dirs_at(cell)
		var perp: Array = []
		for d in [N, E, S, W]:
			if not dirs.has(d):
				perp.append(d)
		if perp.size() != 2:
			continue
		var side: int = perp[(_h(cell) / 7) % 2]
		var dvs := _dv(side)
		var p: Vector2 = _wc(cell) + Vector2(float(dvs.x), float(dvs.y)) * (TILE * 0.42)
		var lnm := "light-square" if (_h(cell) / 11) % 2 == 0 else "light-curved"
		# 팔 기본방향 N → 도로쪽(side의 반대)을 향하도록
		_prop("roads", lnm, p, float(_tile_lv.get(cell, 0)) * LVH, (3 * _opp(side)) % 4)

	# ③ 로터리 섬에는 4방향 가로등, 보도광장에는 양방향 가로등
	var ci := 0
	for cell in _tile_at:
		var nm2: String = _tile_at[cell]
		var tl2: int = _tile_lv.get(cell, 0)
		if nm2 == "road-roundabout":
			_prop("roads", "light-square-cross" if ci % 2 == 0 else "light-curved-cross",
				  _wc(cell), float(tl2) * LVH, 0)
			ci += 1
		elif nm2 == "road-curve-pavement":
			# 2×2 커브의 포장 광장 쪽 (바깥 모서리)
			_prop("roads", "light-square-double", _wc(cell), float(tl2) * LVH, _tile_rot.get(cell, 0))

	# ④ 도로 표지판 — 교차로 진입부
	var sg := 0
	for cell in _tile_at:
		if sg >= 12:
			break
		if _tile_at[cell] != "road-straight" or _h(cell) % 17 != 0:
			continue
		var dirs2 := _dirs_at(cell)
		var near := false
		for d in dirs2:
			if _dirs_at(cell + _dv(d)).size() >= 3:
				near = true
		if not near:
			continue
		var perp2: Array = []
		for d in [N, E, S, W]:
			if not dirs2.has(d):
				perp2.append(d)
		var sd: int = perp2[0]
		var dvv := _dv(sd)
		var names := ["sign-highway", "sign-highway-detailed", "sign-highway-wide"]
		# 간판이 -X 로 나오므로 도로쪽(sd의 반대)을 향하게
		_prop("roads", names[sg % 3], _wc(cell) + Vector2(float(dvv.x), float(dvv.y)) * (TILE * 0.46),
			  float(_tile_lv.get(cell, 0)) * LVH, (3 * _opp(sd) + 1) % 4)
		sg += 1

	# ⑤ 공사구간 — 막다른 골목 몇 곳
	var cz := 0
	for cell in _tile_at:
		if cz >= 4:
			break
		if not String(_tile_at[cell]).begins_with("road-end"):
			continue
		if _h(cell) % 3 != 0:
			continue
		var y0: float = float(_tile_lv.get(cell, 0)) * LVH
		var c0 := _wc(cell)
		_prop("roads", "construction-barrier", c0, y0, 0)
		_prop("roads", "construction-light", c0 + Vector2(1.2, -1.2), y0, 0)
		for k in range(3):
			_prop("roads", "construction-cone", c0 + Vector2(-1.4 + float(k) * 1.4, 1.3), y0, 0)
		cz += 1

	# ⑥ 건물별 소품
	for b in _placed:
		var kit: String = b[0]
		var ctr: Vector2 = b[2]
		var f: int = b[3]
		var tl3: int = b[4]
		var zone: int = b[5]
		var sz: Vector2i = b[6]
		var r: int = (3 * f + 2) % 4
		var dvf := _dv(f)
		var fv := Vector2(float(dvf.x), float(dvf.y))
		var pv := Vector2(-fv.y, fv.x)
		var y3: float = float(tl3) * LVH
		var mi := _mi(kit, b[1])
		var half: float = (mi.size as Vector2).y * TILE * 0.5
		if zone == Z_RES and sz.x >= 2 and sz.y >= 2:
			# 주택: 필지 울타리 + 현관 보도 + 화분
			var fn: String = ["fence-3x3", "fence-2x3", "fence-3x2", "fence-2x2"][_h(Vector2i(int(ctr.x), int(ctr.y))) % 4]
			_prop("suburban", fn, ctr, y3, r)
			for k in range(2):
				_prop("suburban", "path-stones-short" if k == 0 else "path-short",
					  ctr + fv * (half + 0.9 + float(k) * 0.9), y3 + 0.02, r)
			_prop("suburban", "planter", ctr + fv * (half + 0.3) + pv * 1.3, y3, r)
		elif zone == Z_COM:
			# 상가: 정면 차양 / 처마 + 파라솔
			var w: float = (mi.size as Vector2).x * TILE
			var aw := "detail-awning-wide" if w > 5.0 else "detail-awning"
			if _h(Vector2i(int(ctr.y), int(ctr.x))) % 2 == 0:
				aw = "detail-overhang-wide" if w > 5.0 else "detail-overhang"
			_prop("commercial", aw, ctr + fv * half, y3, r)
			if _h(Vector2i(int(ctr.x), int(ctr.y) + 1)) % 3 == 0:
				_prop("commercial", "detail-parasol-a" if _h(Vector2i(int(ctr.x), 7)) % 2 == 0 else "detail-parasol-b",
					  ctr + fv * (half + 1.6) + pv * 1.4, y3, r)
		elif zone == Z_IND:
			# 공장: 굴뚝 + 탱크
			var hh := _h(Vector2i(int(ctr.x), int(ctr.y)))
			if hh % 3 != 2:
				var ch: String = ["chimney-basic", "chimney-small", "chimney-medium", "chimney-large"][hh % 4]
				_prop("industrial", ch, ctr - fv * (half - 0.6) + pv * (float(sz.x) * TILE * 0.28), y3, r)
			if hh % 4 == 1:
				_prop("industrial", "detail-tank", ctr - fv * (half - 0.9) - pv * (float(sz.x) * TILE * 0.28), y3, r)

	# ⑦ 고가도로 교각
	for cell in _over:
		if _tile_at.has(cell):
			continue
		_prop("roads", "bridge-pillar-wide" if _h(cell) % 2 == 0 else "bridge-pillar",
			  _wc(cell), 0.0, 0)

	var tot := 0
	for k in _pstat:
		tot += _pstat[k]
	print("드로우콜: 소품 %d" % _bake(_prop_root, CULL_M * 0.6))
	print("소품 %d개 (%d종)" % [tot, _pstat.size()])

# ─── 차량 ───
func _car(nm: String, pos: Vector2, y: float, head: int) -> void:
	var key := "cars/" + nm
	if not _specs.has(key):
		_specs[key] = {"scene": load("res://models/cars/%s.glb" % nm)}
	_batch("res://models/cars/%s.glb" % nm,
		   _xf(Vector3(pos.x, y, pos.y), float((3 * head + 2) % 4) * PI * 0.5, CAR_SCALE))
	_cstat[nm] = _cstat.get(nm, 0) + 1

func _place_cars() -> void:
	_clear(_car_root)
	_cstat = {}

	# ① 주행 — 진행방향 기준 오른쪽 차선
	for cell in _tile_at:
		var nm: String = _tile_at[cell]
		if nm != "road-straight" and nm != "road-crossing":
			continue
		if _h(cell) % 4 != 1:
			continue
		if _ramp.has(cell):
			continue
		var dirs := _dirs_at(cell)
		if dirs.size() != 2 or dirs[0] != _opp(dirs[1]):
			continue
		var head: int = dirs[(_h(cell) / 3) % 2]
		var rv := _dv((head + 1) % 4)                       # 진행방향의 오른쪽
		var p: Vector2 = _wc(cell) + Vector2(float(rv.x), float(rv.y)) * LANE
		var z := _zone_at(cell)
		var pool: Array = CARS_IND if (z == Z_IND and _h(cell) % 3 == 0) else CARS_CITY
		_car(pool[(_h(cell) / 5) % pool.size()], p, float(_tile_lv.get(cell, 0)) * LVH, head)

	# ② 정차대(side)에 주차 — 이게 원래 정차대의 용도
	for cell in _tile_at:
		if _tile_at[cell] != "road-side":
			continue
		var r: int = _tile_rot.get(cell, 0)
		var bv := _dv(_rotd(N, r))                          # 정차대가 튀어나온 쪽
		var dirs2 := _dirs_at(cell)
		if dirs2.size() < 1:
			continue
		var p2: Vector2 = _wc(cell) + Vector2(float(bv.x), float(bv.y)) * (TILE * 0.65)
		_car(CARS_CITY[_h(cell) % CARS_CITY.size()], p2,
			 float(_tile_lv.get(cell, 0)) * LVH, dirs2[0])

	# ③ 건물별 — 주택 진입로 / 공장 마당
	for b in _placed:
		var kit: String = b[0]
		var ctr: Vector2 = b[2]
		var f: int = b[3]
		var tl: int = b[4]
		var zone: int = b[5]
		var sz: Vector2i = b[6]
		var pc: Vector2 = b[7]                              # 부지 중심 (건물은 도로쪽으로 밀려있음)
		var dvf := _dv(f)
		var fv := Vector2(float(dvf.x), float(dvf.y))
		var pv := Vector2(-fv.y, fv.x)
		var deep: float = float(sz.y if (f == N or f == S) else sz.x) * TILE
		var wide: float = float(sz.x if (f == N or f == S) else sz.y) * TILE
		var hh := _h(Vector2i(int(pc.x), int(pc.y)))
		# 필지 앞쪽 가장자리에서 1.5m 안쪽 = 진입로/마당
		var front: Vector2 = pc + fv * (deep * 0.5 - 1.5)
		if zone == Z_RES and sz.x >= 2 and sz.y >= 2 and hh % 3 == 0:
			_car(CARS_HOME[hh % CARS_HOME.size()], front - pv * (wide * 0.25),
				 float(tl) * LVH, f)                        # 진입로에 주차
		elif zone == Z_IND and hh % 2 == 0:
			_car(CARS_IND[hh % CARS_IND.size()], front + pv * (wide * 0.22),
				 float(tl) * LVH, _opp(f))                  # 공장 마당에 하역차

	var tot := 0
	for k in _cstat:
		tot += _cstat[k]
	print("드로우콜: 차량 %d" % _bake(_car_root, CULL_M * 0.7))
	print("차량 %d대 (%d종)" % [tot, _cstat.size()])

# ─── 격자 도시 도로망 생성 ───
const STEP := 5
const MAP_FILE := "res://city.json"     # tools/osm2city.py 가 만든 실제 지도
var GW := 65
var GH := 45      # 절차적 격자일 때만 쓰임 (STEP 배수여야 stub 이 안 생긴다)
var _ozone: Array = []        # OSM 용도지역 (행 문자열)
var _map_name := ""           # 실제 지도 이름 (비었으면 절차적 격자)
var _map_roads := {}          # 원본 지도 도로칸 (행성 모드가 잘라 쓴다)
var _map_w := 0
var _map_h := 0

## 실제 지도(city.json) 읽기. 없으면 false → 절차적 격자로 넘어간다
func _load_map() -> bool:
	if not FileAccess.file_exists(MAP_FILE):
		return false
	var f := FileAccess.open(MAP_FILE, FileAccess.READ)
	var d = JSON.parse_string(f.get_as_text())
	f.close()
	if d == null or not d.has("roads"):
		push_error("city.json 파싱 실패")
		return false
	GW = int(d.w) - 1
	GH = int(d.h) - 1
	_road.clear()
	_map_roads = {}
	for c in d.roads:
		var mc := Vector2i(int(c[0]), int(c[1]))
		_road[mc] = true
		_map_roads[mc] = true
	_map_w = int(d.w)
	_map_h = int(d.h)
	_ozone = d.get("zone", [])
	_map_name = str(d.get("name", ""))
	_lv.clear()
	_ramp.clear()
	print("실제 지도 '%s' — 격자 %d×%d, 도로 %d칸 (1칸 = %.0fm)"
		  % [_map_name, int(d.w), int(d.h), _road.size(), float(d.get("cell_m", 0))])
	return true

## 노드(교차점) 지형 레벨 — 언덕 사각형들의 최대값
func _node_lv(i: int, j: int, step: int) -> int:
	var ni: int = i / step
	var nj: int = j / step
	var l := 0
	for h in HILLS:
		var d: int = maxi(absi(ni - int(h[0])), absi(nj - int(h[1])))
		l = maxi(l, maxi(0, int(h[2]) - d * int(h[3])))
	return l

## 교차점 A→B 사이 구간에 레벨을 배정하고, 단차만큼 램프를 놓는다.
##   램프는 구간 한가운데에 모아 두어 교차로는 항상 평탄하게 유지된다.
func _segment(a: Vector2i, la: int, lb: int, d: int, step: int) -> void:
	var dv := _dv(d)
	var n: int = step - 1                      # 사이 칸 수
	var k: int = absi(lb - la)                 # 필요한 램프 수
	if k > n:
		k = n
	var s: int = 1 if lb > la else -1
	var start: int = (n - k) / 2               # 램프를 가운데로
	for m in range(n):
		var cell: Vector2i = a + dv * (m + 1)
		if m < start:
			_lv[cell] = la
		elif m < start + k:
			var t: int = m - start              # 몇 번째 램프인가
			if s > 0:
				_lv[cell] = la + t              # 낮은 쪽 레벨에 놓는다
				_ramp[cell] = d
			else:
				_lv[cell] = la - t - 1
				_ramp[cell] = _opp(d)
		else:
			_lv[cell] = lb

## 지형 레벨 + 램프 배치
func _gen_levels(gw: int, gh: int, step: int) -> void:
	_lv.clear()
	_ramp.clear()
	# 1) 블록 내부는 네 모서리 노드의 최저 레벨 (도로보다 솟지 않게)
	for y in range(gh + 1):
		for x in range(gw + 1):
			var bi: int = (x / step) * step
			var bj: int = (y / step) * step
			var lo := 9
			for oy in [0, step]:
				for ox in [0, step]:
					lo = mini(lo, _node_lv(mini(bi + ox, gw), mini(bj + oy, gh), step))
			_lv[Vector2i(x, y)] = lo
	# 2) 교차점
	for j in range(0, gh + 1, step):
		for i in range(0, gw + 1, step):
			_lv[Vector2i(i, j)] = _node_lv(i, j, step)
	# 3) 가로/세로 구간에 램프
	for j in range(0, gh + 1, step):
		for i in range(0, gw, step):
			var b: int = mini(i + step, gw)
			_segment(Vector2i(i, j), _node_lv(i, j, step), _node_lv(b, j, step), E, b - i)
	for i in range(0, gw + 1, step):
		for j in range(0, gh, step):
			var b2: int = mini(j + step, gh)
			_segment(Vector2i(i, j), _node_lv(i, j, step), _node_lv(i, b2, step), S, b2 - j)

func _gen_city(gw: int, gh: int, step: int) -> void:
	_road.clear()
	for j in range(0, gh + 1, step):
		for i in range(gw + 1):
			_road[Vector2i(i, j)] = true
	for i in range(0, gw + 1, step):
		for j in range(gh + 1):
			_road[Vector2i(i, j)] = true
	_gen_levels(gw, gh, step)
	if step < 5:
		return
	# 블록 안쪽 골목 / 막다른길 (cul-de-sac) — 블록마다 종류를 정해 배치
	for bi in range(gw / step):
		for bj in range(gh / step):
			var ox := bi * step
			var oy := bj * step
			# 골목은 붙는 도로와 지형 레벨이 같을 때만 (단차 생기면 건너뜀)
			var kind: int = absi(bi * 7 + bj * 13) % 4
			var attach := Vector2i(ox + 2, oy) if kind != 3 else Vector2i(ox, oy + 2)
			if _lv.get(attach, 0) != _lv.get(Vector2i(ox + 2, oy + 2), 0):
				kind = 0
			match kind:
				0:
					pass                                          # 골목 없음
				1:                                                # 세로 막다른길
					for k in range(1, 4):
						_road[Vector2i(ox + 2, oy + k)] = true
				2:                                                # ㄱ자 골목
					_road[Vector2i(ox + 2, oy + 1)] = true
					_road[Vector2i(ox + 2, oy + 2)] = true
					_road[Vector2i(ox + 3, oy + 2)] = true
				3:                                                # 가로 골목
					for k in range(1, 4):
						_road[Vector2i(ox + k, oy + 2)] = true

func _ready() -> void:
	_setup_world()
	_tiles_root = Node3D.new()
	add_child(_tiles_root)
	_mat_soil = StandardMaterial3D.new()
	_mat_soil.albedo_color = Color(0.47, 0.36, 0.25)     # 흙 절개면
	_mat_grass = StandardMaterial3D.new()
	_mat_grass.albedo_color = Color(0.46, 0.62, 0.36)    # 잔디 윗면
	_cube_soil = BoxMesh.new()
	_cube_soil.size = Vector3.ONE
	_cube_soil.material = _mat_soil
	_cube_grass = BoxMesh.new()
	_cube_grass.size = Vector3.ONE
	_cube_grass.material = _mat_grass
	_terr_root = Node3D.new()
	add_child(_terr_root)
	_prop_root = Node3D.new()
	add_child(_prop_root)
	_car_root = Node3D.new()
	add_child(_car_root)
	_bld_root = Node3D.new()
	add_child(_bld_root)
	_dot_root = Node3D.new()
	_dot_root.visible = false          # 기본은 도시 보기, B키로 연결점 켜기
	add_child(_dot_root)
	_load_catalog()
	if not _load_map():
		_gen_city(GW, GH, STEP)
	_rebuild()
	_cam = Camera3D.new()
	_cam.far = 4000.0
	add_child(_cam)
	_fit_camera()
	var ui := CanvasLayer.new()
	add_child(ui)
	var l := Label.new()
	_help = l
	l.text = "좌클릭(드래그): 도로 그리기   ·   우클릭(드래그): 지우기   ·   R: 격자 재생성   ·   C: 전체 지우기   ·   B: 연결점   ·   P: 소품   ·   V: 차량   ·   O: 고가도로   ·   G: 게임 시작"
	l.position = Vector2(16, 14)
	l.add_theme_font_size_override("font_size", 18)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 6)
	ui.add_child(l)
	# 모바일엔 키보드가 없으므로 시작 버튼을 둔다
	_start_btn = Button.new()
	_start_btn.text = "▶  게임 시작"
	_start_btn.add_theme_font_size_override("font_size", 30)
	_start_btn.size = Vector2(240, 74)
	_start_btn.position = Vector2(get_viewport().get_visible_rect().size.x * 0.5 - 120, 120)
	_start_btn.pressed.connect(_toggle_game)
	ui.add_child(_start_btn)

func _fit_camera() -> void:
	if true:
		var ctr := Vector3(float(GW) * TILE * 0.5, 0, float(GH) * TILE * 0.5)
		_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		_cam.size = float(GH) * TILE + 24.0
		_cam.position = ctr + Vector3(0, 60, 0)
		_cam.look_at(ctr, Vector3(0, 0, -1))

## 막다른 골목(cul-de-sac) 칸 목록 — 게임 시작 지점으로 쓴다
func dead_end_cells() -> Array:
	var out: Array = []
	for c in _tile_at:
		if String(_tile_at[c]).begins_with("road-end"):
			out.append(c)
	return out

## 게임 시작/중단
func _toggle_game() -> void:
	if _game != null:
		_game.queue_free()
		_game = null
		_cam.current = true
		_help.visible = true
		_start_btn.visible = true
		return
	_help.visible = false
	_start_btn.visible = false
	var g: Node3D = Node3D.new()
	g.set_script(load("res://game.gd"))
	_game = g
	add_child(g)
	g.setup(self, TILE, _road, _occ, GW, GH)
	g.restart.connect(func():
		_toggle_game()
		_toggle_game())
	g.start()

# ─── 인터랙티브 ───
func _cell_at_mouse() -> Vector2i:
	var mp := get_viewport().get_mouse_position()
	var from := _cam.project_ray_origin(mp)
	var dir := _cam.project_ray_normal(mp)
	if absf(dir.y) < 0.00001:
		return Vector2i(-9999, -9999)
	var t := -from.y / dir.y
	var p := from + dir * t
	return Vector2i(int(round(p.x / TILE)), int(round(p.z / TILE)))

func _paint(add: bool) -> void:
	var c := _cell_at_mouse()
	if c.x == -9999:
		return
	if add:
		if _road.has(c):
			return
		_road[c] = true
	else:
		if not _road.has(c):
			return
		_road.erase(c)
	_rebuild(false)

func _unhandled_input(ev: InputEvent) -> void:
	if ev is InputEventMouseButton:
		var mb := ev as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_painting = 1 if mb.pressed else 0
			if mb.pressed:
				_paint(true)
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_painting = -1 if mb.pressed else 0
			if mb.pressed:
				_paint(false)
	elif ev is InputEventMouseMotion and _painting != 0:
		_paint(_painting > 0)
	elif ev is InputEventKey and (ev as InputEventKey).pressed:
		var k := (ev as InputEventKey).keycode
		if k == KEY_G:
			_toggle_game()
		elif k == KEY_R:
			if _game != null:
				_toggle_game()          # 게임 중이면 재시작
				_toggle_game()
			elif not _load_map():
				_gen_city(GW, GH, STEP)
				_rebuild()
			else:
				_rebuild()
		elif k == KEY_C:
			_road.clear()
			_rebuild()
		elif k == KEY_B:
			_dot_root.visible = not _dot_root.visible
		elif k == KEY_P:
			_prop_root.visible = not _prop_root.visible
		elif k == KEY_V:
			_car_root.visible = not _car_root.visible
		elif k == KEY_O:
			_overpass = not _overpass
			_rebuild()

func _setup_world() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.1
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-85), deg_to_rad(-20), 0)
	add_child(sun)
	_ground = MeshInstance3D.new()
	var ground := _ground
	var pm := PlaneMesh.new()
	pm.size = Vector2(float(GW) * TILE * 2.2, float(GH) * TILE * 2.2)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.5, 0.65, 0.42)
	ground.material_override = gm
	ground.position = Vector3(float(GW) * TILE * 0.5, -0.05, float(GH) * TILE * 0.5)
	add_child(ground)
	# 행성 구체 (구형 모드에서만 보인다)
