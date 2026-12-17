#!/usr/bin/env python3
"""Verifica RELEASE_MANIFEST.json e gli artefatti della release InfinityRemote.

Controlli:
- integrita degli artefatti: esistenza, dimensione e SHA-256;
- metadati APK con aapt2 e firma con apksigner (rifiuto firma debug);
- integrita ZIP portabile, file richiesti e VersionInfo di pc_host_app.exe;
- VersionInfo di installer e redistribuibile VC++ su Windows;
- gate di pubblicazione: la release corrente e verificata solo con APK
  firmato con la chiave ufficiale attesa (non debug);
- --check-apk-signature verifica solo la firma di un APK appena compilato.

Uscita: codice 0 se tutti i controlli passano, 1 altrimenti.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_MANIFEST = ROOT / "RELEASE_MANIFEST.json"
DEFAULT_DIST = ROOT / "dist"

# File che devono essere presenti nel pacchetto portabile 1.9.3 (nomi
# normalizzati con "/"; nello ZIP reale sono separati da "\").
REQUIRED_PORTABLE_FILES = [
    "pc_host_app.exe",
    "ffmpeg.exe",
    "data/app.so",
    "data/icudtl.dat",
    "flutter_windows.dll",
    "concrt140.dll",
    "msvcp140.dll",
    "msvcp140_1.dll",
    "msvcp140_2.dll",
    "vcruntime140.dll",
    "vcruntime140_1.dll",
]

VERSIONINFO_PS1 = r"""$ErrorActionPreference = 'Stop'
$v = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($env:IR_VERIFY_FILE)
$o = [ordered]@{
  ProductName = $v.ProductName
  ProductVersion = $v.ProductVersion
  FileVersion = $v.FileVersion
  FileDescription = $v.FileDescription
  CompanyName = $v.CompanyName
}
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
Write-Output ($o | ConvertTo-Json -Compress)
"""


class Checker:
    def __init__(self) -> None:
        self.checks = 0
        self.failures: list[str] = []

    def ok(self, condition: bool, label: str, detail: str = "") -> bool:
        self.checks += 1
        if condition:
            print(f"PASS  {label}")
        else:
            print(f"FAIL  {label}" + (f" - {detail}" if detail else ""))
            self.failures.append(label)
        return condition

    def fail(self, label: str, detail: str = "") -> None:
        self.checks += 1
        print(f"FAIL  {label}" + (f" - {detail}" if detail else ""))
        self.failures.append(label)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def find_sdk_root() -> Path | None:
    candidates: list[Path] = []
    for env_name in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        value = os.environ.get(env_name)
        if value:
            candidates.append(Path(value))
    local = os.environ.get("LOCALAPPDATA")
    if local:
        candidates.append(Path(local) / "Android" / "Sdk")
    candidates.append(Path.home() / "AppData" / "Local" / "Android" / "Sdk")
    for candidate in candidates:
        if candidate.is_dir():
            return candidate
    return None


def version_key(name: str) -> tuple[int, ...]:
    parts = []
    for piece in name.split("."):
        digits = "".join(ch for ch in piece if ch.isdigit())
        parts.append(int(digits) if digits else 0)
    return tuple(parts)


def find_build_tool(env_name: str, exe_names: tuple[str, ...], sdk_name: str) -> Path | None:
    override = os.environ.get(env_name)
    if override:
        path = Path(override)
        if path.is_file():
            return path
        raise SystemExit(f"{env_name} non trovato: {override}")
    sdk = find_sdk_root()
    if sdk is None:
        return None
    tools_dir = sdk / "build-tools"
    if not tools_dir.is_dir():
        return None
    for version_dir in sorted(tools_dir.iterdir(), key=lambda p: version_key(p.name), reverse=True):
        if not version_dir.is_dir():
            continue
        for exe in exe_names:
            candidate = version_dir / exe
            if candidate.is_file():
                return candidate
    return None


def run_command(command: list[str], timeout: int = 300) -> subprocess.CompletedProcess:
    if os.name == "nt" and Path(command[0]).suffix.lower() in (".bat", ".cmd"):
        command = ["cmd", "/c", *command]
    return subprocess.run(
        command,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
    )


def get_version_info(ps1_path: Path, file_path: Path) -> dict[str, str]:
    env = dict(os.environ)
    env["IR_VERIFY_FILE"] = str(file_path.resolve())
    result = subprocess.run(
        [
            "powershell.exe",
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            str(ps1_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=120,
        env=env,
    )
    if result.returncode != 0:
        raise RuntimeError(f"VersionInfo fallito per {file_path.name}: {result.stderr.strip()}")
    lines = [line.strip() for line in result.stdout.splitlines() if line.strip()]
    if not lines:
        raise RuntimeError(f"VersionInfo vuoto per {file_path.name}")
    data = json.loads(lines[-1])
    return {key: str(value).strip() if value is not None else "" for key, value in data.items()}


def parse_badging(output: str) -> dict:
    info: dict = {}
    for line in output.splitlines():
        if line.startswith("package:"):
            for key in ("name", "versionCode", "versionName"):
                match = re.search(rf"{key}='([^']*)'", line)
                if match:
                    info[key] = match.group(1)
        elif line.startswith("minSdkVersion:") or line.startswith("sdkVersion:"):
            match = re.search(r"(?:min)?SdkVersion:'(\d+)'", line, re.IGNORECASE)
            if match:
                info["sdkVersion"] = int(match.group(1))
        elif line.startswith("targetSdkVersion:"):
            match = re.search(r"targetSdkVersion:'(\d+)'", line)
            if match:
                info["targetSdkVersion"] = int(match.group(1))
        elif line.startswith("application-label:"):
            match = re.search(r"application-label:'([^']*)'", line)
            if match:
                info["label"] = match.group(1)
        elif line.startswith("native-code:"):
            info["native_abis"] = re.findall(r"'([^']+)'", line)
    return info


def parse_certs(output: str) -> dict[str, str]:
    info: dict[str, str] = {}
    for line in output.splitlines():
        line = line.strip()
        if line.startswith("Signer #1 certificate DN:"):
            info["dn"] = line.split(":", 1)[1].strip()
        elif line.startswith("Signer #1 certificate SHA-256 digest:"):
            info["sha256"] = line.split(":", 1)[1].strip().lower()
        elif line.startswith("Signer #1 certificate SHA-1 digest:"):
            info["sha1"] = line.split(":", 1)[1].strip().lower()
    return info


def apk_metadata(check: Checker, apk: Path, aapt2: Path, apksigner: Path) -> dict | None:
    result = run_command([str(aapt2), "dump", "badging", str(apk)])
    if result.returncode != 0:
        check.fail(f"{apk.name}: aapt2 dump badging", result.stderr.strip()[:300])
        return None
    info = parse_badging(result.stdout)
    verify = run_command([str(apksigner), "verify", "--print-certs", str(apk)])
    if verify.returncode != 0:
        detail = (verify.stderr or verify.stdout).strip()[:300]
        check.ok(False, f"{apk.name}: verifica firma APK (apksigner)", detail)
    else:
        check.ok(True, f"{apk.name}: verifica firma APK (apksigner)")
    certs = parse_certs(verify.stdout)
    info.update(certs)
    return info


def classify_signing(info: dict, signing_cfg: dict) -> str:
    dn = info.get("dn", "")
    sha = info.get("sha256", "").lower()
    suffix = signing_cfg.get("forbidden_debug_dn_suffix", "CN=Android Debug")
    forbidden = {value.lower() for value in signing_cfg.get("forbidden_debug_certificates_sha256", [])}
    if dn.endswith(suffix) or sha in forbidden:
        return "debug"
    return "release"


def check_portable(
    check: Checker,
    artifact: dict,
    path: Path,
    ps1_path: Path,
    legacy: bool,
) -> None:
    name = path.name
    metadata = artifact.get("metadata", {})
    if legacy and not any(key in metadata for key in ("entries", "executables", "pc_host_product_version")):
        return
    if not check.ok(zipfile.is_zipfile(path), f"{name}: archivio ZIP valido"):
        return
    with zipfile.ZipFile(path) as archive:
        bad = archive.testzip()
        check.ok(bad is None, f"{name}: integrita contenuto ZIP", f"primo file corrotto: {bad}")
        names = [entry.replace("\\", "/") for entry in archive.namelist()]
        lower_names = {entry.lower() for entry in names}
        if "entries" in metadata:
            check.ok(
                len(names) == metadata["entries"],
                f"{name}: numero entry ZIP = {metadata['entries']}",
                f"trovate {len(names)}",
            )
        if "executables" in metadata:
            for exe in metadata["executables"]:
                check.ok(exe.lower() in lower_names, f"{name}: eseguibile presente: {exe}")
        if "pc_host_product_version" in metadata:
            missing = [req for req in REQUIRED_PORTABLE_FILES if req.lower() not in lower_names]
            check.ok(
                not missing,
                f"{name}: file richiesti presenti",
                "mancano: " + ", ".join(missing),
            )
            host_entry = next((e for e in archive.namelist() if e.replace("\\", "/").lower() == "pc_host_app.exe"), None)
            if host_entry is None:
                check.fail(f"{name}: pc_host_app.exe da estrarre per VersionInfo")
                return
            with tempfile.TemporaryDirectory(prefix="ir_verify_") as tmp:
                extracted = Path(tmp) / "pc_host_app.exe"
                with archive.open(host_entry) as source, extracted.open("wb") as target:
                    shutil.copyfileobj(source, target)
                info = get_version_info(ps1_path, extracted)
            expected = metadata["pc_host_product_version"]
            actual = info.get("ProductVersion", "")
            check.ok(
                actual == expected,
                f"{name}: ProductVersion pc_host_app.exe = {expected}",
                f"trovato '{actual}'",
            )


def check_windows_exe(
    check: Checker,
    artifact: dict,
    path: Path,
    ps1_path: Path,
    legacy: bool,
) -> None:
    name = path.name
    metadata = artifact.get("metadata", {})
    if not any(key in metadata for key in ("product_name", "product_version", "file_description", "file_version")):
        return
    try:
        info = get_version_info(ps1_path, path)
    except RuntimeError as exc:
        check.fail(f"{name}: VersionInfo", str(exc))
        return
    mapping = {
        "product_name": "ProductName",
        "product_version": "ProductVersion",
        "file_description": "FileDescription",
        "file_version": "FileVersion",
    }
    for key, ps_key in mapping.items():
        if key not in metadata:
            continue
        expected = metadata[key]
        actual = info.get(ps_key, "")
        label = f"{name}: {ps_key}"
        if expected == "":
            # I file version possono essere vuoti (es. installer Inno Setup).
            check.ok(True, f"{label} non impostato nel manifest (valore letto: '{actual}')")
        else:
            check.ok(actual == expected, f"{label} = {expected}", f"trovato '{actual}'")
    for key, ps_key in (("company_name", "CompanyName"), ("file_version", "FileVersion")):
        if key in metadata and key != "file_version":
            actual = info.get(ps_key, "")
            check.ok(actual == metadata[key], f"{name}: {ps_key} = {metadata[key]}", f"trovato '{actual}'")


def check_apk(
    check: Checker,
    artifact: dict,
    path: Path,
    aapt2: Path,
    apksigner: Path,
    manifest: dict,
    legacy: bool,
) -> tuple[str, dict] | None:
    name = path.name
    metadata = artifact.get("metadata", {})
    signing_cfg = manifest.get("android_signing", {})
    info = apk_metadata(check, path, aapt2, apksigner)
    if info is None:
        return None

    expected_package = metadata.get("package")
    if expected_package is not None:
        check.ok(
            info.get("name") == expected_package,
            f"{name}: package = {expected_package}",
            f"trovato '{info.get('name')}'",
        )
    if "version_code" in metadata:
        check.ok(
            info.get("versionCode") == str(metadata["version_code"]),
            f"{name}: versionCode = {metadata['version_code']}",
            f"trovato '{info.get('versionCode')}'",
        )
    if "version_name" in metadata:
        check.ok(
            info.get("versionName") == metadata["version_name"],
            f"{name}: versionName = {metadata['version_name']}",
            f"trovato '{info.get('versionName')}'",
        )
    if not legacy:
        for key, info_key in (
            ("min_sdk", "sdkVersion"),
            ("target_sdk", "targetSdkVersion"),
            ("label", "label"),
            ("native_abis", "native_abis"),
        ):
            if key in metadata:
                check.ok(
                    info.get(info_key) == metadata[key],
                    f"{name}: {key} = {metadata[key]}",
                    f"trovato '{info.get(info_key)}'",
                )

    detected = classify_signing(info, signing_cfg)
    declared = metadata.get("signing")
    check.ok(
        declared in ("debug", "release") and declared == detected,
        f"{name}: firma dichiarata '{declared}' coerente con certificato rilevato ('{detected}')",
        f"certificato: {info.get('dn', '?')} / {info.get('sha256', '?')}",
    )

    publishable = metadata.get("publishable")
    check.ok(isinstance(publishable, bool), f"{name}: campo metadata.publishable presente")
    if publishable is True:
        expected_sha = signing_cfg.get("expected_certificate_sha256")
        expected_dn = signing_cfg.get("expected_certificate_dn")
        check.ok(detected == "release", f"{name}: firma non debug per APK pubblicabile", info.get("dn", ""))
        if expected_sha is None:
            check.ok(False, f"{name}: impronta certificato ufficiale attesa", "expected_certificate_sha256 e null")
        else:
            check.ok(
                info.get("sha256", "").lower() == expected_sha.lower(),
                f"{name}: SHA-256 certificato = atteso",
                f"trovato {info.get('sha256')}",
            )
        if expected_dn is not None:
            check.ok(
                info.get("dn") == expected_dn,
                f"{name}: DN certificato = atteso",
                f"trovato {info.get('dn')}",
            )

    current = signing_cfg.get("current_dist_apk", {})
    if current.get("file") == artifact.get("file"):
        check.ok(
            current.get("certificate_dn") == info.get("dn"),
            f"{name}: DN in android_signing.current_dist_apk",
            f"manifest '{current.get('certificate_dn')}' / apk '{info.get('dn')}'",
        )
        check.ok(
            str(current.get("certificate_sha256", "")).lower() == info.get("sha256", "").lower(),
            f"{name}: SHA-256 in android_signing.current_dist_apk",
            f"manifest '{current.get('certificate_sha256')}' / apk '{info.get('sha256')}'",
        )
        check.ok(
            str(current.get("certificate_sha1", "")).lower() == info.get("sha1", "").lower(),
            f"{name}: SHA-1 in android_signing.current_dist_apk",
            f"manifest '{current.get('certificate_sha1')}' / apk '{info.get('sha1')}'",
        )
        check.ok(
            current.get("publishable") is publishable,
            f"{name}: publishable coerente con android_signing.current_dist_apk",
        )

    return detected, info


def check_signing_state(check: Checker, manifest: dict) -> None:
    signing_cfg = manifest.get("android_signing", {})
    expected_sha = signing_cfg.get("expected_certificate_sha256")
    status = signing_cfg.get("status")
    current = signing_cfg.get("current_dist_apk", {})
    if expected_sha is None:
        check.ok(
            status == "blocked",
            "android_signing.status = 'blocked' con expected_certificate_sha256 null",
            f"trovato '{status}'",
        )
        check.ok(
            current.get("publishable") is False,
            "APK corrente dichiarato non pubblicabile (release bloccata)",
        )
    else:
        valid_hex = isinstance(expected_sha, str) and re.fullmatch(r"[0-9a-f]{64}", expected_sha.lower())
        check.ok(bool(valid_hex), "expected_certificate_sha256 e un SHA-256 esadecimale", str(expected_sha))
        check.ok(
            status != "blocked",
            "android_signing.status non bloccato se l'impronta ufficiale e impostata",
            f"trovato '{status}'",
        )
        check.ok(
            current.get("publishable") is True,
            "APK corrente dichiarato pubblicabile con impronta ufficiale impostata",
        )


def manifest_artifact_path(dist_dir: Path, artifact_file: str) -> Path:
    pure = Path(artifact_file)
    if pure.parts and pure.parts[0] == "dist":
        pure = Path(*pure.parts[1:])
    return dist_dir / pure


def verify_manifest(check: Checker, manifest_path: Path, dist_dir: Path, selected: list[str] | None) -> None:
    if not manifest_path.is_file():
        check.fail("manifest presente", str(manifest_path))
        return
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        check.fail("manifest JSON valido", str(exc))
        return
    check.ok(True, f"manifest letto: {manifest_path}")
    check.ok(manifest.get("schema") == 1, "schema manifest = 1", str(manifest.get("schema")))
    if not check.ok(dist_dir.is_dir(), "cartella dist presente", str(dist_dir)):
        return

    aapt2 = None
    apksigner = None
    artifacts = manifest.get("artifacts", [])
    wants_apk = any(a.get("kind") == "android-apk" for a in artifacts)
    if wants_apk:
        aapt2 = find_build_tool("AAPT2", ("aapt2.exe", "aapt2"), "aapt2")
        apksigner = find_build_tool("APKSIGNER", ("apksigner.bat", "apksigner"), "apksigner")
        if check.ok(aapt2 is not None, "aapt2 trovato", "imposta AAPT2 o ANDROID_HOME"):
            pass
        if check.ok(apksigner is not None, "apksigner trovato", "imposta APKSIGNER o ANDROID_HOME"):
            pass

    with tempfile.TemporaryDirectory(prefix="ir_verify_ps_") as tmp:
        ps1_path = Path(tmp) / "versioninfo.ps1"
        ps1_path.write_text(VERSIONINFO_PS1, encoding="utf-8")

        current_apk_publishable: bool | None = None
        current_apk_checked = False
        current_file = manifest.get("android_signing", {}).get("current_dist_apk", {}).get("file")

        for artifact in artifacts:
            artifact_file = artifact.get("file", "")
            name = Path(artifact_file).name
            if selected and name not in selected and artifact_file not in selected:
                continue
            path = manifest_artifact_path(dist_dir, artifact_file)
            legacy = bool(artifact.get("legacy"))
            label = f"artefatto {name}"

            if not check.ok(path.is_file(), f"{label}: presente", str(path)):
                continue
            actual_size = path.stat().st_size
            check.ok(
                actual_size == artifact.get("size"),
                f"{label}: dimensione = {artifact.get('size')}",
                f"trovata {actual_size}",
            )
            actual_sha = sha256_file(path)
            check.ok(
                actual_sha.lower() == str(artifact.get("sha256", "")).lower(),
                f"{label}: SHA-256 uguale al manifest",
                f"trovato {actual_sha}",
            )

            kind = artifact.get("kind")
            if kind == "pc-portable":
                check_portable(check, artifact, path, ps1_path, legacy)
            elif kind in ("pc-installer", "vc-redist"):
                check_windows_exe(check, artifact, path, ps1_path, legacy)
            elif kind == "android-apk":
                if aapt2 is None or apksigner is None:
                    check.fail(f"{label}: verifica metadati e firma APK", "aapt2/apksigner non disponibili")
                    continue
                result = check_apk(check, artifact, path, aapt2, apksigner, manifest, legacy)
                if artifact_file == current_file:
                    current_apk_checked = True
                    if result is not None:
                        _, info = result
                        metadata = artifact.get("metadata", {})
                        current_apk_publishable = metadata.get("publishable") is True
                        signing_cfg = manifest.get("android_signing", {})
                        detected = classify_signing(info, signing_cfg)
                        expected_sha = signing_cfg.get("expected_certificate_sha256")
                        release_ok = (
                            current_apk_publishable
                            and detected == "release"
                            and expected_sha is not None
                            and info.get("sha256", "").lower() == str(expected_sha).lower()
                        )
                        check.ok(
                            release_ok,
                            f"{label}: gate pubblicazione release (APK corrente firmato con chiave ufficiale)",
                            "release bloccata: APK firmato con chiave debug o firma diversa da quella ufficiale attesa",
                        )
            else:
                check.fail(f"{label}: tipo artefatto sconosciuto", str(kind))

        if not selected:
            if not current_apk_checked:
                check.fail(
                    "APK corrente indicato in android_signing.current_dist_apk verificato",
                    f"file '{current_file}' non presente tra gli artefatti",
                )
            check_signing_state(check, manifest)


def check_apk_signature(check: Checker, apk: Path, manifest_path: Path) -> None:
    if not check.ok(manifest_path.is_file(), "manifest presente", str(manifest_path)):
        return
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        check.fail("manifest JSON valido", str(exc))
        return
    signing_cfg = manifest.get("android_signing", {})
    expected_sha = signing_cfg.get("expected_certificate_sha256")
    expected_dn = signing_cfg.get("expected_certificate_dn")
    status = signing_cfg.get("status")

    if not check.ok(apk.is_file(), "APK da verificare presente", str(apk)):
        return
    apksigner = find_build_tool("APKSIGNER", ("apksigner.bat", "apksigner"), "apksigner")
    if not check.ok(apksigner is not None, "apksigner trovato", "imposta APKSIGNER o ANDROID_HOME"):
        return

    verify = run_command([str(apksigner), "verify", "--print-certs", str(apk)])
    if verify.returncode != 0:
        detail = (verify.stderr or verify.stdout).strip()[:400]
        check.ok(False, "verifica firma APK (apksigner)", detail)
        return
    check.ok(True, "verifica firma APK (apksigner)")
    certs = parse_certs(verify.stdout)
    detected = classify_signing(certs, signing_cfg)
    check.ok(
        detected == "release",
        "certificato non e la chiave debug Android",
        f"DN: {certs.get('dn', '?')}",
    )
    if expected_sha is None:
        check.fail(
            "impronta certificato ufficiale impostata in RELEASE_MANIFEST.json",
            f"expected_certificate_sha256 e null (status '{status}'): release bloccata, APK non pubblicabile",
        )
    else:
        check.ok(
            certs.get("sha256", "").lower() == expected_sha.lower(),
            "SHA-256 certificato uguale a expected_certificate_sha256",
            f"trovato {certs.get('sha256', '?')}",
        )
        if expected_dn is not None:
            check.ok(
                certs.get("dn") == expected_dn,
                "DN certificato uguale a expected_certificate_dn",
                f"trovato {certs.get('dn', '?')}",
            )


def main() -> int:
    parser = argparse.ArgumentParser(description="Verifica release InfinityRemote rispetto a RELEASE_MANIFEST.json")
    parser.add_argument("--manifest", type=Path, default=DEFAULT_MANIFEST, help="percorso del manifest")
    parser.add_argument("--dist", type=Path, default=DEFAULT_DIST, help="cartella degli artefatti")
    parser.add_argument(
        "--artifact",
        action="append",
        default=None,
        help="verifica solo l'artefatto indicato (nome file o percorso nel manifest); ripetibile",
    )
    parser.add_argument(
        "--check-apk-signature",
        type=Path,
        default=None,
        help="verifica solo la firma di un APK (es. appena compilato) contro il manifest",
    )
    args = parser.parse_args()

    check = Checker()
    if args.check_apk_signature is not None:
        check_apk_signature(check, args.check_apk_signature, args.manifest)
    else:
        verify_manifest(check, args.manifest, args.dist, args.artifact)

    print()
    print(f"Controlli: {check.checks} - falliti: {len(check.failures)}")
    if check.failures:
        print("Esito: VERIFICA FALLITA")
        return 1
    print("Esito: VERIFICA SUPERATA")
    return 0


if __name__ == "__main__":
    sys.exit(main())
