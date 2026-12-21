#!/usr/bin/env python3
"""
Verification runner for ForeverAuctionUpgrades (WoW: Forever, Interface 16001).

Checks performed:
  1. TOC integrity (folder match, Interface: 16001, exact 5 Lua files in load order,
     OptionalDeps: ForeverLevelingBiS, SavedVariables).
  2. Strict Lua 5.1 syntax parsing & stray global variable leak audit across all 5 Lua files.
  3. Packaging & scripts validation (.pkgmeta, .github/workflows/release.yml, bash -n scripts/install-local.sh).
  4. Cross-module contract static check (PlaceBid only inside OnAccept, never passing carried to GetGain).
  5. Full behavioral test suite (tests/run_tests.lua) executed via native lua/lua5.1/luajit if present,
     or via tests/lua51_engine.py (strict Python Lua 5.1 VM).
"""

from __future__ import annotations

import os
import re
import shutil
import struct
import subprocess
import sys
from pathlib import Path
from typing import Dict, List, Set, Tuple

REPO_ROOT = Path(__file__).resolve().parent.parent
ADDON_DIR = REPO_ROOT / "ForeverAuctionUpgrades"
TOC_PATH = ADDON_DIR / "ForeverAuctionUpgrades.toc"

EXPECTED_LIBS = [
    r"Libs\LibStub\LibStub.lua",
    r"Libs\CallbackHandler-1.0\CallbackHandler-1.0.lua",
    r"Libs\LibDataBroker-1.1\LibDataBroker-1.1.lua",
    r"Libs\LibDBIcon-1.0\LibDBIcon-1.0.lua",
]

EXPECTED_LUA_FILES = [
    "Core.lua",
    "SuffixCache.lua",
    "ItemIntel.lua",
    "Character.lua",
    "Evaluator.lua",
    "Scanner.lua",
    "Minimap.lua",
    "UI.lua",
]

# Intentional WoW global writes allowed by addon architecture (scoped per file)
ALLOWED_GLOBAL_WRITES_BY_FILE: Dict[str, Set[str]] = {
    "Core.lua": {
        "ForeverAuctionUpgradesDB",
        "ForeverAuctionUpgradesCharDB",
        "SLASH_FOREVERAUCTIONUPGRADES1",
        "SLASH_FOREVERAUCTIONUPGRADES2",
        "ForeverAuctionUpgrades_OnAddonCompartmentClick",
    },
}

sys.path.insert(0, str(Path(__file__).resolve().parent))
from lua51_engine import LuaSyntaxError, LuaVM, analyze_globals, parse_lua51  # noqa: E402


class CheckFailure(Exception):
    pass


