#!/usr/bin/env python3

import os
import json
import shutil
import stat
import sys
import zipfile
from pathlib import Path


MAX_TOTAL_SIZE = 1024 * 1024 * 1024
MAX_FILE_SIZE = 256 * 1024 * 1024
MAX_ENTRIES = 50_000


def fail(message: str) -> None:
    print(f"::error::{message}", file=sys.stderr)
    raise SystemExit(1)


def safe_relative_path(name: str) -> Path:
    path = Path(name.replace("\\", "/"))
    if path.is_absolute() or ".." in path.parts:
        fail(f"Unsafe path in ZIP archive: {name}")
    return path


def project_root(extracted: Path) -> Path:
    if (extracted / "pubspec.yaml").is_file():
        return extracted

    candidates = []
    for pubspec in extracted.rglob("pubspec.yaml"):
        candidates.append(pubspec.parent)
    if len(candidates) == 1:
        return candidates[0]

    if len(candidates) > 1:
        fail("ZIP contains multiple Flutter projects; include exactly one pubspec.yaml")

    return extracted


def copy_tree(source: Path, destination: Path) -> None:
    destination.mkdir(parents=True, exist_ok=True)
    protected = {
        ".git",
        ".github",
        "updates",
        "build",
        ".dart_tool",
        ".gradle",
        "node_modules",
        "__pycache__",
    }
    for item in source.iterdir():
        relative = item.relative_to(source)
        if relative.parts and relative.parts[0] in protected:
            continue

        target = destination / relative
        if item.is_symlink():
            fail(f"Symbolic links are not allowed in updates: {relative}")
        if item.is_dir():
            copy_tree(item, target)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            if target.is_dir():
                shutil.rmtree(target)
            shutil.copy2(item, target)


def apply_manifest(root: Path, repository: Path) -> None:
    manifest = root / "update_manifest.json"
    if not manifest.is_file():
        return

    try:
        data = json.loads(manifest.read_text(encoding="utf-8"))
    except (json.JSONDecodeError, UnicodeDecodeError) as exc:
        fail(f"Invalid update_manifest.json: {exc}")

    for name in data.get("delete", []):
        if not isinstance(name, str):
            fail("update_manifest.json 'delete' entries must be strings")
        relative = safe_relative_path(name)
        if relative.parts and relative.parts[0] in {".git", ".github", "updates"}:
            fail(f"Manifest cannot delete protected path: {name}")
        target = repository / relative
        if target.is_dir():
            shutil.rmtree(target)
        elif target.is_file() or target.is_symlink():
            target.unlink()


def apply_compatibility_fixes(repository: Path) -> None:
    network_engine = repository / "lib" / "core" / "network_engine.dart"
    if not network_engine.is_file():
        return

    source = network_engine.read_text(encoding="utf-8")
    old = (
        "      final trustToken = (roleHint != null ? "
        "config.savedPeers[roleHint]?['token'] : null) ??\n"
        "          config.trustedPeerToken ??\n"
        "          '';\n"
    )
    new = (
        "      String trustToken = config.trustedPeerToken ?? '';\n"
        "      if (roleHint != null) {\n"
        "        final savedPeer = config.savedPeers[roleHint];\n"
        "        trustToken = savedPeer?['token']?.toString() ?? trustToken;\n"
        "      }\n"
    )
    if old in source:
        network_engine.write_text(source.replace(old, new), encoding="utf-8")


def main() -> None:
    if len(sys.argv) != 3:
        fail("Usage: apply_zip_update.py <repository-root> <update.zip>")

    repository = Path(sys.argv[1]).resolve()
    archive = Path(sys.argv[2]).resolve()

    if not archive.is_file():
        fail(f"Update ZIP not found: {archive}")
    if not (repository / ".git").exists():
        fail(f"Not a Git repository: {repository}")

    with zipfile.ZipFile(archive) as bundle:
        infos = bundle.infolist()
        if len(infos) > MAX_ENTRIES:
            fail(f"Update contains too many entries ({len(infos)})")

        total_size = 0
        seen_names = set()
        for info in infos:
            relative_name = safe_relative_path(info.filename).as_posix()
            if relative_name in seen_names:
                fail(f"Duplicate ZIP entry: {info.filename}")
            seen_names.add(relative_name)

            mode = (info.external_attr >> 16) & 0xFFFF
            if stat.S_ISLNK(mode):
                fail(f"Symbolic links are not allowed in updates: {info.filename}")

            if info.file_size > MAX_FILE_SIZE:
                fail(f"File exceeds 256 MB: {info.filename}")
            total_size += info.file_size
            if total_size > MAX_TOTAL_SIZE:
                fail("Update ZIP exceeds the 1 GB size limit")

            safe_relative_path(info.filename)

        extracted = repository / ".zip-update-temp"
        if extracted.exists():
            shutil.rmtree(extracted)
        extracted.mkdir()

        for info in infos:
            if info.is_dir():
                continue
            relative = safe_relative_path(info.filename)
            target = extracted / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            with bundle.open(info) as source, open(target, "wb") as output:
                shutil.copyfileobj(source, output)

    root = project_root(extracted)
    apply_manifest(root, repository)
    copy_tree(root, repository)
    apply_compatibility_fixes(repository)
    manifest = repository / "update_manifest.json"
    if manifest.is_file():
        manifest.unlink()
    shutil.rmtree(extracted)
    print(root)


if __name__ == "__main__":
    main()
