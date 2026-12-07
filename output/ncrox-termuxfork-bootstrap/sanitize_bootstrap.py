#!/usr/bin/env python3
"""Fail-closed staging for a custom-prefix Termux bootstrap.

The Termux bootstrap builder may include the stock Termux apt source list,
which serves packages compiled for com.termux. Remove all apt source-list
files and leave an empty sources.list until a separately operated, signed
repository for org.ncrox.termuxfork exists. This deliberately means apt
cannot update/install until that repository is configured.
"""
from __future__ import annotations

import argparse
import os
import tempfile
import zipfile
from pathlib import Path

APP_ID = "org.ncrox.termuxfork"
APT_SOURCES = "etc/apt/sources.list"


def canonical(name: str) -> str:
    while name.startswith("./"):
        name = name[2:]
    return name


def sanitize(source: Path, destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    fd, temp_name = tempfile.mkstemp(prefix=".bootstrap-", suffix=".zip", dir=destination.parent)
    os.close(fd)
    temp_path = Path(temp_name)
    try:
        with zipfile.ZipFile(source, "r") as src, zipfile.ZipFile(temp_path, "w") as dst:
            names = set()
            for info in src.infolist():
                name = canonical(info.filename)
                # Remove the stock source list and every source fragment. This
                # prevents accidental use of repositories signed for com.termux.
                if name == APT_SOURCES or name.startswith("etc/apt/sources.list.d/"):
                    continue
                if name == "bin/git":
                    names.add(name)
                dst.writestr(info, src.read(info.filename))
            if "bin/git" not in names:
                raise RuntimeError("bootstrap is missing bin/git; refusing artifact")
            empty = zipfile.ZipInfo(APT_SOURCES, date_time=(1980, 1, 1, 0, 0, 0))
            empty.create_system = 3
            empty.external_attr = (0o100644 << 16)
            empty.compress_type = zipfile.ZIP_DEFLATED
            dst.writestr(empty, b"")
        # Integrity test before atomic replacement.
        with zipfile.ZipFile(temp_path, "r") as check:
            bad_member = check.testzip()
            if bad_member:
                raise RuntimeError(f"corrupt zip member: {bad_member}")
            listed = {canonical(n) for n in check.namelist()}
            if "bin/git" not in listed or APT_SOURCES not in listed:
                raise RuntimeError("required staged files absent")
            if check.read(APT_SOURCES) != b"":
                raise RuntimeError("apt sources are not empty; refusing artifact")
            for name in listed:
                if name.startswith("etc/apt/sources.list.d/"):
                    raise RuntimeError(f"unexpected apt source fragment: {name}")
        os.replace(temp_path, destination)
    finally:
        temp_path.unlink(missing_ok=True)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    sanitize(args.source, args.destination)
    print(f"Staged {args.destination}; app_id={APP_ID}; git present; apt sources deliberately empty")


if __name__ == "__main__":
    main()
