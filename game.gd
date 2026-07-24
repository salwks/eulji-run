extends Node3D
## Eulji Run — 마을에 널브러진 게으른 주민을 모아 헬스장으로 데려간다.
##  · 도시 생성은 main.gd 가 담당하고, 이 스크립트는 그 위에서 게임만 굴린다
##  · 물리엔진 없음. 칸 격자 기반 충돌 + 빵부스러기(breadcrumb) 추종

signal finished
signal restart

const CHAR_SCALE := 0.38       # 모델 2.7 → 약 1.0m. 도로 아스팔트 폭 2.67m 에 맞춘 값
const CHAR_FACE := 0.0         # Blocky 캐릭터는 +Z 정면 — 건물·차량과 같은 규약

const PLAY_SPEED := 13.0       # m/s — 마을이 360m 라 좀 빨라야 한다
const TURN_SPEED := 2.6        # rad/s — 좌우키 회전 속도
const GRAVITY := 30.0
const JUMP_V := 11.5           # 약 2.2m 높이
const VILLAGERS := 70
const PICK_RANGE := 2.6        # 이 거리 안에 들어오면 합류
const TRAIN_GAP := 1.6         # 줄 간격(m)
const TRAIN_LEAD := 1.5        # 첫 주민이 떨어지는 거리(m)
const CRUMB_STEP := 0.5        # 빵부스러기 간격(m)
const GYM_RANGE := 7.0
const TIME_LIMIT := 100.0

const RUNNER_RATE := 3         # 1/N 확률로 도망치는 주민
const FLEE_RANGE := 12.0       # 이 거리 안에 들어오면 도망 시작
const FLEE_SPEED := 9.2        # 플레이어(13)보다 느려서 잡을 수는 있다
const VILLAINS := 6
const VILLAIN_SPEED := 7.5
const VILLAIN_CHASE := 30.0    # 이 거리 안이면 쫓아온다
const VILLAIN_HIT := 2.2       # 닿으면 데리고 있던 절반을 놓친다
const VILLAIN_COOL := 2.5      # 연속 피격 방지(초)
const PANIC_TIME := 5.0        # 빌런에게 당한 주민이 달아나는 시간(초)

var _city: Node3D              # main.gd
var _tile := 4.0
var _blocked := {}             # 건물이 차지한 칸 (못 지나감)
var _walk := []                # 걸을 수 있는 칸 목록
var _road := {}
var _gw := 0
var _gh := 0

var _player: Node3D
var _pcam: Camera3D
var _pos := Vector3.ZERO
var _yaw := 0.0
var _vy := 0.0
var _grounded := true
var _crumbs: Array[Vector3] = []

var _villagers: Array = []     # {node, anim, state, pos, yaw, order}
var _train: Array = []         # 따라오는 주민(순서대로)
var _villains: Array = []      # 빌런
var _hit_cool := 0.0
var _n_fled := 0
var _n_hits := 0
var _n_lost := 0
var _gym := Vector3.ZERO
var _gym_cell := Vector2i.ZERO

var _time := TIME_LIMIT
var _score := 0
var _delivered := 0
var _best_combo := 0
var _over := false
var _hud: Label
var dbg_target := Vector3.INF     # 테스트용 자동조종
var force_touch := false          # 데스크톱에서 터치 UI 시험용
var _cam_mode := 0                # 0=숄더뷰 1=부감
var _big: Label
var _ui: CanvasLayer
var _feed: VBoxContainer
var _toasts: Array = []
var _banner_t := 0.0
var _pick_n := 0
var _pick_t := 0.0

# ── 효과음 (에셋 없이 파형을 직접 만든다) ──
var _sfx := {}                 # 이름 -> AudioStreamWAV
var _players: Array = []       # 재생기 풀
var _pi := 0
var _fx: Array = []            # 이펙트 {node, t, dur, kind}
var _combo := 0                # 연속 획득 (음이 점점 올라간다)
var _combo_t := 0.0
var _flash: ColorRect
var _flash_t := 0.0

# ── 터치 조작 (모바일엔 키보드가 없다) ──
var _touch_ui: Control
var _stick_base: Control
var _stick_knob: Control
var _jump_btn: Control
var _cam_btn: Button
var _rst_btn: Button
var _stick_id := -1           # 조이스틱을 잡고 있는 터치 index (-1 = 안 잡음)
var _tv := Vector2.ZERO       # 조이스틱 출력 (-1..1)
var _tjump := false
const STICK_R := 90.0         # 조이스틱 반경(px, 1280x720 기준)
const BTN_R := 66.0
var _compass: Control          # 상단 나침반 띠
var _bar: ColorRect
var _cticks: Array = []        # 방위 눈금 라벨
var _gym_mark: Label           # 헬스장 방향 마커
const COMPASS_W := 620.0       # 나침반 띠 너비(px)


func setup(city: Node3D, tile: float, road: Dictionary, occupied: Dictionary,
		   gw: int, gh: int) -> void:
	_city = city
	_tile = tile
	_gw = gw
	_gh = gh
	_road = road
	_blocked = occupied.duplicate()
	# 걸을 수 있는 칸 = 격자 안에서 건물이 없는 곳 (도로·마당 모두 가능)
	_walk.clear()
	for y in range(gh + 1):
		for x in range(gw + 1):
			var c := Vector2i(x, y)
			if not _blocked.has(c):
				_walk.append(c)


func _cell(p: Vector3) -> Vector2i:
	return Vector2i(int(round(p.x / _tile)), int(round(p.z / _tile)))

func _open(p: Vector3) -> bool:
	return not _blocked.has(_cell(p))

func _wpos(c: Vector2i) -> Vector3:
	return Vector3(float(c.x) * _tile, 0.0, float(c.y) * _tile)


## 시작점에서 실제로 걸어갈 수 있는 칸만 추린다.
## (건물 필지가 블록 안쪽을 꽉 채우면 마당이 섬처럼 고립된다)
func _flood(from: Vector2i) -> Dictionary:
	var prev := {from: from}
	var q: Array[Vector2i] = [from]
	var head := 0
	while head < q.size():
		var c: Vector2i = q[head]
		head += 1
		for d in [Vector2i(1,0), Vector2i(-1,0), Vector2i(0,1), Vector2i(0,-1)]:
			var n: Vector2i = c + d
			if prev.has(n) or _blocked.has(n):
				continue
			if n.x < 0 or n.y < 0 or n.x > _gw or n.y > _gh:
				continue
			prev[n] = c
			q.append(n)
	return prev

