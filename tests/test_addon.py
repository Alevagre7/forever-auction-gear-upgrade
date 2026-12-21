#!/usr/bin/env python3
"""
Verification runner for ForeverAuctionUpgrades (WoW: Forever, Interface 16001).

Checks performed:
  1. TOC integrity (folder match, Interface: 16001, 4 vendored libs + 10 addon Lua files in
     exact load order, OptionalDeps: ForeverLevelingBiS, SavedVariables, version parity).
  2. Strict Lua 5.1 syntax parsing & stray global variable leak audit across all 10 addon
     Lua files and 4 vendored libs.
  3. AST-based safety invariants (PlaceBid strictly inside PurchaseFlow.lua popup OnAccept,
     zero carried= key assignments, zero automatic ReplicateItems() calls).
  4. Packaging & scripts validation (.pkgmeta dry-run ignore coverage, ci.yml, release.yml,
     bash -n scripts/install-local.sh, pwsh syntax check for scripts/install-local.ps1 if available).
  5. Full behavioral test suite (tests/run_tests.lua) executed via native lua5.1/luajit/lua
     if present, or forced onto tests/lua51_engine.py when FAU_FORCE_PYTHON_VM=1.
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
    "PurchaseFlow.lua",
    "Scanner.lua",
    "Session.lua",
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

    version = directives.get("Version", "")
    if not version:
        raise CheckFailure("Missing '## Version:' directive in TOC")

    core_src = (ADDON_DIR / "Core.lua").read_text(encoding="utf-8")
    core_match = re.search(r'DEFAULT_VERSION\s*=\s*"([^"]+)"', core_src)
    if not core_match:
        raise CheckFailure("Missing DEFAULT_VERSION literal in Core.lua")
    core_version = core_match.group(1)

    changelog_src = (REPO_ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    cl_match = re.search(r"^##\s+\[v?([^\]]+)\]", changelog_src, flags=re.MULTILINE)
    if not cl_match:
        raise CheckFailure("Missing top version heading '## [vX.Y.Z]' in CHANGELOG.md")
    cl_version = cl_match.group(1)

    if not (version == core_version == cl_version):
        raise CheckFailure(
            f"Version mismatch: TOC={version!r}, Core.lua={core_version!r}, CHANGELOG.md={cl_version!r}"
        )

    print(f"[PASS] TOC check: Interface 16001, v{version} (parity: TOC/Core/CHANGELOG), CurseForge ID, OptionalDeps, SavedVariables, IconTexture, AddonCompartmentFunc, {len(EXPECTED_LIBS)} Libs + {len(EXPECTED_LUA_FILES)} addon files in exact load order")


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


def _is_string_node(node: object, value: str) -> bool:
    return isinstance(node, dict) and node.get("type") == "String" and node.get("value") == value


def _is_popup_dialog_assign(targets: List[dict]) -> bool:
    for tgt in targets:
        if tgt.get("type") == "Index":
            tbl = tgt.get("table")
            if isinstance(tbl, dict) and tbl.get("type") == "Var" and tbl.get("name") in ("dialogs", "StaticPopupDialogs"):
                return True
    return False


def check_safety_invariants() -> None:
    """AST-based safety checks across every addon Lua file."""
    place_bid_hits: List[Tuple[str, int, bool]] = []
    carried_hits: List[Tuple[str, int]] = []
    replicate_calls: List[Tuple[str, int]] = []

    def walk_expr(fname: str, node: object, in_popup_on_accept: bool) -> None:
        if not isinstance(node, dict):
            return
        t = node.get("type")
        ln = int(node.get("line", 0))
        if t == "Var":
            if node.get("name") == "PlaceBid":
                place_bid_hits.append((fname, ln, in_popup_on_accept))
        elif t == "String":
            if node.get("value") == "PlaceBid":
                place_bid_hits.append((fname, ln, in_popup_on_accept))
        elif t == "Field":
            if node.get("field") == "PlaceBid":
                place_bid_hits.append((fname, ln, in_popup_on_accept))
            walk_expr(fname, node.get("table"), in_popup_on_accept)
        elif t == "Index":
            walk_expr(fname, node.get("table"), in_popup_on_accept)
            walk_expr(fname, node.get("index"), in_popup_on_accept)
        elif t == "Call":
            fn = node.get("func")
            if isinstance(fn, dict):
                if fn.get("type") == "Var" and fn.get("name") == "ReplicateItems":
                    replicate_calls.append((fname, ln))
                elif fn.get("type") == "Field" and fn.get("field") == "ReplicateItems":
                    replicate_calls.append((fname, ln))
            walk_expr(fname, fn, in_popup_on_accept)
            for arg in node.get("args", []):
                walk_expr(fname, arg, in_popup_on_accept)
        elif t == "MethodCall":
            if node.get("method") == "PlaceBid":
                place_bid_hits.append((fname, ln, in_popup_on_accept))
            if node.get("method") == "ReplicateItems":
                replicate_calls.append((fname, ln))
            walk_expr(fname, node.get("obj"), in_popup_on_accept)
            for arg in node.get("args", []):
                walk_expr(fname, arg, in_popup_on_accept)
        elif t == "Table":
            for k, v in node.get("entries", []):
                if _is_string_node(k, "carried"):
                    carried_hits.append((fname, ln))
                walk_expr(fname, k, in_popup_on_accept)
                walk_expr(fname, v, in_popup_on_accept)
        elif t == "FuncExpr":
            walk_block(fname, node.get("body", []), in_popup_on_accept)
        elif t == "Paren":
            walk_expr(fname, node.get("expr"), in_popup_on_accept)
        elif t == "UnOp":
            walk_expr(fname, node.get("operand"), in_popup_on_accept)
        elif t == "BinOp":
            walk_expr(fname, node.get("left"), in_popup_on_accept)
            walk_expr(fname, node.get("right"), in_popup_on_accept)

    def walk_block(fname: str, stmts: List[dict], in_popup_on_accept: bool) -> None:
        for st in stmts:
            if not isinstance(st, dict):
                continue
            t = st.get("type")
            ln = int(st.get("line", 0))
            if t == "LocalAssign":
                for v in st.get("values", []):
                    walk_expr(fname, v, in_popup_on_accept)
            elif t == "LocalFunc":
                walk_expr(fname, st.get("func"), in_popup_on_accept)
            elif t == "Assign":
                targets = st.get("targets", [])
                values = st.get("values", [])
                is_popup_def = (fname == "PurchaseFlow.lua") and _is_popup_dialog_assign(targets)
                for v in values:
                    if is_popup_def and isinstance(v, dict) and v.get("type") == "Table":
                        for k, entry_val in v.get("entries", []):
                            if _is_string_node(k, "carried"):
                                carried_hits.append((fname, ln))
                            walk_expr(fname, k, in_popup_on_accept)
                            entry_in_on_accept = _is_string_node(k, "OnAccept") and isinstance(entry_val, dict) and entry_val.get("type") == "FuncExpr"
                            walk_expr(fname, entry_val, True if entry_in_on_accept else in_popup_on_accept)
                    else:
                        walk_expr(fname, v, in_popup_on_accept)
                for tgt in targets:
                    if tgt.get("type") == "Field" and tgt.get("field") == "carried":
                        carried_hits.append((fname, ln))
                    elif tgt.get("type") == "Index" and _is_string_node(tgt.get("index"), "carried"):
                        carried_hits.append((fname, ln))
                    walk_expr(fname, tgt, in_popup_on_accept)
            elif t == "FuncDecl":
                if st.get("base") == "PlaceBid" or st.get("method") == "PlaceBid" or "PlaceBid" in st.get("fields", []):
                    place_bid_hits.append((fname, ln, in_popup_on_accept))
                walk_expr(fname, st.get("func"), in_popup_on_accept)
            elif t == "CallStmt":
                walk_expr(fname, st.get("call"), in_popup_on_accept)
            elif t == "Return":
                for v in st.get("values", []):
                    walk_expr(fname, v, in_popup_on_accept)
            elif t == "Do":
                walk_block(fname, st.get("body", []), in_popup_on_accept)
            elif t == "While":
                walk_expr(fname, st.get("cond"), in_popup_on_accept)
                walk_block(fname, st.get("body", []), in_popup_on_accept)
            elif t == "Repeat":
                walk_block(fname, st.get("body", []), in_popup_on_accept)
                walk_expr(fname, st.get("cond"), in_popup_on_accept)
            elif t == "If":
                for cond, body in st.get("branches", []):
                    walk_expr(fname, cond, in_popup_on_accept)
                    walk_block(fname, body, in_popup_on_accept)
                if st.get("else_body") is not None:
                    walk_block(fname, st.get("else_body", []), in_popup_on_accept)
            elif t == "ForNum":
                for key in ("start", "stop", "step"):
                    if st.get(key) is not None:
                        walk_expr(fname, st.get(key), in_popup_on_accept)
                walk_block(fname, st.get("body", []), in_popup_on_accept)
            elif t == "ForIn":
                for it in st.get("iters", []):
                    walk_expr(fname, it, in_popup_on_accept)
                walk_block(fname, st.get("body", []), in_popup_on_accept)

    for fname in EXPECTED_LUA_FILES:
        src = (ADDON_DIR / fname).read_text(encoding="utf-8")
        ast = parse_lua51(src, str(ADDON_DIR / fname))
        walk_block(fname, ast.get("body", []), False)

    # 1. PlaceBid may ONLY appear inside PurchaseFlow.lua popup OnAccept (exactly 2 AST refs: guard + call)
    bad_place_bid = [(f, ln, ok) for f, ln, ok in place_bid_hits if f != "PurchaseFlow.lua" or not ok]
    if bad_place_bid:
        detail = ", ".join(f"{f}:{ln}" for f, ln, _ in bad_place_bid)
        raise CheckFailure(f"AST safety violation: PlaceBid outside PurchaseFlow.lua OnAccept at {detail}")
    if len(place_bid_hits) != 2:
        raise CheckFailure(f"AST safety violation: expected exactly 2 PlaceBid refs in PurchaseFlow.lua OnAccept, found {len(place_bid_hits)}: {place_bid_hits}")

    # 2. Never pass/assign carried= anywhere across all addon files
    if carried_hits:
        detail = ", ".join(f"{f}:{ln}" for f, ln in carried_hits)
        raise CheckFailure(f"AST safety violation: forbidden 'carried' key assignment at {detail}")

    # 3. Never call ReplicateItems() automatically anywhere across all addon files
    if replicate_calls:
        detail = ", ".join(f"{f}:{ln}" for f, ln in replicate_calls)
        raise CheckFailure(f"AST safety violation: forbidden ReplicateItems() call at {detail}")

    print("[PASS] AST safety invariants: PlaceBid strictly inside PurchaseFlow.lua popup OnAccept (2 refs); 0 carried= keys; 0 ReplicateItems() calls across all 10 addon files")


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

    ignored_entries: Set[str] = set()
    in_ignore = False
    for raw_line in pkgmeta.splitlines():
        if raw_line.strip().startswith("ignore:"):
            in_ignore = True
            continue
        if in_ignore:
            if raw_line.startswith("  - ") or raw_line.startswith("- "):
                ignored_entries.add(raw_line.split("- ", 1)[1].strip())
            elif raw_line.strip() and not raw_line.startswith(" "):
                in_ignore = False

    allowed_packaged = {".git", ".pkgmeta", "ForeverAuctionUpgrades", "LICENSE"}
    unignored_root = []
    for entry in sorted(REPO_ROOT.iterdir(), key=lambda p: p.name):
        if entry.name not in allowed_packaged and entry.name not in ignored_entries:
            unignored_root.append(entry.name)
    if unignored_root:
        raise CheckFailure(f"Top-level path(s) missing from .pkgmeta ignore list: {unignored_root}")

    ci_wf = (REPO_ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
    if "tests/test_addon.py" not in ci_wf:
        raise CheckFailure("ci.yml missing tests/test_addon.py execution")
    if "FAU_FORCE_PYTHON_VM=1" not in ci_wf:
        raise CheckFailure("ci.yml missing FAU_FORCE_PYTHON_VM=1 dual-runtime test step")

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

    ps1_path = REPO_ROOT / "scripts" / "install-local.ps1"
    pwsh_bin = shutil.which("pwsh")
    if pwsh_bin:
        ps_cmd = (
            f"$errors = $null; "
            f"[System.Management.Automation.Language.Parser]::ParseFile('{ps1_path}', [ref]$null, [ref]$errors) | Out-Null; "
            f"if ($errors -and $errors.Count -gt 0) {{ $errors | ForEach-Object {{ Write-Error $_.Message }}; exit 1 }}"
        )
        ps_res = subprocess.run([pwsh_bin, "-NoProfile", "-Command", ps_cmd], capture_output=True, text=True)
        if ps_res.returncode != 0:
            raise CheckFailure(f"pwsh syntax check failed on scripts/install-local.ps1: {ps_res.stderr.strip()}")
        print("[PASS] PowerShell check: scripts/install-local.ps1 parsed cleanly via pwsh")
    else:
        print("[INFO] pwsh not installed; skipping scripts/install-local.ps1 syntax check")

    print("[PASS] Packaging (.pkgmeta dry-run ignore coverage, ci.yml, release.yml) & scripts/install-local.sh (bash -n, +x)")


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
    force_py_vm = os.environ.get("FAU_FORCE_PYTHON_VM", "") == "1"
    native_lua = None if force_py_vm else (shutil.which("lua5.1") or shutil.which("luajit") or shutil.which("lua"))
    if native_lua:
        print(f"[INFO] Running tests/run_tests.lua with native interpreter: {native_lua}")
        res = subprocess.run([native_lua, str(test_script)], cwd=str(REPO_ROOT), capture_output=True, text=True)
        print(res.stdout, end="")
        if res.stderr:
            print(res.stderr, end="", file=sys.stderr)
        if res.returncode != 0:
            raise CheckFailure(f"Native Lua test suite failed with exit code {res.returncode}")
    else:
        reason = "FAU_FORCE_PYTHON_VM=1" if force_py_vm else "No native lua/lua5.1/luajit binary installed"
        print(f"[INFO] {reason}; executing tests/run_tests.lua via strict Python Lua 5.1 VM (tests/lua51_engine.py)")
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
