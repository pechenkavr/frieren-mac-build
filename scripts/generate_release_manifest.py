#!/usr/bin/env python3
"""
Generates/updates updates/versions.json (and mirrors.json if missing) for FrierenVPN
from collected CI build artifacts across Windows, Android, Linux, and macOS.
"""
import argparse
import hashlib
import json
import os
from datetime import datetime, timezone
from pathlib import Path


def sha256_file(path: Path) -> tuple[str, int]:
    h = hashlib.sha256()
    size = 0
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
            size += len(chunk)
    return h.hexdigest(), size


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--version", required=True, help="Release version, e.g. 1.2.0")
    ap.add_argument("--build", type=int, default=1, help="Numeric build counter")
    ap.add_argument("--dist-dir", required=True, help="Root output directory for /updates/")
    ap.add_argument("--windows-file", default="")
    ap.add_argument("--android-file", default="")
    ap.add_argument("--linux-file", default="")
    ap.add_argument("--macos-file", default="")
    ap.add_argument("--changelog-ru", default="• Плановое обновление FrierenVPN")
    ap.add_argument("--changelog-en", default="• FrierenVPN release update")
    ap.add_argument("--critical", action="store_true")
    ap.add_argument("--keep-last", type=int, default=24, help="Number of releases to keep in manifest")
    args = ap.parse_args()

    dist = Path(args.dist_dir)
    dist.mkdir(parents=True, exist_ok=True)
    ver = args.version.lstrip("v")

    mapping = {
        ("windows", "windows_installer"): args.windows_file,
        ("android", "android_apk"): args.android_file,
        ("linux", "linux_tarball"): args.linux_file,
        ("macos", "macos_dmg"): args.macos_file,
    }

    artifacts = {}
    latest_platforms = {}
    for (plat, key), src_str in mapping.items():
        if not src_str:
            continue
        src = Path(src_str)
        if not src.is_file():
            continue
        rel_dir = Path("files") / plat / ver
        target_dir = dist / rel_dir
        target_dir.mkdir(parents=True, exist_ok=True)
        dest = target_dir / src.name
        if src.resolve() != dest.resolve():
            dest.write_bytes(src.read_bytes())
        digest, size = sha256_file(dest)
        artifacts[key] = {
            "path": (rel_dir / src.name).as_posix(),
            "size": size,
            "sha256": digest,
        }
        latest_platforms[plat] = ver

    versions_path = dist / "versions.json"
    existing = {"schema": 1, "latest": {}, "min_supported": {}, "google_play_url": "", "releases": []}
    if versions_path.is_file():
        try:
            existing = json.loads(versions_path.read_text(encoding="utf-8"))
        except Exception:
            pass

    existing.setdefault("latest", {}).update(latest_platforms)
    for plat in latest_platforms:
        existing.setdefault("min_supported", {}).setdefault(plat, ver)

    prev_rel = next(
        (r for r in existing.get("releases", []) if r.get("version") == ver),
        None,
    )
    merged_artifacts = {}
    if isinstance(prev_rel, dict) and isinstance(prev_rel.get("artifacts"), dict):
        for k, v in prev_rel["artifacts"].items():
            # Keep previous valid uploaded artifacts for platforms not built in this run
            if isinstance(v, dict) and v.get("size", 0) > 0:
                merged_artifacts[k] = v
    merged_artifacts.update(artifacts)

    prev_build = prev_rel.get("build", 0) if isinstance(prev_rel, dict) else 0
    releases = [r for r in existing.get("releases", []) if r.get("version") != ver]
    releases.insert(0, {
        "version": ver,
        "build": max(int(prev_build or 0), int(args.build or 0)),
        "released_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "critical": bool(args.critical),
        "changelog": {
            "ru": args.changelog_ru,
            "en": args.changelog_en,
        },
        "artifacts": merged_artifacts,
    })
    existing["releases"] = releases[: args.keep_last]

    versions_path.write_text(json.dumps(existing, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    mirrors_path = dist / "mirrors.json"
    if not mirrors_path.is_file():
        mirrors_path.write_text(
            json.dumps(
                {
                    "updated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                    "ttl_hours": 12,
                    "mirrors": [
                        {"url": "https://updates.frieren.lol", "priority": 1, "weight": 100, "region": "origin"}
                    ],
                },
                indent=2,
                ensure_ascii=False,
            )
            + "\n",
            encoding="utf-8",
        )
    print(f"Manifest generated at {versions_path} with artifacts: {list(artifacts.keys())}")


if __name__ == "__main__":
    main()