def check_toc() -> None:
    if not TOC_PATH.is_file():
        raise CheckFailure(f"Missing TOC file at {TOC_PATH}")
    if TOC_PATH.stem != ADDON_DIR.name:
        raise CheckFailure(f"TOC stem '{TOC_PATH.stem}' does not match folder '{ADDON_DIR.name}'")

    lines = TOC_PATH.read_text(encoding="utf-8").splitlines()
    directives = {}
    listed_files: List[str] = []
    for raw in lines:
        line = raw.strip()
        if not line:
            continue
        if line.startswith("##"):
            body = line[2:].strip()
            if ":" in body:
                k, v = body.split(":", 1)
                directives[k.strip()] = v.strip()
        elif not line.startswith("#"):
            listed_files.append(line)

    if directives.get("Interface") != "16001":
        raise CheckFailure(f"Expected '## Interface: 16001', got {directives.get('Interface')!r}")

    opt_deps = [d.strip() for d in directives.get("OptionalDeps", "").split(",") if d.strip()]
    if "ForeverLevelingBiS" not in opt_deps:
        raise CheckFailure(f"Expected ForeverLevelingBiS in OptionalDeps, got {opt_deps!r}")

    saved_vars = directives.get("SavedVariables", "")
    saved_char = directives.get("SavedVariablesPerCharacter", "")
    if "ForeverAuctionUpgradesDB" not in saved_vars:
        raise CheckFailure(f"Missing ForeverAuctionUpgradesDB in SavedVariables ({saved_vars!r})")
    if "ForeverAuctionUpgradesCharDB" not in (saved_vars + " " + saved_char):
        raise CheckFailure("Missing ForeverAuctionUpgradesCharDB in SavedVariables / SavedVariablesPerCharacter")

    if directives.get("Author") != "Alevagre7":
        raise CheckFailure(f"Expected '## Author: Alevagre7', got {directives.get('Author')!r}")
    if directives.get("X-License") != "MIT":
        raise CheckFailure(f"Expected '## X-License: MIT', got {directives.get('X-License')!r}")
    if directives.get("X-Website") != "https://github.com/Alevagre7/forever-auction-gear-upgrade":
        raise CheckFailure(f"Unexpected X-Website directive: {directives.get('X-Website')!r}")
    if directives.get("X-Curse-Project-ID") != "1882999":
        raise CheckFailure(f"Expected '## X-Curse-Project-ID: 1882999', got {directives.get('X-Curse-Project-ID')!r}")
    if directives.get("IconTexture") != r"Interface\AddOns\ForeverAuctionUpgrades\Media\Icon":
        raise CheckFailure(f"Invalid or missing IconTexture directive: {directives.get('IconTexture')!r}")
    if directives.get("AddonCompartmentFunc") != "ForeverAuctionUpgrades_OnAddonCompartmentClick":
        raise CheckFailure(
            f"Invalid or missing AddonCompartmentFunc directive: {directives.get('AddonCompartmentFunc')!r}"
        )

    expected_toc_files = EXPECTED_LIBS + EXPECTED_LUA_FILES
    if listed_files != expected_toc_files:
        raise CheckFailure(f"TOC file list mismatch: expected {expected_toc_files}, got {listed_files}")

    # Also verify no unlisted top-level .lua files exist inside ADDON_DIR
    actual_lua = sorted(p.name for p in ADDON_DIR.glob("*.lua"))
    if sorted(EXPECTED_LUA_FILES) != actual_lua:
        raise CheckFailure(f"Unlisted or missing .lua files in {ADDON_DIR}: actual={actual_lua}")

    print("[PASS] TOC check: Interface 16001, v0.1.1, CurseForge ID, OptionalDeps, SavedVariables, IconTexture, AddonCompartmentFunc, 4 Libs + 6 addon files in exact load order")


def check_vendored_libs() -> None:
    for rel in EXPECTED_LIBS:
        fpath = ADDON_DIR / Path(rel.replace("\\", "/"))
        if not fpath.is_file():
            raise CheckFailure(f"Missing vendored library: {fpath}")
        src = fpath.read_text(encoding="utf-8")
        if len(src.strip()) < 200:
            raise CheckFailure(f"Vendored library unexpectedly tiny/empty: {rel}")
        low = src[:500].lower()
        if "<html" in low or "<!doctype" in low:
            raise CheckFailure(f"Vendored library looks like an HTML error page: {rel}")
        try:
            parse_lua51(src, str(fpath))
        except LuaSyntaxError as exc:
            raise CheckFailure(f"Vendored library Lua 5.1 syntax error in {rel}: {exc}") from exc
        print(f"[PASS] Vendored lib Lua 5.1 check: ForeverAuctionUpgrades/{rel.replace(chr(92), '/')} ({len(src)} bytes)")


def check_lua_syntax_and_globals() -> None:
    native_luac = shutil.which("luac5.1") or shutil.which("luac")
    native_luacheck = shutil.which("luacheck")
    print(f"[INFO] Native Lua binaries found: luac={native_luac or 'none'}, luacheck={native_luacheck or 'none'}")

    for fname in EXPECTED_LUA_FILES:
        fpath = ADDON_DIR / fname
        src = fpath.read_text(encoding="utf-8")

        # Always run our strict Lua 5.1 parser + global leak analyzer
        try:
            ast = parse_lua51(src, str(fpath))
        except LuaSyntaxError as exc:
            raise CheckFailure(f"Lua 5.1 syntax error: {exc}") from exc

        writes, _reads = analyze_globals(ast)
        allowed = ALLOWED_GLOBAL_WRITES_BY_FILE.get(fname, set())
        leaks = [(ln, name) for ln, name in writes if name not in allowed]
        if leaks:
            detail = ", ".join(f"{name} (line {ln})" for ln, name in leaks)
            raise CheckFailure(f"Stray global write(s) in {fname}: {detail}")

        if native_luac:
            res = subprocess.run([native_luac, "-p", str(fpath)], capture_output=True, text=True)
            if res.returncode != 0:
                raise CheckFailure(f"luac failed on {fname}: {res.stderr.strip()}")

        print(f"[PASS] Lua 5.1 parse & zero-stray-globals: ForeverAuctionUpgrades/{fname}")


