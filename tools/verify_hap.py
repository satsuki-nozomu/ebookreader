#!/usr/bin/env python3
"""Deterministic verification of the real built HAP and project identity."""
from __future__ import annotations

import hashlib
import json
import struct
import zipfile
from pathlib import Path
import io
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
ORIGINAL = ROOT / "entry/build/default/outputs/default/entry-default-unsigned.hap"
FINAL = ROOT / "dist/ebookreader-entry-default-unsigned.hap"


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    return sha256_bytes(path.read_bytes())


def png_size(data: bytes) -> list[int]:
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
    width, height = struct.unpack(">II", data[16:24])
    return [width, height]


def main() -> None:
    checks: dict[str, bool] = {}
    details: dict[str, object] = {}
    assert ORIGINAL.is_file(), f"missing original build output: {ORIGINAL}"
    assert FINAL.is_file(), f"missing final deliverable: {FINAL}"
    original_bytes = ORIGINAL.read_bytes()
    final_bytes = FINAL.read_bytes()
    checks["original_equals_final"] = original_bytes == final_bytes
    details["original_path"] = str(ORIGINAL)
    details["original_size"] = len(original_bytes)
    details["original_sha256"] = sha256_bytes(original_bytes)
    details["final_path"] = str(FINAL)
    details["final_size"] = len(final_bytes)
    details["final_sha256"] = sha256_bytes(final_bytes)
    checks["final_nonempty"] = len(final_bytes) > 0

    with zipfile.ZipFile(FINAL) as archive:
        checks["zip_integrity"] = archive.testzip() is None
        names = archive.namelist()
        details["entry_count"] = len(names)
        details["entries"] = names
        checks["has_abc"] = "ets/modules.abc" in names and archive.getinfo("ets/modules.abc").file_size > 0
        checks["has_icon_in_hap"] = "resources/base/media/app_icon.png" in names
        icon_bytes = archive.read("resources/base/media/app_icon.png")
        source_icon = (ROOT / "entry/src/main/resources/base/media/app_icon.png").read_bytes()
        details["icon_sha256_in_hap"] = sha256_bytes(icon_bytes)
        details["icon_size_in_hap"] = list(png_size(icon_bytes))
        checks["hap_icon_is_square_png"] = (
            png_size(icon_bytes)[0] == png_size(icon_bytes)[1] and png_size(icon_bytes)[0] >= 512
        )
        # The SDK resource compiler (restool) re-encodes/optimizes the launcher
        # icon to 512x512 in the HAP. Verify it is derived from our 1024 icon by
        # comparing it against an independent 512 bicubic downsample.
        packaged = np.asarray(Image.open(io.BytesIO(icon_bytes)).convert("RGBA")).astype(np.int16)
        expected = np.asarray(Image.open(io.BytesIO(source_icon)).convert("RGBA").resize(
            (packaged.shape[1], packaged.shape[0]), Image.Resampling.BICUBIC)).astype(np.int16)
        icon_mean_abs_diff = float(np.abs(packaged - expected).mean())
        details["hap_icon_vs_source_downsample_mean_abs_diff"] = round(icon_mean_abs_diff, 4)
        checks["hap_icon_derived_from_attachment_source"] = icon_mean_abs_diff <= 3.0
        checks["source_app_icon_is_1024_square"] = png_size(source_icon) == [1024, 1024]
        source_start_icon = (ROOT / "entry/src/main/resources/base/media/startIcon.png").read_bytes()
        checks["start_icon_is_source_1024_png"] = (
            archive.read("resources/base/media/startIcon.png") == source_start_icon
            and png_size(source_start_icon) == [1024, 1024]
        )
        raw_names = [n for n in names if n.startswith("resources/rawfile/")]
        details["rawfile_entries"] = raw_names
        checks["has_encoding_tables"] = all(
            f"resources/rawfile/{name}" in names
            for name in [
                "unicode_to_gbk.bin", "gbk_to_unicode.bin", "unicode_to_gb18030_2.bin",
                "gb18030_2_to_unicode.bin", "gb18030_ranges.json",
            ]
        )
        checks["has_manual_epub_rawfile"] = "resources/rawfile/manual_shizhi_zhibei.epub" in names
        manual_in_hap = archive.read("resources/rawfile/manual_shizhi_zhibei.epub")
        manual_report = json.loads((ROOT / "docs/MANUAL_EPUB_REPORT.json").read_text(encoding="utf-8"))
        manual_source = (ROOT / "entry/src/main/resources/rawfile/manual_shizhi_zhibei.epub").read_bytes()
        checks["manual_epub_matches_source_and_report"] = (
            manual_in_hap == manual_source and sha256_bytes(manual_in_hap) == manual_report["sha256"]
        )
        manifest = json.loads(archive.read("module.json"))
        app = manifest["app"]
        module = manifest["module"]
        details["manifest_app"] = {k: app.get(k) for k in [
            "bundleName", "label", "icon", "versionName", "versionCode", "minAPIVersion",
            "targetAPIVersion", "compileSdkVersion", "debug", "buildMode",
        ]}
        details["manifest_module"] = {
            "name": module.get("name"),
            "mainElement": module.get("mainElement"),
            "abilities": module.get("abilities"),
            "requestPermissions": module.get("requestPermissions", []),
        }
        checks["bundle_name"] = app.get("bundleName") == "com.example.ebookreader"
        checks["version_is_1_4_1"] = app.get("versionName") == "1.4.1" and app.get("versionCode") == 1000403
        checks["module_name"] = module.get("name") == "entry"
        checks["app_label_ref"] = app.get("label") == "$string:app_name"
        checks["app_icon_ref"] = app.get("icon") == "$media:app_icon"
        checks["ability_label_ref"] = module["abilities"][0].get("label") == "$string:app_name"
        checks["ability_icon_ref"] = module["abilities"][0].get("icon") == "$media:app_icon"
        checks["min_api_12"] = app.get("minAPIVersion") == 50000012
        checks["target_api_at_least_12"] = app.get("targetAPIVersion", 0) >= 50000012
        checks["release_not_debug"] = app.get("debug") is False and app.get("buildMode") == "release"
        checks["no_permissions"] = not module.get("requestPermissions")
        index = archive.read("resources.index")
        checks["compiled_name_present"] = "みゃー姉".encode("utf-8") in index
        checks["compiled_app_name_key_present"] = b"app_name" in index
        checks["no_signature_entries"] = not any(
            n.startswith("META-INF/") or n.endswith(".sig") or n.endswith(".p7b") for n in names
        )
        details["signature_status"] = "unsigned" if checks["no_signature_entries"] else "contains-signature-artifacts"

    # Source-level identity/resource assertions.
    app_json = json.loads((ROOT / "AppScope/app.json5").read_text(encoding="utf-8"))
    module_json = json.loads((ROOT / "entry/src/main/module.json5").read_text(encoding="utf-8"))
    app_strings = json.loads((ROOT / "AppScope/resources/base/element/string.json").read_text(encoding="utf-8"))
    entry_strings = json.loads((ROOT / "entry/src/main/resources/base/element/string.json").read_text(encoding="utf-8"))
    checks["source_app_identity"] = (
        app_json["app"]["bundleName"] == "com.example.ebookreader"
        and app_json["app"]["label"] == "$string:app_name"
        and app_json["app"]["icon"] == "$media:app_icon"
    )
    checks["source_app_name"] = any(s["name"] == "app_name" and s["value"] == "みゃー姉" for s in app_strings["string"])
    checks["source_entry_app_name"] = any(
        s["name"] == "app_name" and s["value"] == "みゃー姉" for s in entry_strings["string"]
    )
    checks["source_module_identity"] = (
        module_json["module"]["name"] == "entry"
        and module_json["module"]["abilities"][0]["label"] == "$string:app_name"
        and module_json["module"]["abilities"][0]["icon"] == "$media:app_icon"
        and "requestPermissions" not in module_json["module"]
    )
    source_icon_sha = sha256_file(ROOT / "entry/src/main/resources/base/media/app_icon.png")
    details["source_icon_sha256"] = source_icon_sha
    details["icon_report"] = json.loads((ROOT / "docs/ICON_REPORT.json").read_text(encoding="utf-8"))
    checks["icon_source_hash_matches_prompt"] = (
        details["icon_report"]["source"]["sha256"]
        == "b364aa87b37e446b2d13cb33499fbfc99362789ba81a04b81e61a1d81e9e1430"
    )
    pages = json.loads((ROOT / "entry/src/main/resources/base/profile/main_pages.json").read_text(encoding="utf-8"))
    details["pages"] = pages["src"]
    checks["all_required_pages_registered"] = all(
        p in pages["src"] for p in [
            "pages/Index", "pages/Reader", "pages/Search", "pages/Settings",
            "pages/ReadingStats", "pages/ConversionCenter", "pages/SplitDocument",
        ]
    )
    details["checks"] = checks
    details["passed"] = all(checks.values())
    details["passed_count"] = sum(1 for value in checks.values() if value)
    details["check_count"] = len(checks)
    out = ROOT / "docs" / "HAP_VERIFY.json"
    out.write_text(json.dumps(details, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    for name, ok in checks.items():
        print(("PASS" if ok else "FAIL"), name)
    print(f"VERIFY_RESULT {'PASS' if details['passed'] else 'FAIL'} ({details['passed_count']}/{details['check_count']})")
    print(f"FINAL_SHA256 {details['final_sha256']}")
    if not details["passed"]:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
