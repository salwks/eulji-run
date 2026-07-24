# Eulji Run

마을에 널브러진 **게으름뱅이**를 모아 **헬스장**으로 데려가는 게임.
피크민식 추종 + 100초 제한 + 로컬 랭킹.

**▶ 플레이: https://<사용자명>.github.io/<저장소명>/**

## 조작 (PC)
| 키 | 동작 |
|---|---|
| ↑ ↓ | 전진 · 후진 |
| ← → | 회전 (카메라 같이) |
| Space | 점프 |
| 1 / 2 | 숄더뷰 / 부감 |
| G | 게임 시작·종료 (도시 편집기로 전환) |
| R | 재시작 |

## 조작 (모바일)
키보드가 없으므로 터치 UI가 자동으로 뜹니다 — 화면이 좁거나 세로면 활성화.

- 왼쪽 **가상 조이스틱**: 위/아래 = 전진·후진, 좌/우 = 회전
- 오른쪽 **점프** 버튼
- 하단 가운데 **시점 / 재시작**
- 시작 화면의 **▶ 게임 시작** 버튼 (G키 대체)

빌런(빨간 고리)에게 닿으면 데리고 있던 인원의 **절반이 도망칩니다**.
분홍 고리 주민은 다가가면 **달아납니다**.

## 도시는 실제 지도 기반
`tools/osm2city.py` 가 OpenStreetMap 에서 도로망과 용도지역(landuse·building 태그)을
가져와 격자에 래스터화합니다. 현재 맵은 일본 **川越(가와고에) 구시가**.

```bash
python3 tools/osm2city.py --bbox 35.9200,139.4790,35.9270,139.4890 --cell 10 --name "川越"
```

도로 타일의 연결점과 높이 레벨은 `roadscan.gd` 가 메시를 직접 재서
`roadconn.gd` 로 자동 생성합니다 (손으로 검증한 22개 타일과 완전 일치).

## 에셋
Kenney CC0 킷 — City Kit (Roads/Suburban/Commercial/Industrial), Car Kit, Blocky Characters.
폰트: Noto Sans KR (SIL OFL).

## 웹 빌드
```bash
godot --headless --path . --export-release "Web" build/web/index.html
cp -r build/web/. docs/
```
**GitHub Pages 에 올리려면 반드시 스레드를 끈 빌드여야 합니다**
(`variant/thread_support=false`). Pages 는 COOP/COEP 헤더를 설정할 수 없어
스레드 빌드는 검은 화면에서 멈춥니다.