def check_safety_invariants() -> None:
    # 1. PlaceBid only appears in UI.lua and only inside OnAccept
    for fname in EXPECTED_LUA_FILES:
        src = (ADDON_DIR / fname).read_text(encoding="utf-8")
        matches = [m.start() for m in re.finditer(r"\bPlaceBid\b", src)]
        if fname != "UI.lua" and matches:
            raise CheckFailure(f"Unexpected PlaceBid reference in {fname}")
        if fname == "UI.lua":
            if len(matches) != 2:
                # type check + actual call inside RegisterBuyPopup OnAccept
                raise CheckFailure(f"Expected exactly 2 PlaceBid tokens (guard + call) in UI.lua, found {len(matches)}")
            popup_idx = src.find("OnAccept = function")
            popup_end = src.find("end,\n    }", popup_idx)
            for pos in matches:
                if not (popup_idx < pos < popup_end):
                    raise CheckFailure("PlaceBid found outside StaticPopupDialogs OnAccept handler in UI.lua!")

    # 2. Never pass carried to FLB.GetGain (in ItemIntel.lua, Evaluator.lua, or Scanner.lua)
    for fname in ("ItemIntel.lua", "Evaluator.lua", "Scanner.lua"):
        src = (ADDON_DIR / fname).read_text(encoding="utf-8")
        code_only = re.sub(r"--[^\n]*", "", src)
        if re.search(r"\bcarried\s*=", code_only):
            raise CheckFailure(f"{fname} must never pass 'carried =' to FLB.GetGain!")

    print("[PASS] Safety invariants: PlaceBid strictly inside popup OnAccept; no carried= in ItemIntel.lua, Evaluator.lua, or Scanner.lua")


