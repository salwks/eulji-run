#!/usr/bin/env python3
"""models/ 아래 .glb 목록을 models_index.gd 로 뽑는다.
export 된 빌드에서는 DirAccess 로 .glb 를 나열할 수 없으므로 정적 목록이 필요하다.
모델을 추가/삭제하면 이 스크립트를 다시 돌릴 것."""
import os
kits = {}
for kit in ["roads", "suburban", "commercial", "industrial", "cars", "characters"]:
    d = os.path.join("models", kit)
    if os.path.isdir(d):
        kits[kit] = sorted(f[:-4] for f in os.listdir(d) if f.endswith(".glb"))
lines = ["class_name ModelIndex",
         "## tools/gen_index.py 가 자동 생성 — 손으로 고치지 말 것.",
         "## export 된 빌드에서는 DirAccess 로 .glb 목록을 읽을 수 없다(원본이 팩에 없음).",
         "## 그래서 모델 이름을 정적으로 박아둔다.",
         "const KITS := {"]
for k, v in kits.items():
    lines.append('\t"%s": [%s],' % (k, ", ".join('"%s"' % n for n in v)))
lines.append("}")
open("models_index.gd", "w").write("\n".join(lines) + "\n")
print("생성:", {k: len(v) for k, v in kits.items()})
