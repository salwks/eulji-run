extends SceneTree
## 도로 타일 연결점 자동 검출
##  규칙: 타일 가장자리에서 "가운데가 양옆(연석)보다 낮으면" 그 지점이 연결점.
##        그 노면 높이를 가장자리까지 외삽한 값이 연결 레벨(0 / 0.25 / 0.5).

const SURF := 0.010        # 노면 두께
const STEPL := 0.25        # 레벨 간격
const DROP := 0.006        # 연석과의 최소 높이차
const FLAT := 0.004        # 개구부 노면의 허용 요철
const SURF_TOL := 0.006    # 노면 두께 허용 오차 (가드레일 오버레이 걸러냄)

func tris(root: Node) -> PackedVector3Array:
	var out := PackedVector3Array(); var stack: Array = [root]
	while stack.size() > 0:
		var x = stack.pop_back()
		if x is MeshInstance3D and (x as MeshInstance3D).mesh != null:
			var t := Transform3D(); var n = x
			while n != null and n != root:
				t = (n as Node3D).transform * t; n = n.get_parent()
			for v in (x as MeshInstance3D).mesh.get_faces(): out.append(t * v)
		for c in x.get_children(): stack.append(c)
	return out

func hmax(tri: PackedVector3Array, x: float, z: float) -> float:
	var best := -9.0; var i := 0
	while i < tri.size():
		var a := tri[i]; var b := tri[i+1]; var c := tri[i+2]; i += 3
		var d := (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
		if absf(d) < 1e-9: continue
		var u := ((b.z - c.z) * (x - c.x) + (c.x - b.x) * (z - c.z)) / d
		var v := ((c.z - a.z) * (x - c.x) + (a.x - c.x) * (z - c.z)) / d
		var w := 1.0 - u - v
		if u < -0.001 or v < -0.001 or w < -0.001: continue
		best = maxf(best, u * a.y + v * b.y + w * c.y)
	return best

## 한 칸 변을 가로질러 표본 → [가운데최저, 가운데최고, 연석최고, 가운데결측여부]
##  · 가운데(개구부 후보)는 "빠짐없이 존재하고 평탄"해야 한다
##  · 연석은 존재하는 표본의 최고값 (커브 바깥처럼 기하가 없는 쪽은 무시)
func band(t: PackedVector3Array, ctr: Vector2, along: Vector2, inward: Vector2, inset: float) -> Array:
	var mlo := 9.0
	var mhi := -9.0
	var fl := -9.0
	var hole := false
	for k in range(13):
		var u := -0.5 + float(k) / 12.0
		var p := ctr + along * u + inward * inset
		var h := hmax(t, p.x, p.y)
		if absf(u) <= 0.25:
			if h < -1.0:
				hole = true               # 가운데가 비어 있으면 개구부가 아님
			else:
				mlo = minf(mlo, h)
				mhi = maxf(mhi, h)
		elif absf(u) >= 0.38 and h > -1.0:
			fl = maxf(fl, h)              # 연석은 최고값 (결측은 무시)
	return [mlo, mhi, fl, hole]

func _init():
	var out := PackedStringArray()
	out.append("class_name RoadConn")
	out.append("## roadscan.gd 가 자동 생성 — 손으로 고치지 말 것.")
	out.append("##   foot = 타일이 차지하는 칸 수")
	out.append("##   conn = [방향(N0 E1 S2 W3), 칸번호(0 = 타일 정중앙), 레벨(0 / 0.25 / 0.5)]")
	out.append("## 판정: 타일 가장자리 가운데 노면이 양옆 연석보다 낮으면 연결점,")
	out.append("##       그 노면 높이를 가장자리까지 외삽한 값이 레벨.")
	out.append("const DATA := {")
	var da := DirAccess.open("res://models/roads")
	var names: Array = []
	for f in da.get_files():
		if f.ends_with(".glb"): names.append(f.get_basename())
	names.sort()
	var dirv := [Vector2(0, -1), Vector2(1, 0), Vector2(0, 1), Vector2(-1, 0)]   # N E S W
	for nm in names:
		var t := tris(load("res://models/roads/%s.glb" % nm).instantiate())
		if t.size() == 0:
			print("@@ %s|0|0|" % nm); continue
		var ab := AABB(); var first := true; var i := 0
		while i < t.size():
			var p := AABB(t[i], Vector3.ZERO).merge(AABB(t[i+1], Vector3.ZERO)).merge(AABB(t[i+2], Vector3.ZERO))
			if first: ab = p; first = false
			else: ab = ab.merge(p)
			i += 3
		# 타일 발자국은 원점 기준 정수 칸 (모델이 칸 밖으로 튀어나와도 무관)
		var fw: int = maxi(1, int(round(ab.size.x)))
		var fh: int = maxi(1, int(round(ab.size.z)))
		var conns: Array = []
		var found := {}
		for row in range(fh):
			for col in range(fw):
				var q: int = row * fw + col + 1
				var cc := Vector2(float(col) - float(fw - 1) * 0.5, float(row) - float(fh - 1) * 0.5)
				for d in range(4):
					# 그 방향 테두리 칸만
					if d == 0 and row != 0: continue
					if d == 1 and col != fw - 1: continue
					if d == 2 and row != fh - 1: continue
					if d == 3 and col != 0: continue
					var dv: Vector2 = dirv[d]
					var along := Vector2(-dv.y, dv.x)
					var ctr: Vector2 = cc + dv * 0.5
					var a := band(t, ctr, along, -dv, 0.05)
					var b := band(t, ctr, along, -dv, 0.15)
					if a[3] or a[0] > 8.0: continue          # 가운데 결측
					if a[1] - a[0] > FLAT: continue          # 가운데가 평탄하지 않음(경사면 옆구리)
					if a[2] < -1.0 or a[2] - a[0] < DROP: continue   # 연석이 더 높아야 개구부
					# 경계 바깥에 기하가 있으면 연결이 아니라 돌출부(정차대 등)
					var outside := band(t, ctr, along, dv, 0.05)
					if not outside[3] and outside[0] < 8.0: continue
					var hedge: float = a[0] + (a[0] - b[0]) * 0.5      # 변까지 외삽
					var lvl: float = round((hedge - SURF) / STEPL) * STEPL
					# 진짜 노면은 레벨면보다 딱 SURF 만큼 높다 (가드레일 오버레이는 0)
					if absf(hedge - lvl - SURF) > SURF_TOL: continue
					if absf(lvl) < 0.001: lvl = 0.0
					conns.append("%d,%d,%.2f" % [d, q, lvl])
					found[d] = true
		# 변을 따라 칸이 짝수면 개구부가 칸 경계 정중앙에 올 수 있다 (칸번호 0)
		for d in range(4):
			if found.has(d): continue
			var ncell: int = fh if (d == 1 or d == 3) else fw
			if ncell % 2 != 0: continue
			var dv2: Vector2 = dirv[d]
			var along2 := Vector2(-dv2.y, dv2.x)
			var ctr2 := Vector2(dv2.x * float(fw) * 0.5, dv2.y * float(fh) * 0.5)
			var a2 := band(t, ctr2, along2, -dv2, 0.05)
			var b2 := band(t, ctr2, along2, -dv2, 0.15)
			if a2[3] or a2[0] > 8.0: continue
			if a2[1] - a2[0] > FLAT: continue
			if a2[2] < -1.0 or a2[2] - a2[0] < DROP: continue
			var out2 := band(t, ctr2, along2, dv2, 0.05)
			if not out2[3] and out2[0] < 8.0: continue
			var he2: float = a2[0] + (a2[0] - b2[0]) * 0.5
			var lv2: float = round((he2 - SURF) / STEPL) * STEPL
			if absf(he2 - lv2 - SURF) > SURF_TOL: continue
			if absf(lv2) < 0.001: lv2 = 0.0
			conns.append("%d,0,%.2f" % [d, lv2])
		print("@@ %s|%d|%d|%s" % [nm, fw, fh, ";".join(conns)])
		if conns.size() > 0:
			var parts := PackedStringArray()
			for c in conns:
				var f3 := (c as String).split(",")
				parts.append("[%s, %s, %s]" % [f3[0], f3[1], f3[2]])
			out.append("\t\"%s\": {\"foot\": Vector2i(%d, %d), \"conn\": [%s]}," % [nm, fw, fh, ", ".join(parts)])
	out.append("}")
	var fa := FileAccess.open("res://roadconn.gd", FileAccess.WRITE)
	fa.store_string("\n".join(out) + "\n")
	fa.close()
	print("== roadconn.gd 생성 완료 ==")
	quit()