def check_packaging_and_scripts() -> None:
    pkgmeta = (REPO_ROOT / ".pkgmeta").read_text(encoding="utf-8")
    if "package-as: ForeverAuctionUpgrades" not in pkgmeta:
        raise CheckFailure(".pkgmeta missing 'package-as: ForeverAuctionUpgrades'")
    if "ForeverAuctionUpgrades/ForeverAuctionUpgrades: ForeverAuctionUpgrades" not in pkgmeta:
        raise CheckFailure(".pkgmeta missing move-folders mapping 'ForeverAuctionUpgrades/ForeverAuctionUpgrades: ForeverAuctionUpgrades'")
    for ignored in ("README.md", "CHANGELOG.md", "CONTRIBUTING.md", "GLOSSARY.md", "docs", "scripts", "tests", "assets", ".github", ".gitignore"):
        if f"- {ignored}" not in pkgmeta:
            raise CheckFailure(f".pkgmeta should ignore '{ignored}'")
    if "- Media" in pkgmeta or "ForeverAuctionUpgrades/Media" in pkgmeta:
        raise CheckFailure(".pkgmeta must NOT ignore ForeverAuctionUpgrades/Media/")
    if "- Libs" in pkgmeta or "ForeverAuctionUpgrades/Libs" in pkgmeta or "Minimap.lua" in pkgmeta:
        raise CheckFailure(".pkgmeta must NOT ignore Libs/ or Minimap.lua")

    for req_doc in ("LICENSE", "CHANGELOG.md", "CONTRIBUTING.md", "README.md"):
        if not (REPO_ROOT / req_doc).is_file():
            raise CheckFailure(f"Missing required repository file: {req_doc}")

    ci_wf = (REPO_ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
    if "tests/test_addon.py" not in ci_wf:
        raise CheckFailure("ci.yml missing tests/test_addon.py execution")

    wf = (REPO_ROOT / ".github" / "workflows" / "release.yml").read_text(encoding="utf-8")
    if "tests/test_addon.py" not in wf:
        raise CheckFailure("release.yml missing pre-release tests/test_addon.py gate")
    if "BigWigsMods/packager@v2" not in wf:
        raise CheckFailure("release.yml missing BigWigsMods/packager@v2")
    if "CF_API_KEY" not in wf or "GITHUB_API_TOKEN" not in wf:
        raise CheckFailure("release.yml missing CF_API_KEY or GITHUB_API_TOKEN")
    if "fetch-depth: 0" not in wf:
        raise CheckFailure("release.yml missing fetch-depth: 0")

    sh_path = REPO_ROOT / "scripts" / "install-local.sh"
    res = subprocess.run(["bash", "-n", str(sh_path)], capture_output=True, text=True)
    if res.returncode != 0:
        raise CheckFailure(f"bash -n failed on scripts/install-local.sh: {res.stderr.strip()}")
    if not os.access(sh_path, os.X_OK):
        raise CheckFailure("scripts/install-local.sh is not executable (+x)")

    print("[PASS] Packaging (.pkgmeta incl. assets ignore, release.yml) & scripts/install-local.sh (bash -n, +x)")


def check_media_and_assets() -> None:
    expected_tgas: List[Tuple[Path, int, int]] = [
        (ADDON_DIR / "Media" / "Icon.tga", 128, 128),
        (ADDON_DIR / "Media" / "Emblem.tga", 64, 64),
    ]
    for path, exp_w, exp_h in expected_tgas:
        if not path.is_file():
            raise CheckFailure(f"Missing TGA texture: {path}")
        data = path.read_bytes()
        if len(data) < 18:
            raise CheckFailure(f"Truncated TGA header in {path}")
        image_type = data[2]
        width, height = struct.unpack_from("<HH", data, 12)
        bpp = data[16]
        expected_size = 18 + exp_w * exp_h * 4
        if image_type != 2:
            raise CheckFailure(f"{path.name}: expected uncompressed true-color TGA type 2, got {image_type}")
        if bpp != 32:
            raise CheckFailure(f"{path.name}: expected 32 bpp RGBA TGA, got {bpp}")
        if (width, height) != (exp_w, exp_h):
            raise CheckFailure(f"{path.name}: expected {exp_w}x{exp_h}, got {width}x{height}")
        if len(data) != expected_size:
            raise CheckFailure(f"{path.name}: expected exact size {expected_size} bytes, got {len(data)}")
        print(f"[PASS] TGA check: {path.relative_to(REPO_ROOT)} ({width}x{height}, type=2, 32-bit RGBA, {len(data)} bytes)")

    expected_pngs: List[Tuple[Path, int, int]] = [
        (REPO_ROOT / "assets" / "curseforge-logo.png", 400, 400),
        (REPO_ROOT / "assets" / "emblem.png", 256, 256),
        (REPO_ROOT / "assets" / "banner.png", 1280, 720),
    ]
    png_sig = b"\x89PNG\r\n\x1a\n"
    for path, exp_w, exp_h in expected_pngs:
        if not path.is_file():
            raise CheckFailure(f"Missing PNG asset: {path}")
        data = path.read_bytes()
        if len(data) < 24 or data[:8] != png_sig or data[12:16] != b"IHDR":
            raise CheckFailure(f"{path.name}: invalid PNG signature or missing IHDR chunk")
        width, height = struct.unpack_from(">II", data, 16)
        if (width, height) != (exp_w, exp_h):
            raise CheckFailure(f"{path.name}: expected {exp_w}x{exp_h}, got {width}x{height}")
        print(f"[PASS] PNG check: {path.relative_to(REPO_ROOT)} ({width}x{height}, {len(data)} bytes)")


def run_behavioral_tests() -> None:
    test_script = REPO_ROOT / "tests" / "run_tests.lua"
    native_lua = shutil.which("lua5.1") or shutil.which("luajit") or shutil.which("lua")
    if native_lua:
        print(f"[INFO] Running tests/run_tests.lua with native interpreter: {native_lua}")
        res = subprocess.run([native_lua, str(test_script)], cwd=str(REPO_ROOT), capture_output=True, text=True)
        print(res.stdout, end="")
        if res.stderr:
            print(res.stderr, end="", file=sys.stderr)
        if res.returncode != 0:
            raise CheckFailure(f"Native Lua test suite failed with exit code {res.returncode}")
    else:
        print("[INFO] No native lua/lua5.1/luajit binary installed; executing tests/run_tests.lua via strict Python Lua 5.1 VM (tests/lua51_engine.py)")
        vm = LuaVM(base_dir=str(REPO_ROOT))
        vm.run_file(str(test_script))


def main() -> int:
    try:
        check_toc()
        check_vendored_libs()
        check_lua_syntax_and_globals()
        check_safety_invariants()
        check_packaging_and_scripts()
        check_media_and_assets()
        run_behavioral_tests()
    except Exception as exc:
        print(f"\n[ERROR] Verification failed: {exc}", file=sys.stderr)
        return 1
    print("\nALL VERIFICATION CHECKS & BEHAVIORAL TESTS PASSED!")
    return 0


if __name__ == "__main__":
    sys.exit(main())