## BFS 부모맵으로 경로 복원 (자동조종 테스트에 쓴다)
func path_to(target: Vector3) -> Array:
	var goal := _cell(target)
	var prev := _flood(_cell(_pos))
	if not prev.has(goal):
		return []
	var out: Array = []
	var c := goal
	while c != prev[c]:
		out.push_front(_wpos(c))
		c = prev[c]
	return out

func start() -> void:
	# ── 헬스장: 도로에 접한 넓은 자리를 골라 눈에 띄게 세운다 ──
	var best := Vector2i(-1, -1)
	var best_score := -1
	for c in _walk:
		if _road.has(c):
			continue
		var open_n := 0
		for d in [Vector2i(1,0), Vector2i(-1,0), Vector2i(0,1), Vector2i(0,-1)]:
			if _road.has(c + d):
				open_n += 1
		var s: int = open_n * 100 - absi(c.x - 45) - absi(c.y - 40)
		if s > best_score:
			best_score = s
			best = c
	_gym_cell = best
	_gym = _wpos(best)
	# 건물 자체는 5m 남짓이므로 자기 칸만 막는다. 도로는 절대 막지 않는다.
	if not _road.has(best):
		_blocked[best] = true
	_build_gym()

	# ── 플레이어 ──
	_player = _spawn_char("character-a")
	_ring(_player, Color(0.2, 0.9, 1.0), 0.68, 0.06)
	add_child(_player)
	# 막다른 골목에서 출발한다. 헬스장과 이어져 있는(=도달 가능한) 곳 중 적당히 먼 데로.
	# 헬스장 칸 자체는 통과 불가로 막아뒀으니, 그 옆의 도로칸에서 탐색을 시작해야 한다.
	var seed := _gym_cell
	var found := false
	for r in range(2, 8):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var c2: Vector2i = _gym_cell + Vector2i(dx, dy)
				if _road.has(c2) and not _blocked.has(c2):
					seed = c2
					found = true
					break
			if found: break
		if found: break
	var reach0 := _flood(seed)
	var ends: Array = _city.dead_end_cells()
	var start_cell: Vector2i = _gym_cell
	var bd := -1
	for c in ends:
		if not reach0.has(c):
			continue
		var dd: int = absi(c.x - _gym_cell.x) + absi(c.y - _gym_cell.y)
		if dd > bd and dd < 60:                 # 너무 멀면 첫 배달이 불가능해진다
			bd = dd
			start_cell = c
	if bd < 0:                                  # 막다른 골목이 없으면 도로 아무 곳
		for c in _road:
			if reach0.has(c) and absi(c.x - _gym_cell.x) + absi(c.y - _gym_cell.y) > 14:
				start_cell = c
				break
	print("Eulji Run — 출발: 막다른골목 %s (헬스장까지 %d칸)" % [start_cell, bd])
	_pos = _wpos(start_cell)
	_player.position = _pos
	# 막다른 골목은 맵 바깥을 향하는 경우가 많다 → 헬스장 쪽을 보고 시작
	var look_to := _gym - Vector3(_pos.x, 0, _pos.z)
	if look_to.length() > 0.1:
		_yaw = atan2(look_to.x, look_to.z)
	_player.rotation.y = _yaw
	_crumbs.clear()

	# ── 게으른 주민들: 마당(도로 아닌 빈 칸)에 앉혀둔다 ──
	var reach := _flood(_cell(_pos))
	var cands: Array = []
	var road_cands: Array = []
	for c in reach:
		if absi(c.x - _gym_cell.x) + absi(c.y - _gym_cell.y) <= 6:
			continue
		if _road.has(c):
			road_cands.append(c)
		else:
			cands.append(c)
	cands.shuffle()
	road_cands.shuffle()
	# 마당이 모자라면 길거리에도 눕혀둔다 (게으른 사람들이니까)
	if cands.size() < VILLAGERS:
		cands.append_array(road_cands.slice(0, VILLAGERS - cands.size()))

	var kinds := ["character-b", "character-c", "character-d", "character-e", "character-f",
				  "character-g", "character-h", "character-i", "character-j", "character-k"]
	for i in range(mini(VILLAGERS, cands.size())):
		var c: Vector2i = cands[i]
		var n := _spawn_char(kinds[i % kinds.size()])
		var p := _wpos(c)
		n.position = p
		n.rotation.y = randf() * TAU
		add_child(n)
		var runner: bool = (i % RUNNER_RATE == 0)
		# 도망치는 놈은 고리 색을 달리해 미리 알아볼 수 있게
		_ring(n, Color(1.0, 0.25, 0.55) if runner else Color(1.0, 0.45, 0.15), 0.52, 0.05)
		_play(n, "sit")
		_villagers.append({"node": n, "state": 0, "pos": p, "runner": runner,
						   "panic": 0.0, "spread": randf_range(-0.9, 0.9)})

	# ── 빌런: 닿으면 데리고 있던 주민의 절반이 흩어진다 ──
	var vill_cells: Array = []
	for c in reach:
		if _road.has(c) and absi(c.x - _gym_cell.x) + absi(c.y - _gym_cell.y) > 10:
			vill_cells.append(c)
	vill_cells.shuffle()
	for i in range(mini(VILLAINS, vill_cells.size())):
		var n := _spawn_char(["character-p", "character-q", "character-r"][i % 3])
		n.position = _wpos(vill_cells[i])
		_ring(n, Color(1.0, 0.1, 0.1), 0.9, 0.06)
		add_child(n)
		_play(n, "walk")
		_villains.append({"node": n, "pos": n.position, "yaw": 0.0})

	# ── 카메라 / HUD ──
	_pcam = Camera3D.new()
	_pcam.far = 3000.0
	add_child(_pcam)
	_pcam.current = true
	_update_cam(true)
	_make_sfx()
	_make_hud()
	_make_touch()
	set_process(true)
	_snd("start")
	_banner("게임 시작!", Color(0.4, 1.0, 0.6), 2.2)
	_toast("게으름뱅이 %d명이 마을에 널브러져 있다" % _villagers.size(), Color(1, 0.9, 0.5), 26)
	_toast("금색 기둥 = 헬스장. %.0f초 안에 최대한 많이!" % TIME_LIMIT, Color(1, 0.9, 0.5), 26)
	print("Eulji Run 시작 — 주민 %d명 · 헬스장 %s · 제한 %.0f초"
		% [_villagers.size(), _gym, TIME_LIMIT])


