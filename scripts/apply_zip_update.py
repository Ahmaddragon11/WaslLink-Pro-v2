#!/usr/bin/env python3

import os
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

    candidates = [
        path
        for path in extracted.iterdir()
        if path.is_dir()
        and ((path / "pubspec.yaml").is_file() or (path / "lib").is_dir())
    ]
    if len(candidates) == 1:
        return candidates[0]

    return extracted


def copy_tree(source: Path, destination: Path) -> None:
    destination.mkdir(parents=True, exist_ok=True)
    for item in source.iterdir():
        relative = item.relative_to(source)
        if relative.parts and relative.parts[0] in {".git", ".github", "updates"}:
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
        for info in infos:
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
    copy_tree(root, repository)
    shutil.rmtree(extracted)
    print(root)


if __name__ == "__main__":
    main()
