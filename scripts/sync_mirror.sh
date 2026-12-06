#!/usr/bin/env bash
# Auto-sync script for FrierenVPN download mirrors.
# Runs via cron/systemd-timer every 10-15 minutes, fetches latest N releases
# from https://updates.frieren.lol, verifies SHA-256, and swaps versions.json atomically.
set -euo pipefail

ORIGIN_URL="${FRIEREN_ORIGIN_URL:-https://updates.frieren.lol}"
WEB_ROOT="${FRIEREN_MIRROR_ROOT:-/var/www/frieren-updates}"
KEEP_LAST="${FRIEREN_KEEP_LAST:-4}"

UPDATES_DIR="${WEB_ROOT}/updates"
TMP_DIR="${UPDATES_DIR}/.sync_tmp"
mkdir -p "${UPDATES_DIR}/files" "${TMP_DIR}"

curl -fsSL "${ORIGIN_URL}/updates/versions.json" -o "${TMP_DIR}/versions.json"
curl -fsSL "${ORIGIN_URL}/updates/mirrors.json" -o "${TMP_DIR}/mirrors.json" || true

python3 - "${ORIGIN_URL}" "${UPDATES_DIR}" "${TMP_DIR}" "${KEEP_LAST}" <<'PY'
import hashlib
import json
import os
import shutil
import sys
import urllib.request
from pathlib import Path

origin, updates_dir, tmp_dir, keep_last = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3]), int(sys.argv[4])
manifest = json.loads((tmp_dir / "versions.json").read_text(encoding="utf-8"))
releases = manifest.get("releases", [])[:keep_last]
manifest["releases"] = releases

keep_paths = set()
for rel in releases:
    for art in rel.get("artifacts", {}).values():
        rel_path = art.get("path", "").lstrip("/")
        expected_sha = art.get("sha256", "")
        if not rel_path or not expected_sha:
            continue
        dest = updates_dir / rel_path
        keep_paths.add(dest.resolve())
        if dest.is_file() and hashlib.sha256(dest.read_bytes()).hexdigest() == expected_sha:
            continue

        dest.parent.mkdir(parents=True, exist_ok=True)
        tmp_file = tmp_dir / Path(rel_path).name
        url = f"{origin}/updates/{rel_path}"
        with urllib.request.urlopen(url, timeout=60) as resp, tmp_file.open("wb") as out:
            shutil.copyfileobj(resp, out)
        actual_sha = hashlib.sha256(tmp_file.read_bytes()).hexdigest()
        if actual_sha != expected_sha:
            tmp_file.unlink(missing_ok=True)
            raise RuntimeError(f"SHA256 mismatch for {url}: got {actual_sha}, expected {expected_sha}")
        os.replace(tmp_file, dest)

# Atomic manifest publish AFTER all binaries pass verification
os.replace(tmp_dir / "versions.json", updates_dir / "versions.json")
if (tmp_dir / "mirrors.json").is_file():
    os.replace(tmp_dir / "mirrors.json", updates_dir / "mirrors.json")

# Prune old files outside last N releases
for p in (updates_dir / "files").rglob("*"):
    if p.is_file() and p.resolve() not in keep_paths:
        p.unlink()
PY