## 원형 UI 조각 (조이스틱·버튼)
func _circle(r: float, col: Color, parent: Control) -> Control:
	var c := Panel.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(int(r))
	sb.set_border_width_all(3)
	sb.border_color = Color(1, 1, 1, 0.55)
	c.add_theme_stylebox_override("panel", sb)
	c.size = Vector2(r * 2.0, r * 2.0)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(c)
	return c

## 터치 조작 UI — 왼쪽 조이스틱(전후·회전), 오른쪽 점프
func _make_touch() -> void:
	_touch_ui = Control.new()
	_ui.add_child(_touch_ui)
	_touch_ui.set_anchors_preset(Control.PRESET_FULL_RECT)
	_touch_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vs := get_viewport().get_visible_rect().size
	_stick_base = _circle(STICK_R, Color(0.1, 0.1, 0.12, 0.30), _touch_ui)
	_stick_base.position = Vector2(46, vs.y - STICK_R * 2.0 - 58)
	_stick_knob = _circle(STICK_R * 0.46, Color(0.35, 0.8, 1.0, 0.62), _touch_ui)
	_center_knob()
	_jump_btn = _circle(BTN_R, Color(0.9, 0.75, 0.15, 0.42), _touch_ui)
	_jump_btn.position = Vector2(vs.x - BTN_R * 2.0 - 52, vs.y - BTN_R * 2.0 - 64)
	var jl := _styled(24, Color.WHITE)
	jl.text = "점프"
	jl.position = Vector2(BTN_R - 26, BTN_R - 18)
	_jump_btn.add_child(jl)
	# 시점 전환 / 재시작 — 모바일엔 1·2·R 키가 없다
	_cam_btn = Button.new()
	_cam_btn.text = "시점"
	_cam_btn.size = Vector2(96, 52)
	_cam_btn.position = Vector2(vs.x * 0.5 - 106, vs.y - 74)
	_cam_btn.pressed.connect(func():
		_cam_mode = 1 - _cam_mode
		_update_cam(true))
	_touch_ui.add_child(_cam_btn)
	_rst_btn = Button.new()
	_rst_btn.text = "재시작"
	_rst_btn.size = Vector2(96, 52)
	_rst_btn.position = Vector2(vs.x * 0.5 + 10, vs.y - 74)
	_rst_btn.pressed.connect(func(): emit_signal("restart"))
	_touch_ui.add_child(_rst_btn)
	# 터치가 없는 환경(데스크톱)에서는 숨긴다.
	# 모바일 웹은 web_android / web_ios 로도 잡아준다 (터치 감지가 빗나가는 기기가 있다)
	# 터치 감지가 빗나가는 기기가 있어 조건을 넓게 잡는다.
	# 좁거나 세로인 화면이면 사실상 모바일이므로 터치 UI 를 띄운다.
	var narrow: bool = vs.x < 900.0 or vs.y > vs.x
	_touch_ui.visible = (DisplayServer.is_touchscreen_available()
		or OS.has_feature("mobile") or OS.has_feature("web_android")
		or OS.has_feature("web_ios") or narrow or force_touch)

func _center_knob() -> void:
	var c: Vector2 = _stick_base.position + Vector2(STICK_R, STICK_R)
	_stick_knob.position = c - Vector2(STICK_R * 0.46, STICK_R * 0.46)

## 터치와 마우스를 같이 받는다 (데스크톱에서 그대로 시험할 수 있게)
func _touch_event(e: InputEvent) -> bool:
	if not _touch_ui.visible:
		return false
	var pos := Vector2.INF
	var idx := -1
	var pressed := false
	var moved := false
	if e is InputEventScreenTouch:
		var t := e as InputEventScreenTouch
		pos = t.position; idx = t.index; pressed = t.pressed
	elif e is InputEventScreenDrag:
		var d := e as InputEventScreenDrag
		pos = d.position; idx = d.index; moved = true
	elif e is InputEventMouseButton:
		var m := e as InputEventMouseButton
		if m.button_index != MOUSE_BUTTON_LEFT:
			return false
		pos = m.position; idx = 99; pressed = m.pressed
	elif e is InputEventMouseMotion and _stick_id == 99:
		pos = (e as InputEventMouseMotion).position; idx = 99; moved = true
	else:
		return false

	var sc: Vector2 = _stick_base.position + Vector2(STICK_R, STICK_R)
	var jc: Vector2 = _jump_btn.position + Vector2(BTN_R, BTN_R)
	if pressed:
		if pos.distance_to(jc) <= BTN_R * 1.25:
			_tjump = true
			return true
		if pos.distance_to(sc) <= STICK_R * 1.6:
			_stick_id = idx
			_drag_stick(pos, sc)
			return true
	elif moved and idx == _stick_id:
		_drag_stick(pos, sc)
		return true
	elif not pressed and not moved and idx == _stick_id:
		_stick_id = -1
		_tv = Vector2.ZERO
		_center_knob()
		return true
	elif not pressed and not moved:
		_tjump = false
	return false

func _drag_stick(pos: Vector2, center: Vector2) -> void:
	var v := pos - center
	if v.length() > STICK_R:
		v = v.normalized() * STICK_R
	_stick_knob.position = center + v - Vector2(STICK_R * 0.46, STICK_R * 0.46)
	_tv = v / STICK_R

## 파형을 직접 만들어 AudioStreamWAV 로. 주파수는 f0→f1 로 미끄러진다.
func _tone(f0: float, f1: float, dur: float, vol: float = 0.5,
		   square: bool = false, decay: float = 4.0) -> AudioStreamWAV:
	var rate := 22050
	var n := int(dur * float(rate))
	var data := PackedByteArray()
	data.resize(n * 2)
	var phase := 0.0
	for i in range(n):
		var u := float(i) / float(n)
		var f: float = lerpf(f0, f1, u)
		phase += TAU * f / float(rate)
		var w: float = sin(phase)
		if square:
			w = 1.0 if w > 0.0 else -1.0
		# 앞은 살짝 페이드인(클릭 방지), 뒤는 지수 감쇠
		var env: float = minf(1.0, u * 40.0) * exp(-decay * u)
		data.encode_s16(i * 2, int(clampf(w * env * vol, -1.0, 1.0) * 32767.0))
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = rate
	st.stereo = false
	st.data = data
	return st

