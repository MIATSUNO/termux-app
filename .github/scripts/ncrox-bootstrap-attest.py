#!/usr/bin/env python3
"""Fail-closed verification and provenance attestation for the Ncrox bootstrap."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import subprocess
import tempfile
import zipfile
from pathlib import Path
from typing import Any

APP_ID = "org.ncrox.termuxfork"
ARCH = "aarch64"
PACKAGE_COMMIT = "fb44d31f3445d7efd2cee6dada47aa19401c1329"
PACKAGES_REMOTE = "https://github.com/agnostic-apollo/termux-packages.git"
APT_VARIANT = "apt-android-7"
APT_SOURCES = "etc/apt/sources.list"


def require(condition: bool, message: str) -> None:
    if not condition:
        raise SystemExit(f"Bootstrap attestation refused: {message}")


def strict_object(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result: dict[str, Any] = {}
    for key, value in pairs:
        require(key not in result, f"duplicate JSON key: {key}")
        result[key] = value
    return result


def read_json(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=strict_object)
    except (OSError, json.JSONDecodeError) as exc:
        raise SystemExit(f"Bootstrap attestation refused: cannot read {path}: {exc}") from exc
    require(isinstance(value, dict), f"expected JSON object in {path}")
    return value


def run_git(repo: Path, *args: str) -> str:
    try:
        result = subprocess.run(
            ["git", "-C", str(repo), *args], check=True,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
    except (OSError, subprocess.CalledProcessError) as exc:
        raise SystemExit(f"Bootstrap attestation refused: git {args[0]} failed: {exc}") from exc
    return result.stdout.strip()


def verify_archive(path: Path) -> None:
    require(path.is_file() and path.stat().st_size > 0, "bootstrap ZIP missing or empty")
    try:
        with zipfile.ZipFile(path, "r") as archive:
            infos = archive.infolist()
            names: dict[str, zipfile.ZipInfo] = {}
            for info in infos:
                name = info.filename
                while name.startswith("./"):
                    name = name[2:]
                require(name and not name.startswith("/") and ".." not in name.split("/"),
                        f"unsafe ZIP member path: {info.filename}")
                require(name not in names, f"duplicate ZIP member: {name}")
                names[name] = info
            bad = archive.testzip()
            require(bad is None, f"corrupt ZIP member: {bad}")
            for required in ("bin/git", "bin/bash", APT_SOURCES):
                require(required in names, f"archive missing required member: {required}")
            apt_sources = archive.read(names[APT_SOURCES])
            require(apt_sources == b"", "APT sources.list is not empty")
            fragments = sorted(name for name in names if name.startswith("etc/apt/sources.list.d/"))
            require(not fragments, f"APT source fragments present: {fragments[:5]}")
            for executable in ("bin/git", "bin/bash"):
                data = archive.read(names[executable])
                require(len(data) >= 20 and data[:4] == b"\x7fELF", f"{executable} is not ELF")
                require(data[4] == 2 and data[5] == 1, f"{executable} is not little-endian ELF64")
                machine = int.from_bytes(data[18:20], "little")
                require(machine == 183, f"{executable} ELF machine is {machine}, not AArch64")
    except (OSError, zipfile.BadZipFile, RuntimeError, KeyError) as exc:
        raise SystemExit(f"Bootstrap attestation refused: invalid bootstrap ZIP: {exc}") from exc


def verify_inputs(config_path: Path, workflow_path: Path, properties_path: Path,
                  packages_dir: Path, build_script: Path) -> dict[str, str]:
    config = read_json(config_path)
    require(config.get("app_id") == APP_ID, "config app_id mismatch")
    require(config.get("architecture") == ARCH, "config architecture mismatch")
    package_source = config.get("termux_packages_source")
    require(isinstance(package_source, dict), "missing termux_packages_source config")
    require(package_source.get("repository") == PACKAGES_REMOTE, "package source URL mismatch")
    require(package_source.get("commit") == PACKAGE_COMMIT, "configured package commit mismatch")

    head = run_git(packages_dir, "rev-parse", "HEAD")
    remote = run_git(packages_dir, "remote", "get-url", "origin")
    require(head == PACKAGE_COMMIT, f"checked-out package commit mismatch: {head}")
    require(remote == PACKAGES_REMOTE, f"package source remote mismatch: {remote}")

    properties = properties_path.read_text(encoding="utf-8").splitlines()
    required_properties = (
        f'TERMUX_APP__PACKAGE_NAME="{APP_ID}"',
        'TERMUX_APP_PACKAGE="$TERMUX_APP__PACKAGE_NAME"',
    )
    for line in required_properties:
        require(properties.count(line) == 1, f"expected exactly one build property: {line}")

    workflow = workflow_path.read_text(encoding="utf-8")
    variant_lines = re.findall(r"(?m)^\s*TERMUX_PACKAGE_VARIANT:\s*['\"]?apt-android-7['\"]?\s*$", workflow)
    require(len(variant_lines) == 1, "APK workflow does not declare exactly one apt-android-7 variant")

    command = "./scripts/run-docker.sh ./scripts/build-bootstraps.sh --architectures aarch64 --packages-post-additional git"
    build_text = build_script.read_text(encoding="utf-8")
    require(build_text.count(command) == 1, "pinned bootstrap build command is absent or ambiguous")
    return {"app_id": APP_ID, "architecture": ARCH, "bootstrap_variant": APT_VARIANT,
            "packages_commit": PACKAGE_COMMIT}


def attest(archive: Path, dist: Path, config_path: Path, workflow_path: Path,
           properties_path: Path, packages_dir: Path, build_script: Path) -> str:
    verify_archive(archive)
    facts = verify_inputs(config_path, workflow_path, properties_path, packages_dir, build_script)
    hasher = hashlib.sha256()
    with archive.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            hasher.update(chunk)
    digest = hasher.hexdigest()
    attestation = "".join(f"{key}={value}\n" for key, value in facts.items())
    attestation += "apt_sources=empty\n"
    attestation += f"bootstrap_sha256={digest}\n"
    notes = "\n".join((
        "Bootstrap archive validated from its ZIP contents; not an APK.",
        f"App ID provenance: pinned package build property {APP_ID}.",
        f"Architecture: {ARCH}; bin/git and bin/bash are verified AArch64 ELF files.",
        f"APK integration variant: {APT_VARIANT}, verified from the APK workflow.",
        f"Termux packages source commit: {PACKAGE_COMMIT}, verified in Git and config.",
        "APT sources.list is empty and no sources.list.d fragments are present.",
        f"Bootstrap SHA-256: {digest}",
        "APK: not built or signed by the bootstrap workflow.",
        "",
    ))
    dist.mkdir(parents=True, exist_ok=True)
    outputs = {
        "SHA256SUMS.txt": f"{digest}  bootstrap-aarch64.zip\n",
        "ncrox-bootstrap-prefix-verified.txt": attestation,
        "BUILD-NOTES.txt": notes,
        "build-config.json": config_path.read_text(encoding="utf-8"),
    }
    with tempfile.TemporaryDirectory(prefix=".attest-", dir=dist) as temporary:
        temp_dir = Path(temporary)
        for name, data in outputs.items():
            (temp_dir / name).write_text(data, encoding="utf-8")
        # Publish the attestation last; its presence is the success marker.
        for name in ("SHA256SUMS.txt", "BUILD-NOTES.txt", "build-config.json"):
            os.replace(temp_dir / name, dist / name)
        os.replace(temp_dir / "ncrox-bootstrap-prefix-verified.txt",
                   dist / "ncrox-bootstrap-prefix-verified.txt")
    return digest


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--archive", type=Path, required=True)
    parser.add_argument("--dist", type=Path, required=True)
    parser.add_argument("--config", type=Path, required=True)
    parser.add_argument("--workflow", type=Path, required=True)
    parser.add_argument("--properties", type=Path, required=True)
    parser.add_argument("--packages-dir", type=Path, required=True)
    parser.add_argument("--build-script", type=Path, required=True)
    args = parser.parse_args()
    digest = attest(args.archive, args.dist, args.config, args.workflow,
                    args.properties, args.packages_dir, args.build_script)
    print(f"Verified bootstrap SHA-256: {digest}")


if __name__ == "__main__":
    main()
