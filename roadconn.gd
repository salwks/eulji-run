class_name RoadConn
## roadscan.gd 가 자동 생성 — 손으로 고치지 말 것.
##   foot = 타일이 차지하는 칸 수
##   conn = [방향(N0 E1 S2 W3), 칸번호(0 = 타일 정중앙), 레벨(0 / 0.25 / 0.5)]
## 판정: 타일 가장자리 가운데 노면이 양옆 연석보다 낮으면 연결점,
##       그 노면 높이를 가장자리까지 외삽한 값이 레벨.
const DATA := {
	"road-bend": {"foot": Vector2i(1, 1), "conn": [[2, 1, 0.00], [3, 1, 0.00]]},
	"road-bend-sidewalk": {"foot": Vector2i(1, 1), "conn": [[2, 1, 0.00], [3, 1, 0.00]]},
	"road-bend-square": {"foot": Vector2i(1, 1), "conn": [[2, 1, 0.00], [3, 1, 0.00]]},
	"road-bridge": {"foot": Vector2i(1, 1), "conn": [[0, 1, 0.50], [2, 1, 0.50]]},
	"road-crossing": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.00], [3, 1, 0.00]]},
	"road-crossroad": {"foot": Vector2i(1, 1), "conn": [[0, 1, 0.00], [1, 1, 0.00], [2, 1, 0.00], [3, 1, 0.00]]},
	"road-crossroad-line": {"foot": Vector2i(1, 1), "conn": [[0, 1, 0.00], [1, 1, 0.00], [2, 1, 0.00], [3, 1, 0.00]]},
	"road-crossroad-path": {"foot": Vector2i(1, 1), "conn": [[0, 1, 0.00], [1, 1, 0.00], [2, 1, 0.00], [3, 1, 0.00]]},
	"road-curve": {"foot": Vector2i(2, 2), "conn": [[3, 1, 0.00], [2, 4, 0.00]]},
	"road-curve-intersection": {"foot": Vector2i(2, 2), "conn": [[3, 1, 0.00], [1, 2, 0.00], [2, 4, 0.00]]},
	"road-curve-pavement": {"foot": Vector2i(2, 2), "conn": [[3, 1, 0.00], [2, 4, 0.00]]},
	"road-driveway-double": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.00], [3, 1, 0.00]]},
	"road-driveway-single": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.00], [3, 1, 0.00]]},
	"road-end": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.00]]},
	"road-end-round": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.00]]},
	"road-intersection": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.00], [2, 1, 0.00], [3, 1, 0.00]]},
	"road-intersection-line": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.00], [2, 1, 0.00], [3, 1, 0.00]]},
	"road-intersection-path": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.00], [2, 1, 0.00], [3, 1, 0.00]]},
	"road-roundabout": {"foot": Vector2i(3, 3), "conn": [[0, 2, 0.00], [3, 4, 0.00], [1, 6, 0.00], [2, 8, 0.00]]},
	"road-side": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.00], [3, 1, 0.00]]},
	"road-side-entry": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.00], [3, 1, 0.00]]},
	"road-side-exit": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.00], [3, 1, 0.00]]},
	"road-slant": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.25], [3, 1, 0.00]]},
	"road-slant-curve": {"foot": Vector2i(2, 1), "conn": [[3, 1, 0.00], [1, 2, 0.50]]},
	"road-slant-flat": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.25], [3, 1, 0.00]]},
	"road-slant-flat-curve": {"foot": Vector2i(2, 1), "conn": [[3, 1, 0.00], [1, 2, 0.50]]},
	"road-slant-flat-high": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.50], [3, 1, 0.00]]},
	"road-slant-high": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.50], [3, 1, 0.00]]},
	"road-split": {"foot": Vector2i(1, 2), "conn": [[3, 1, 0.00], [3, 2, 0.00], [1, 0, 0.00]]},
	"road-straight": {"foot": Vector2i(1, 1), "conn": [[1, 1, 0.00], [3, 1, 0.00]]},
}