func _make_sfx() -> void:
	_sfx["pick"] = _tone(660.0, 1180.0, 0.13, 0.42)          # 톡 — 주울 때
	_sfx["deliver"] = _tone(520.0, 1560.0, 0.34, 0.5)        # 띠링 — 출근
	_sfx["hit"] = _tone(240.0, 70.0, 0.30, 0.55, true, 3.0)  # 부웅 — 빌런
	_sfx["start"] = _tone(440.0, 880.0, 0.35, 0.45)
	_sfx["end"] = _tone(700.0, 220.0, 0.60, 0.45, false, 2.0)
	_sfx["flee"] = _tone(900.0, 1500.0, 0.09, 0.22)          # 삑 — 도망 시작
	for i in range(10):
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)

func _snd(name: String, pitch: float = 1.0) -> void:
	if not _sfx.has(name):
		return
	var p: AudioStreamPlayer = _players[_pi]
	_pi = (_pi + 1) % _players.size()
	p.stream = _sfx[name]
	p.pitch_scale = pitch
	p.play()

## 퍼지는 고리 이펙트
func _fx_ring(pos: Vector3, col: Color, dur: float = 0.45, r0: float = 0.4, r1: float = 3.2) -> void:
	var m := MeshInstance3D.new()
	var t := TorusMesh.new()
	t.inner_radius = 0.78
	t.outer_radius = 1.0
	m.mesh = t
	var mt := StandardMaterial3D.new()
	mt.albedo_color = col
	mt.emission_enabled = true
	mt.emission = col
	mt.emission_energy_multiplier = 3.0
	mt.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mt.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mt.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.material_override = mt
	m.position = pos + Vector3(0, 0.15, 0)
	add_child(m)
	_fx.append({"node": m, "t": 0.0, "dur": dur, "r0": r0, "r1": r1, "mat": mt})

func _tick_fx(dt: float) -> void:
	var keep: Array = []
	for e in _fx:
		e.t += dt
		var u: float = e.t / e.dur
		if u >= 1.0:
			(e.node as Node3D).queue_free()
			continue
		var r: float = lerpf(e.r0, e.r1, u)
		(e.node as Node3D).scale = Vector3(r, r, r)
		(e.mat as StandardMaterial3D).albedo_color.a = 1.0 - u
		keep.append(e)
	_fx = keep

## 밀집 도시에서 눈에 띄도록 발밑 고리
func _ring(parent: Node3D, col: Color, r: float, y: float) -> void:
	var m := MeshInstance3D.new()
	var t := TorusMesh.new()
	t.inner_radius = r * 0.72
	t.outer_radius = r
	m.mesh = t
	var mt := StandardMaterial3D.new()
	mt.albedo_color = col
	mt.emission_enabled = true
	mt.emission = col
	mt.emission_energy_multiplier = 2.2
	m.material_override = mt
	m.position = Vector3(0, y, 0)
	parent.add_child(m)

func _spawn_char(nm: String) -> Node3D:
	var pivot := Node3D.new()
	var m := (load("res://models/characters/%s.glb" % nm) as PackedScene).instantiate()
	m.scale = Vector3(CHAR_SCALE, CHAR_SCALE, CHAR_SCALE)
	m.rotation.y = CHAR_FACE
	pivot.add_child(m)
	return pivot

func _anim_of(n: Node3D) -> AnimationPlayer:
	var stack: Array = [n]
	while stack.size() > 0:
		var x = stack.pop_back()
		if x is AnimationPlayer:
			return x
		for c in x.get_children():
			stack.append(c)
	return null

func _play(n: Node3D, a: String) -> void:
	var ap := _anim_of(n)
	if ap != null and ap.has_animation(a) and ap.current_animation != a:
		ap.play(a)
		ap.get_animation(a).loop_mode = Animation.LOOP_LINEAR


## 헬스장 — 큰 건물 + 하늘로 뻗는 표식
func _build_gym() -> void:
	var b := (load("res://models/commercial/building-m.glb") as PackedScene).instantiate()
	b.scale = Vector3(_tile, _tile, _tile)
	b.position = _gym
	add_child(b)
	var beam := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.6
	cyl.bottom_radius = 2.6
	cyl.height = 90.0
	beam.mesh = cyl
	var mt := StandardMaterial3D.new()
	mt.albedo_color = Color(1.0, 0.75, 0.1, 0.30)
	mt.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mt.emission_enabled = true
	mt.emission = Color(1.0, 0.7, 0.1)
	mt.emission_energy_multiplier = 2.0
	beam.material_override = mt
	beam.position = _gym + Vector3(0, 45, 0)
	add_child(beam)


