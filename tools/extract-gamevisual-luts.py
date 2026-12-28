#!/usr/bin/env python3
"""Extrai as LUTs 1D do GameVisual capturadas no Windows para arquivos versionaveis.

Entrada (local, fora do git):
  data/windows/gamevisual/final/<modo>/igcl-pixeltx/lut-1d.json

Saida (versionada):
  gamevisual/profiles/<id>.json
  gamevisual/index.json
"""
from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RAW = ROOT / "data/windows/gamevisual/final"
OUT = ROOT / "gamevisual"

# id -> (diretorio da captura, rotulo em pt-BR, nome original no Windows, grupo)
MODES = {
    "default": ("original", "Padrão", "Default", "base"),
    "racing": ("racing", "Corrida", "Racing", "gamevisual"),
    "scenery": ("scenery", "Paisagem", "Scenery", "gamevisual"),
    "rtsrpg": ("rtsrpg", "RTS/RPG", "RTS/RPG", "gamevisual"),
    "fps": ("fps", "FPS", "FPS", "gamevisual"),
    "cinema": ("cinema", "Cinema", "Cinema", "gamevisual"),
    "vivid": ("vivid", "Vívido", "Vivid", "gamevisual"),
    "eyecare-l1": ("eyecare-l1", "Proteção ocular 1", "Eyecare L1", "eyecare"),
    "eyecare-l2": ("eyecare-l2", "Proteção ocular 2", "Eyecare L2", "eyecare"),
    "eyecare-l4": ("eyecare-l4", "Proteção ocular 4", "Eyecare L4", "eyecare"),
}

DESCRIPTIONS = {
    "default": "Identidade: sem ajuste de cor.",
    "racing": "Pretos levantados (~+15/255), branco saturando em ~240; mesmo ganho nos três canais.",
    "scenery": "Pretos levantados (~+26/255), branco saturando em ~229; mesmo ganho nos três canais.",
    "rtsrpg": "Canal R reduzido (ganho ~0,943, teto ~233); G/B quase identidade.",
    "fps": "Canal G levantado (~+10/255); R/B quase identidade.",
    "cinema": "Contraste reduzido: R/G ganho ~0,843 + offset ~21; B +31 (sombras levemente azuladas).",
    "vivid": "Curva em S nos três canais: meios-tons +13, altas luzes comprimidas.",
    "eyecare-l1": "Filtro quente suave: B × ~0,894, R/G ~0,98.",
    "eyecare-l2": "Filtro quente médio: B × ~0,827, G ~0,953.",
    "eyecare-l4": "Filtro quente forte: B × ~0,675, G ~0,896.",
}


def main() -> int:
    raw = Path(sys.argv[1]) if len(sys.argv) > 1 else RAW
    if not (raw / "modes-lut.json").is_file():
        print(f"ERRO: coleta bruta nao encontrada em {raw}", file=sys.stderr)
        return 1
    src_modes = json.loads((raw / "modes-lut.json").read_text())["modes"]
    outdir = OUT / "profiles"
    outdir.mkdir(parents=True, exist_ok=True)
    index = {
        "schema": 1,
        "title": "GameVisual (ASUS TUF FX507VV) — LUTs 1D reais",
        "capture": {
            "platform": "Windows 11, painel interno BOE0B68 (EDID 0xE509:0x0B68)",
            "pipeline": "Intel IGCL pixel transformation, bloco 1D_LUT 327428, 3 canais × 256 entradas de 8 bits",
            "note": "Curvas capturadas do AsusSplendid 2.1.57.0 com os ICMs oficiais instalados.",
        },
        "modes": [],
    }
    for mode_id, (dirname, label_pt, label_src, group) in MODES.items():
        raw_file = raw / dirname / "igcl-pixeltx/lut-1d.json"
        eff = json.loads(raw_file.read_text())["effective_lut_1d"]
        arrays = {}
        for ch in ("r", "g", "b"):
            arr = eff[f"{ch}8"]
            if len(arr) != 256 or any(not isinstance(v, int) or not 0 <= v <= 255 for v in arr):
                raise SystemExit(f"LUT invalida em {mode_id}/{ch}")
            arrays[ch] = arr
        raw768 = bytes(arrays["r"] + arrays["g"] + arrays["b"])
        sha = hashlib.sha256(raw768).hexdigest()
        declared = (
            src_modes.get(dirname, {}).get("effective_lut_1d", {}).get("igcl_sha256_rgb8_768bytes")
            or src_modes.get(dirname, {}).get("effective_lut_1d", {}).get("sha256_rgb8_768bytes")
            or eff.get("sha256_rgb8_768bytes")
        )
        if declared and declared != sha:
            raise SystemExit(f"hash da LUT {mode_id} nao confere: {sha} != {declared}")
        profile = {
            "schema": 1,
            "id": mode_id,
            "label": label_pt,
            "label_source": label_src,
            "label_en": label_src,
            "group": group,
            "description": DESCRIPTIONS[mode_id],
            "identity": arrays["r"] == list(range(256)) and arrays["g"] == list(range(256)) and arrays["b"] == list(range(256)),
            "entries": 256,
            "encoding": "srgb8",
            "sha256_rgb8_768": sha,
            "provenance": {
                "capture": f"final/{dirname}/igcl-pixeltx/lut-1d.json",
                "method": "ctlPixelTransformationGetConfig(CURRENT), bloco 1D_LUT 327428",
            },
            "r": arrays["r"],
            "g": arrays["g"],
            "b": arrays["b"],
        }
        path = outdir / f"{mode_id}.json"
        path.write_text(json.dumps(profile, ensure_ascii=False, indent=1) + "\n")
        index["modes"].append(
            {
                "id": mode_id,
                "label": label_pt,
                "label_source": label_src,
                "group": group,
                "description": DESCRIPTIONS[mode_id],
                "identity": profile["identity"],
                "sha256_rgb8_768": sha,
                "file": f"profiles/{mode_id}.json",
            }
        )
        print(f"{mode_id:12s} {label_pt:18s} identidade={profile['identity']} sha256={sha[:16]}...")
    (OUT / "index.json").write_text(json.dumps(index, ensure_ascii=False, indent=1) + "\n")
    print(f"OK: {len(index['modes'])} perfis em {outdir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