func _styled(size: int, col: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	l.add_theme_constant_override("outline_size", 9)
	return l

func _make_hud() -> void:
	var ui := CanvasLayer.new()
	add_child(ui)
	_ui = ui
	# 상태줄
	_hud = _styled(24, Color.WHITE)
	_hud.position = Vector2(18, 86)
	ui.add_child(_hud)
	# 이벤트 피드 — 오른쪽에 쌓아 중앙 배너와 겹치지 않게
	_feed = VBoxContainer.new()
	_feed.add_theme_constant_override("separation", 6)
	ui.add_child(_feed)
	_feed.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_feed.offset_left = -560
	_feed.offset_right = -20
	_feed.offset_top = 156
	_feed.alignment = BoxContainer.ALIGNMENT_BEGIN
	# ── 상단 나침반 띠 ──
	_compass = Control.new()
	ui.add_child(_compass)
	_compass.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_compass.offset_top = 8
	_compass.offset_bottom = 78
	_compass.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bar := ColorRect.new()
	bar.color = Color(0, 0, 0, 0.35)
	_compass.add_child(bar)
	bar.set_anchors_preset(Control.PRESET_TOP_LEFT)
	bar.size = Vector2(COMPASS_W, 34)
	_bar = bar
	# 방위 눈금
	for d in [["북", 0.0], ["동", PI * 0.5], ["남", PI], ["서", -PI * 0.5],
			  ["·", PI * 0.25], ["·", PI * 0.75], ["·", -PI * 0.25], ["·", -PI * 0.75]]:
		var l := _styled(20 if String(d[0]) != "·" else 16, Color(1, 1, 1, 0.9))
		l.text = d[0]
		_compass.add_child(l)
		_cticks.append({"label": l, "yaw": float(d[1])})
	# 헬스장 방향 마커 (띠 바로 아래에서 좌우로 따라다닌다)
	_gym_mark = _styled(24, Color(1.0, 0.85, 0.2))
	_compass.add_child(_gym_mark)

	# 피격 시 화면 붉은 점멸
	_flash = ColorRect.new()
	_flash.color = Color(1, 0, 0, 0)
	_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(_flash)
	_flash.set_anchors_preset(Control.PRESET_FULL_RECT)

	# 중앙 배너
	_big = _styled(56, Color.WHITE)
	_big.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui.add_child(_big)
	# 가로 전체를 차지해야 가운데 정렬이 먹는다 (앵커를 직접 지정)
	_big.anchor_left = 0.0
	_big.anchor_right = 1.0
	_big.offset_left = 0.0
	_big.offset_right = 0.0
	_big.offset_top = 180.0
	_big.offset_bottom = 270.0
	_big.modulate.a = 0.0


## 중앙 배너 — 시작/종료 같은 큰 사건
func _banner(text: String, col: Color, secs: float = 2.0) -> void:
	_big.text = text
	_big.add_theme_color_override("font_color", col)
	_big.modulate.a = 1.0
	_banner_t = secs

## 이벤트 토스트 — 위에서부터 쌓이고 스스로 사라진다
func _toast(text: String, col: Color, size: int = 28) -> void:
	var l := _styled(size, col)
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_feed.add_child(l)
	_feed.move_child(l, 0)
	_toasts.push_front({"label": l, "t": 2.6})
	while _toasts.size() > 6:
		var old = _toasts.pop_back()
		(old.label as Label).queue_free()

## 방위각 차이를 나침반 띠 위의 x 좌표로. 화면 밖이면 범위를 벗어난 값을 돌려준다.
func _bearing_x(target_yaw: float, cam_yaw: float, half: float) -> float:
	var d := wrapf(target_yaw - cam_yaw, -PI, PI)
	return COMPASS_W * 0.5 + (d / half) * COMPASS_W * 0.5

func _update_compass() -> void:
	var vw := get_viewport().get_visible_rect().size.x
	var left := (vw - COMPASS_W) * 0.5
	_bar.position = Vector2(left, 0)
	var fwd := -_pcam.global_transform.basis.z
	var cam_yaw := atan2(fwd.x, fwd.z)
	# 화면 절반이 덮는 시야각 — 이 안이면 띠 안에 그린다
	var half := PI * 0.75
	for t in _cticks:
		var l: Label = t.label
		var x := _bearing_x(float(t.yaw), cam_yaw, half)
		if x < 6.0 or x > COMPASS_W - 6.0:
			l.visible = false
		else:
			l.visible = true
			l.position = Vector2(left + x - l.size.x * 0.5, 4)
	# 헬스장 마커
	var to := _gym - Vector3(_pos.x, 0, _pos.z)
	var dist := to.length()
	var gyaw := atan2(to.x, to.z)
	var gx := _bearing_x(gyaw, cam_yaw, half)
	# 띠 밖으로 나가면 가장자리에 붙이고 그쪽 화살표만 붙인다
	var txt := "헬스장 %dm" % int(dist)
	if gx < 12.0:
		gx = 12.0
		txt = "◀ " + txt
	elif gx > COMPASS_W - 12.0:
		gx = COMPASS_W - 12.0
		txt = txt + " ▶"
	_gym_mark.text = txt
	var mw: float = _gym_mark.size.x
	_gym_mark.position = Vector2(
		clampf(left + gx - mw * 0.5, left, left + COMPASS_W - mw), 38)
	# 가까우면 강조
	_gym_mark.add_theme_color_override("font_color",
		Color(0.4, 1.0, 0.5) if dist < GYM_RANGE * 2.0 else Color(1.0, 0.85, 0.2))

func _tick_ui(dt: float) -> void:
	_update_compass()
	if _flash_t > 0.0:
		_flash_t -= dt
		_flash.color.a = clampf(_flash_t, 0.0, 1.0) * 0.45
	if _banner_t > 0.0:
		_banner_t -= dt
		if _banner_t <= 0.0:
			_big.modulate.a = 0.0
		elif _banner_t < 0.6:
			_big.modulate.a = _banner_t / 0.6
	var keep: Array = []
	for e in _toasts:
		e.t -= dt
		var l: Label = e.label
		if e.t <= 0.0:
			l.queue_free()
			continue
		l.modulate.a = clampf(e.t / 0.7, 0.0, 1.0)
		keep.append(e)
	_toasts = keep


## 카메라 — 0: 숄더뷰(기본), 1: 부감. 숫자키로 전환
func _update_cam(snap: bool = false) -> void:
	var fwd := Vector3(sin(_yaw), 0, cos(_yaw))          # 캐릭터가 보는 쪽
	var right := Vector3(fwd.z, 0, -fwd.x)
	var want: Vector3
	var look: Vector3
	if _cam_mode == 0:
		# 어깨 너머 — 줄 선 주민이 화면을 가리지 않게 뒤로 빼고 위에서 내려다본다
		want = _pos - fwd * 8.2 + right * 1.6 + Vector3(0, 2.7, 0)
		look = _pos + fwd * 13.0 + right * 0.8 + Vector3(0, 1.0, 0)
		# 건물에 박히면 캐릭터 쪽으로 당긴다
		for i in range(6):
			if not _blocked.has(_cell(want)):
				break
			want = want.lerp(_pos + Vector3(0, 2.7, 0), 0.25)
		_pcam.fov = 58.0
	else:
		want = _pos - fwd * 12.0 + Vector3(0, 23.0, 0)
		look = _pos + Vector3(0, 1.6, 0)
		_pcam.fov = 38.0
	if snap:
		_pcam.position = want
	else:
		_pcam.position = _pcam.position.lerp(want, 0.22 if _cam_mode == 0 else 0.16)
	_pcam.look_at(look, Vector3.UP)


func _input(e: InputEvent) -> void:
	if _touch_event(e):
		return
	if e is InputEventKey and (e as InputEventKey).pressed:
		var k := (e as InputEventKey).keycode
		if k == KEY_1:
			_cam_mode = 0
			_update_cam(true)
		elif k == KEY_2:
			_cam_mode = 1
			_update_cam(true)

func _process(dt: float) -> void:
	if _over:
		return
	# 브라우저 탭이 비활성화됐다 돌아오면 delta 가 몇 초씩 한 번에 들어온다.
	# 그대로 두면 타이머가 통째로 날아가고 이동도 벽을 뚫는다.
	dt = minf(dt, 0.1)
	_time -= dt
	if _time <= 0.0:
		_time = 0.0
		_finish()
		return

	# ── 조작: ↑↓ 전진/후진, ←→ 회전(카메라도 같이), Space 점프 ──
	# 회전은 반대로: ← 를 누르면(=turn 음수) 시계방향으로 도는 게 더 자연스럽다
	var turn := float(Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A)) \
			  - float(Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D))
	var go := float(Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_W)) \
			- float(Input.is_key_pressed(KEY_DOWN) or Input.is_key_pressed(KEY_S))
	# 조이스틱: X = 회전(반대), Y = 전후 (위가 전진)
	if absf(_tv.x) > 0.12:
		turn -= _tv.x
	if absf(_tv.y) > 0.12:
		go += -_tv.y
	turn = clampf(turn, -1.0, 1.0)
	go = clampf(go, -1.0, 1.0)
	if dbg_target.x < 1e29:                     # 테스트용 자동조종
		var dd := dbg_target - _pos
		var want_a := atan2(dd.x, dd.z)
		var diff := wrapf(want_a - _yaw, -PI, PI)
		turn = clampf(diff * 3.0, -1.0, 1.0)
		# 목표를 어느 정도 마주봤을 때만 전진 (안 그러면 등지고 달려 빙빙 돈다)
		go = 1.0 if (absf(diff) < 0.6 and Vector2(dd.x, dd.z).length() > 1.0) else 0.0
	_yaw = wrapf(_yaw + turn * TURN_SPEED * dt, -PI, PI)

	var fwd := Vector3(sin(_yaw), 0.0, cos(_yaw))
	var moving := absf(go) > 0.01
	if moving:
		var step := go * PLAY_SPEED * dt
		var nx := _pos + Vector3(fwd.x * step, 0, 0)
		if _open(nx):
			_pos.x = nx.x
		var nz := _pos + Vector3(0, 0, fwd.z * step)
		if _open(nz):
			_pos.z = nz.z

	# 점프 — 지면(y=0) 기준 자유낙하
	if _grounded and (Input.is_key_pressed(KEY_SPACE) or _tjump):
		_vy = JUMP_V
		_grounded = false
		_tjump = false
	if not _grounded:
		_vy -= GRAVITY * dt
		_pos.y += _vy * dt
		if _pos.y <= 0.0:
			_pos.y = 0.0
			_vy = 0.0
			_grounded = true

	_player.position = _pos
	_player.rotation.y = _yaw
	if not _grounded:
		_play(_player, "static")
	else:
		_play(_player, "sprint" if moving else "idle")

	# 빵부스러기 — 지나온 길을 남겨 뒤따르는 줄이 같은 경로로 온다
	var ground_pos := Vector3(_pos.x, 0.0, _pos.z)
	if _crumbs.is_empty() or ground_pos.distance_to(_crumbs[0]) > CRUMB_STEP:
		_crumbs.push_front(ground_pos)
		if _crumbs.size() > 1200:
			_crumbs.resize(1200)

	_flee(dt)
	_collect()
	_move_train(dt)
	_villains_step(dt)
	_deliver()
	# 방금 주운 인원을 한 줄로 묶어 표시
	if _pick_n > 0:
		_pick_t -= dt
		if _pick_t <= 0.0:
			_toast("게으름뱅이 %d명 획득" % _pick_n, Color(1.0, 0.85, 0.25), 30)
			_pick_n = 0
	_tick_fx(dt)
	_combo_t = maxf(0.0, _combo_t - dt)
	if _combo_t <= 0.0:
		_combo = 0                    # 한동안 못 주우면 콤보 초기화
	_tick_ui(dt)
	_update_cam()
	_refresh_hud()


func nearest_idle() -> Vector3:
	var best := Vector3.INF
	var bd := 1e30
	for v in _villagers:
		if v.state != 0 and v.state != 3:
			continue
		var d: float = (v.pos as Vector3).distance_to(_pos)
		if d < bd:
			bd = d
			best = v.pos
	return best

func dbg_warp(p: Vector3) -> void:
	_pos = p
	_player.position = p

## 빌런 충돌 검증: 빌런 앞으로 순간이동시켜 절반이 "달아나는지" 본다
func dbg_hit_test() -> void:
	if _villains.is_empty():
		return
	var before := _train.size()
	_pos = (_villains[0].pos as Vector3) + Vector3(1.0, 0, 0)
	_player.position = _pos
	_hit_cool = 0.0
	_villains_step(0.016)
	var fleeing := 0
	var sitting := 0
	for v in _villagers:
		if v.state == 3: fleeing += 1
		elif v.state == 0: sitting += 1
	print("[빌런검증] 줄 %d→%d · 흩어진 %d명 · 지금 도망중 %d명 앉음 %d명"
		% [before, _train.size(), before - _train.size(), fleeing, sitting])

## 테스트용: 가까운 주민 n명을 강제로 줄에 태운다
func dbg_events() -> void:
	_toast("게으름뱅이 3명 획득", Color(1.0, 0.85, 0.25), 30)
	_toast("헬스장 5명 출근!   +125점", Color(0.45, 1.0, 0.55), 34)
	_toast("빌런! 게으름뱅이 2명 상실", Color(1.0, 0.4, 0.4), 34)

## 테스트용: 가까운 주민을 실제 수집 경로로 줍는다 (효과음·이펙트 확인)
func dbg_pick_nearby() -> void:
	var t := nearest_idle()
	if t.x < 1e29:
		_pos = t + Vector3(1.0, 0, 0)
		_player.position = _pos
		_collect()

func dbg_playing() -> bool:
	for p in _players:
		if p.playing: return true
	return false

func dbg_audio() -> String:
	var out := "출력장치=%s · 믹스레이트=%d\n" % [AudioServer.get_output_device(), int(AudioServer.get_mix_rate())]
	for k in _sfx:
		var st: AudioStreamWAV = _sfx[k]
		out += "  %-8s 바이트=%5d 길이=%.2f초\n" % [k, st.data.size(), st.get_length()]
	_snd("pick", 1.0)
	out += "  재생 시도 후 playing=%s" % _players[0].playing
	return out

func dbg_fx() -> String:
	return "효과음 %d종 · 재생기 %d개 · 살아있는 이펙트 %d개 · 콤보 %d" \
		% [_sfx.size(), _players.size(), _fx.size(), _combo]

func dbg_stick_center() -> Vector2:
	return _stick_base.position + Vector2(STICK_R, STICK_R)

func dbg_jump_center() -> Vector2:
	return _jump_btn.position + Vector2(BTN_R, BTN_R)

func dbg_show_touch() -> void:
	_touch_ui.visible = true

func dbg_face_gym() -> void:
	var to := _gym - Vector3(_pos.x, 0, _pos.z)
	_yaw = atan2(to.x, to.z)
	_update_cam(true)

func dbg_turn(a: float) -> void:
	_yaw = wrapf(_yaw + a, -PI, PI)
	_update_cam(true)

func dbg_end_now() -> void:
	_score = 340
	_delivered = 12
	_best_combo = 5
	_n_lost = 3
	_finish()

func dbg_force_collect(n: int) -> void:
	var pool: Array = []
	for v in _villagers:
		if v.state == 0 or v.state == 3:
			pool.append([(v.pos as Vector3).distance_to(_pos), v])
	pool.sort_custom(func(a, b): return a[0] < b[0])
	for i in range(mini(n, pool.size())):
		var v = pool[i][1]
		v.state = 1
		v.panic = 0.0
		_train.append(v)
		_play(v.node, "walk")
		for ch in (v.node as Node3D).get_children():
			if ch is MeshInstance3D:
				ch.visible = false

func dbg_scatter_pos() -> Array:
	var out: Array = []
	for v in _train:
		out.append([v, v.pos])          # 개체와 그 시점 위치를 짝지어 기록
	return out

func dbg_moved(before: Array) -> String:
	var moved := 0
	var total := 0.0
	var mx := 0.0
	for pair in before:
		var v = pair[0]
		var p0: Vector3 = pair[1]
		if v.state != 3:
			continue
		var d: float = p0.distance_to(v.pos)
		moved += 1
		total += d
		mx = maxf(mx, d)
	return "도망중 %d명 · 평균 %.1fm 최대 %.1fm" % [moved, total / maxf(1.0, float(moved)), mx]

func dbg_probe() -> String:
	var reach := _flood(_cell(_pos))
	var t := nearest_idle()
	var tc := _cell(t)
	return "플레이어칸=%s 도달=%d칸 | 가장가까운주민=%s 칸=%s 도달포함=%s | 경로길이=%d | 헬스장칸=%s 막힘=%s" \
		% [_cell(_pos), reach.size(), t, tc, reach.has(tc), path_to(t).size(),
		   _gym_cell, _blocked.has(_gym_cell)]

func dbg_counts() -> String:
	var sit := 0
	var run := 0
	for v in _villagers:
		if v.state == 0: sit += 1
		elif v.state == 3: run += 1
	var reachable: int = path_to(_gym).size()
	var runners := 0
	var mind := 1e9
	for v in _villagers:
		if v.runner:
			runners += 1
			mind = minf(mind, (v.pos as Vector3).distance_to(Vector3(_pos.x, 0, _pos.z)))
	return "겁쟁이=%d명 최근접=%.1fm | 앉음=%d 도망중=%d 줄=%d 배달=%d | 도망발동 %d회 · 빌런피격 %d회(놓친 %d명) | 헬스장경로 %d칸" \
		% [runners, mind, sit, run, _train.size(), _delivered, _n_fled, _n_hits, _n_lost, reachable]

func player_yaw() -> float:
	return _yaw

func player_pos() -> Vector3:
	return _pos

func gym_pos() -> Vector3:
	return _gym

func stat() -> String:
	var left := 0
	for v in _villagers:
		if v.state == 0 or v.state == 3:
			left += 1
	return "줄=%d 배달=%d 점수=%d 남음=%d" % [_train.size(), _delivered, _score, left]

## 겁 많은 주민은 플레이어가 다가오면 일어나서 도망친다
func _flee(dt: float) -> void:
	var pg := Vector3(_pos.x, 0.0, _pos.z)
	for v in _villagers:
		if v.state == 2 or v.state == 1:
			continue
		v.panic = maxf(0.0, v.panic - dt)
		var panicking: bool = v.panic > 0.0
		if not v.runner and not panicking:
			continue
		var d: float = (v.pos as Vector3).distance_to(pg)
		if v.state == 0 and (d < FLEE_RANGE or panicking):
			v.state = 3
			_n_fled += 1
			_play(v.node, "sprint")
			if d < FLEE_RANGE * 0.9:
				_snd("flee", randf_range(0.95, 1.15))
		elif v.state == 3 and not panicking and d > FLEE_RANGE * 1.7:
			v.state = 0
			_play(v.node, "sit")
		elif v.state == 3 and not panicking and not v.runner:
			v.state = 0                      # 패닉이 풀린 일반 주민은 다시 주저앉는다
			_play(v.node, "sit")
		if v.state == 3:
			var away: Vector3 = (v.pos - pg)
			if away.length() < 0.01:
				away = Vector3(1, 0, 0)
			away = away.normalized()
			# 각자 조금씩 다른 방향으로 퍼져야 한 덩어리로 몰려가지 않는다
			away = away.rotated(Vector3.UP, v.spread)
			var cur: Vector3 = v.pos
			var st := FLEE_SPEED * dt
			var nx := cur + Vector3(away.x * st, 0, 0)
			if _open(nx):
				cur.x = nx.x
			var nz := cur + Vector3(0, 0, away.z * st)
			if _open(nz):
				cur.z = nz.z
			v.pos = cur
			v.node.position = cur
			v.node.rotation.y = atan2(away.x, away.z)


## 빌런 — 가까우면 쫓아오고, 닿으면 데리고 있던 절반을 놓친다
func _villains_step(dt: float) -> void:
	_hit_cool = maxf(0.0, _hit_cool - dt)
	var pg := Vector3(_pos.x, 0.0, _pos.z)
	for b in _villains:
		var d: float = (b.pos as Vector3).distance_to(pg)
		if d < VILLAIN_CHASE and d > 0.01:
			var dir: Vector3 = (pg - b.pos).normalized()
			var cur: Vector3 = b.pos
			var st := VILLAIN_SPEED * dt
			var nx := cur + Vector3(dir.x * st, 0, 0)
			if _open(nx):
				cur.x = nx.x
			var nz := cur + Vector3(0, 0, dir.z * st)
			if _open(nz):
				cur.z = nz.z
			b.pos = cur
			b.node.position = cur
			b.node.rotation.y = atan2(dir.x, dir.z)
		if d < VILLAIN_HIT and _hit_cool <= 0.0 and not _train.is_empty():
			_hit_cool = VILLAIN_COOL
			var lose: int = maxi(1, _train.size() / 2)
			# 뒤쪽부터 떨어져 나가 그 자리에 주저앉는다 (다시 모을 수 있다)
			for i in range(lose):
				var v = _train.pop_back()
				v.state = 3                       # 주저앉는 게 아니라 패닉으로 달아난다
				v.panic = PANIC_TIME
				v.spread = randf_range(-1.4, 1.4)
				_play(v.node, "sprint")
				for ch in (v.node as Node3D).get_children():
					if ch is MeshInstance3D:
						ch.visible = true
			_n_hits += 1
			_n_lost += lose
			_snd("hit")
			_combo = 0
			_fx_ring(Vector3(_pos.x, 0, _pos.z), Color(1.0, 0.25, 0.25), 0.5, 0.6, 6.0)
			_flash_t = 0.35
			_toast("빌런! 게으름뱅이 %d명 상실" % lose, Color(1.0, 0.4, 0.4), 34)


## 가까이 간 게으른 주민을 줄에 합류시킨다
func _collect() -> void:
	for v in _villagers:
		if v.state != 0 and v.state != 3:
			continue
		if (v.pos as Vector3).distance_to(Vector3(_pos.x, 0.0, _pos.z)) < PICK_RANGE:
			v.state = 1
			v.panic = 0.0
			_train.append(v)
			_play(v.node, "walk")
			_pick_n += 1
			_pick_t = 0.4                 # 잠깐 모았다가 한 줄로 표시
			# 연속으로 주우면 음이 반음씩 올라간다 (마리오 코인 방식)
			_combo = mini(_combo + 1, 12)
			_combo_t = 1.6
			_snd("pick", pow(1.0595, float(_combo - 1)))
			_fx_ring(v.pos, Color(1.0, 0.85, 0.25), 0.42, 0.5, 2.6)
			for ch in (v.node as Node3D).get_children():
				if ch is MeshInstance3D:
					ch.visible = false


## 줄 이동 — 각자 자기 순번의 빵부스러기 위치로 간다
func _move_train(dt: float) -> void:
	for i in range(_train.size()):
		var v = _train[i]
		var idx := int((TRAIN_LEAD + float(i) * TRAIN_GAP) / CRUMB_STEP)
		var target: Vector3 = _crumbs[mini(idx, _crumbs.size() - 1)] if not _crumbs.is_empty() else _pos
		var cur: Vector3 = v.pos
		var d := target - cur
		var dist := d.length()
		if dist > 0.05:
			var sp: float = minf(PLAY_SPEED * 1.05, dist / maxf(dt, 0.0001))
			cur += d.normalized() * sp * dt
			v.pos = cur
			v.node.position = cur
			v.node.rotation.y = lerp_angle(v.node.rotation.y, atan2(d.x, d.z),
										   clampf(TURN_SPEED * dt, 0.0, 1.0))


## 헬스장에 닿으면 줄에 있는 전원을 넘긴다
func _deliver() -> void:
	if _train.is_empty() or Vector3(_pos.x, 0.0, _pos.z).distance_to(_gym) > GYM_RANGE:
		return
	var n := _train.size()
	# 한 번에 많이 데려올수록 보너스 (콤보)
	var gained: int = n * 10 + n * (n - 1) / 2 * 5
	_score += gained
	_delivered += n
	_best_combo = maxi(_best_combo, n)
	for v in _train:
		v.state = 2
		_play(v.node, "emote-yes")
		v.node.position = _gym + Vector3(randf_range(-6, 6), 0, randf_range(-6, 6))
		v.pos = v.node.position
	_train.clear()
	_snd("deliver")
	for k in range(3):
		_fx_ring(_gym, Color(0.4, 1.0, 0.6), 0.55 + float(k) * 0.12, 1.0, 7.0 + float(k) * 3.0)
	_toast("헬스장 %d명 출근!   +%d점" % [n, gained], Color(0.45, 1.0, 0.55), 34)
	if n >= 5:
		_banner("%d명 한 번에 출근!" % n, Color(0.5, 1.0, 0.7), 1.6)


func _refresh_hud() -> void:
	var left := 0
	for v in _villagers:
		if v.state == 0 or v.state == 3:
			left += 1
	_hud.text = "⏱ %.1f초    데리고 있음 %d명    보낸 사람 %d명    점수 %d    남은 게으름뱅이 %d명\n↑↓ 전진·후진   ←→ 회전   Space 점프   [1]숄더 [2]부감   R 재시작" \
		% [_time, _train.size(), _delivered, _score, left]



func _finish() -> void:
	_over = true
	var res := _save_rank(_score)
	var rank: Array = res[0]
	var my_rank: int = res[1]
	for e in _toasts:
		(e.label as Label).queue_free()
	_toasts.clear()
	_pick_n = 0
	_snd("end")
	_banner("게임 종료!", Color(1.0, 0.55, 0.35), 999.0)

	# 결과판 — 중앙에 크게
	var panel := _styled(26, Color.WHITE)
	panel.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ui.add_child(panel)
	panel.anchor_left = 0.0
	panel.anchor_right = 1.0
	panel.offset_left = 0.0
	panel.offset_right = 0.0
	panel.offset_top = 262.0
	panel.offset_bottom = 720.0
	var txt := "최종 점수  %d점\n헬스장 출근 %d명   ·   최대 콤보 %d명   ·   놓친 인원 %d명\n\n" \
		% [_score, _delivered, _best_combo, _n_lost]
	if my_rank > 0:
		txt += "★ 로컬 랭킹 %d위 ★\n\n" % my_rank
	else:
		txt += "랭킹 진입 실패 (5위 안에 들어야 합니다)\n\n"
	for i in range(rank.size()):
		var mark := "   ← 이번 판" if (i + 1) == my_rank else ""
		txt += "%d위   %d점%s\n" % [i + 1, int(rank[i]), mark]
	txt += "\nR 다시 시작   ·   G 도시 보기"
	panel.text = txt

	_hud.text = ""
	for v in _villagers:
		if v.state == 1:
			_play(v.node, "idle")
	emit_signal("finished")


## 상위 5위를 저장하고 [랭킹배열, 이번판순위(0=진입실패)] 를 돌려준다
func _save_rank(sc: int) -> Array:
	var path := "user://ranking.json"
	var arr: Array = []
	if FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		var d = JSON.parse_string(f.get_as_text())
		f.close()
		if d is Array:
			arr = d
	arr.append(sc)
	arr.sort()
	arr.reverse()
	if arr.size() > 5:
		arr.resize(5)
	var w := FileAccess.open(path, FileAccess.WRITE)
	w.store_string(JSON.stringify(arr))
	w.close()
	# 이번 판 순위 (동점이면 가장 높은 자리)
	var my := 0
	for i in range(arr.size()):
		if int(arr[i]) == sc:
			my = i + 1
			break
	return [arr, my]
