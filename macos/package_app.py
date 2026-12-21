#!/usr/bin/env python3
"""Package a self-contained Senjin Aleste.app (arm64 macOS)."""
import argparse
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

DEFAULT_REPO = Path(__file__).resolve().parent.parent
DEFAULT_INSTALL_DIR = Path.home() / "Applications" / "Games" / "Danmaku"

def run(cmd):
    subprocess.run(cmd, check=True)

def find_ffmpeg():
    for cand in (shutil.which("ffmpeg"), "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"):
        if cand and os.path.isfile(cand) and os.access(cand, os.X_OK):
            return os.path.realpath(cand)
    raise FileNotFoundError("ffmpeg not found in PATH, /opt/homebrew/bin, or /usr/local/bin")

def find_sdl3():
    prefixes = []
    brew = shutil.which("brew")
    if brew:
        try:
            prefixes.append(subprocess.check_output([brew, "--prefix", "sdl3"], text=True).strip())
        except subprocess.CalledProcessError:
            pass
    prefixes += ["/opt/homebrew/opt/sdl3", "/usr/local/opt/sdl3"]
    for p in prefixes:
        cand = os.path.join(p, "lib", "libSDL3.0.dylib")
        if os.path.exists(cand):
            return os.path.realpath(cand)
    raise FileNotFoundError("libSDL3.0.dylib not found (required by sdl2-compat at runtime)")

def is_external_prefix(path):
    return path.startswith("/opt/homebrew/") or path.startswith("/usr/local/")

def otool_deps(path):
    out = subprocess.check_output(["otool", "-L", path], text=True)
    return [line.strip().split(" (")[0] for line in out.splitlines()[1:] if line.strip()]

def otool_rpaths(path):
    out = subprocess.check_output(["otool", "-l", path], text=True)
    rpaths = []
    lines = out.splitlines()
    for i, l in enumerate(lines):
        if "cmd LC_RPATH" in l:
            for j in range(i + 1, min(i + 5, len(lines))):
                if "path " in lines[j]:
                    rpaths.append(lines[j].strip().split("path ", 1)[1].split(" (", 1)[0])
                    break
    return rpaths

def resolve_dep(dep, owner, owner_rpaths, exe_dir=None):
    if is_external_prefix(dep) and os.path.exists(dep):
        return os.path.realpath(dep)
    if dep.startswith("@rpath/"):
        name = dep[len("@rpath/"):]
        for rp in owner_rpaths:
            if rp == "@loader_path":
                cand = os.path.join(os.path.dirname(owner), name)
            elif rp.startswith("@loader_path/"):
                cand = os.path.normpath(os.path.join(os.path.dirname(owner), rp[len("@loader_path/"):], name))
            elif rp.startswith("@executable_path/") and exe_dir:
                cand = os.path.normpath(os.path.join(exe_dir, rp[len("@executable_path/"):], name))
            else:
                cand = os.path.join(rp, name)
            if os.path.exists(cand):
                return os.path.realpath(cand)
        for d in ("/opt/homebrew/lib", "/usr/local/lib"):
            cand = os.path.join(d, name)
            if os.path.exists(cand):
                return os.path.realpath(cand)
    if dep.startswith("@loader_path/"):
        cand = os.path.normpath(os.path.join(os.path.dirname(owner), dep[len("@loader_path/"):]))
        if os.path.exists(cand):
            return os.path.realpath(cand)
    if dep.startswith("@executable_path/") and exe_dir:
        cand = os.path.normpath(os.path.join(exe_dir, dep[len("@executable_path/"):]))
        if os.path.exists(cand):
            return os.path.realpath(cand)
    return None

def build_icns(out_dir, png_path, icns_path):
    iconset = out_dir / "AppIcon.iconset"
    if iconset.exists():
        shutil.rmtree(iconset)
    iconset.mkdir()
    sizes = [
        (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
        (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
        (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
        (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
        (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png"),
    ]
    for sz, name in sizes:
        run(["sips", "-z", str(sz), str(sz), str(png_path), "--out", str(iconset / name)])
    run(["iconutil", "-c", "icns", str(iconset), "-o", str(icns_path)])
    shutil.rmtree(iconset)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", type=Path, default=DEFAULT_REPO)
    ap.add_argument("--game-dir", type=Path, default=None)
    ap.add_argument("--icon", type=Path, default=None)
    ap.add_argument("--install", nargs="?", const=str(DEFAULT_INSTALL_DIR), default=None,
                    help="Install atomically into target folder (default: ~/Applications/Games/Danmaku)")
    args = ap.parse_args()

    repo = args.repo.resolve()
    out = repo / "out"
    bin_src = out / "senjin_aleste"
    game_src = (args.game_dir or (out / "game_stage")).resolve()
    icon_png = (args.icon or (out / "app_icon_1024.png")).resolve()
    ffmpeg_src = find_ffmpeg()
    sdl3_src = find_sdl3()
    app = out / "Senjin Aleste.app"

    contents = app / "Contents"
    macos = contents / "MacOS"
    fw = contents / "Frameworks"
    res = contents / "Resources"
    res_bin = res / "bin"
    res_game = res / "game"

    print("1. Creating bundle directories...")
    if app.exists():
        shutil.rmtree(app)
    for d in (macos, fw, res_bin, res_game):
        d.mkdir(parents=True, exist_ok=True)

    print("2. Building AppIcon.icns...")
    build_icns(out, icon_png, res / "AppIcon.icns")

    print("3. Copying executable, ffmpeg, and game assets...")
    app_bin = macos / "senjin_aleste"
    app_ff = res_bin / "ffmpeg"
    shutil.copy2(bin_src, app_bin)
    shutil.copy2(ffmpeg_src, app_ff)
    os.chmod(app_bin, 0o755)
    os.chmod(app_ff, 0o755)

    shutil.copy2(game_src / "senxin_aleste_apm3.exe", res_game / "senxin_aleste_apm3.exe")
    shutil.copytree(game_src / "windata", res_game / "windata")
    gcdb = game_src / "gamecontrollerdb.txt"
    if gcdb.exists():
        shutil.copy2(gcdb, res_game / "gamecontrollerdb.txt")

    print("4. Collecting & bundling external dylibs (incl. dlopen'd libSDL3)...")
    real_to_name = {}
    name_to_real = {}
    def register(rp):
        bn = os.path.basename(rp)
        if bn in name_to_real and name_to_real[bn] != rp:
            raise RuntimeError(f"dylib basename collision for {bn}: {name_to_real[bn]} vs {rp}")
        real_to_name[rp] = bn
        name_to_real[bn] = rp

    queue = [str(bin_src), ffmpeg_src, sdl3_src]
    register(sdl3_src)
    visited = set()
    dep_edges = {}
    while queue:
        cur = queue.pop(0)
        if cur in visited:
            continue
        visited.add(cur)
        rpaths = otool_rpaths(cur)
        edges = []
        for dep in otool_deps(cur):
            resolved = resolve_dep(dep, cur, rpaths, exe_dir=os.path.dirname(cur))
            if resolved and is_external_prefix(resolved):
                edges.append((dep, resolved))
                register(resolved)
                if resolved not in visited:
                    queue.append(resolved)
        dep_edges[cur] = edges

    print(f"   Bundling {len(real_to_name)} dylibs...")
    for rp, bn in sorted(real_to_name.items(), key=lambda x: x[1]):
        dst = fw / bn
        shutil.copy2(rp, dst)
        os.chmod(dst, 0o644)

    sdl3_link = fw / "libSDL3.dylib"
    if not sdl3_link.exists():
        os.symlink("libSDL3.0.dylib", sdl3_link)

    def rewrite_macho(dst_path, src_real, is_dylib, prefix_to_fw, desired_rpath):
        s = str(dst_path)
        if is_dylib:
            run(["install_name_tool", "-id", f"@rpath/{dst_path.name}", s])
        for raw_dep, resolved in dep_edges.get(src_real, []):
            if resolved == src_real:
                continue
            new_ref = f"{prefix_to_fw}/{real_to_name[resolved]}"
            if raw_dep != new_ref:
                run(["install_name_tool", "-change", raw_dep, new_ref, s])
        for rp in otool_rpaths(s):
            if is_external_prefix(rp):
                run(["install_name_tool", "-delete_rpath", rp, s])
        if desired_rpath and desired_rpath not in otool_rpaths(s):
            run(["install_name_tool", "-add_rpath", desired_rpath, s])

    print("5. Rewriting install names & rpaths...")
    rewrite_macho(app_bin, str(bin_src), False, "@executable_path/../Frameworks", "@executable_path/../Frameworks")
    rewrite_macho(app_ff, ffmpeg_src, False, "@loader_path/../../Frameworks", "@loader_path/../../Frameworks")
    for rp, bn in real_to_name.items():
        rewrite_macho(fw / bn, rp, True, "@loader_path", "@loader_path")

    print("6. Verifying Mach-O links & rpaths...")
    bad = []
    checks = [(app_bin, str(macos)), (app_ff, str(macos))] + [(fw / bn, str(macos)) for bn in real_to_name.values()]
    for check_p, ed in checks:
        rps = otool_rpaths(str(check_p))
        for rp in rps:
            if is_external_prefix(rp):
                bad.append((str(check_p), f"leftover external rpath: {rp}"))
        for dep in otool_deps(str(check_p)):
            if is_external_prefix(dep):
                bad.append((str(check_p), f"external dep: {dep}"))
            elif dep.startswith(("@rpath/", "@loader_path/", "@executable_path/")):
                target = resolve_dep(dep, str(check_p), rps, exe_dir=ed)
                if not target:
                    bad.append((str(check_p), f"dangling ref: {dep}"))
    if bad:
        for p, d in bad:
            print("   BAD:", p, "->", d)
        sys.exit(1)
    print("   ALL Mach-O dependencies and rpaths are self-contained and valid!")

    print("7. Writing Info.plist...")
    version = (repo / "VERSION").read_text().strip()
    minos = "14.0"
    for check_minos in [app_bin, fw / "libSDL2-2.0.0.dylib"]:
        try:
            out_l = subprocess.check_output(["otool", "-l", str(check_minos)], text=True)
            lines = out_l.splitlines()
            for idx, ln in enumerate(lines):
                if "cmd LC_BUILD_VERSION" in ln:
                    for j in range(idx + 1, min(idx + 8, len(lines))):
                        if "minos " in lines[j]:
                            v = lines[j].strip().split("minos ", 1)[1].strip()
                            if tuple(int(x) for x in v.split(".")[:2]) > tuple(int(x) for x in minos.split(".")[:2]):
                                minos = v
                            break
        except Exception:
            pass
    print(f"   LSMinimumSystemVersion={minos}")
    plist = {
        "CFBundleName": "Senjin Aleste",
        "CFBundleDisplayName": "Senjin Aleste",
        "CFBundleExecutable": "senjin_aleste",
        "CFBundleIdentifier": "local.senjin-recomped.mac",
        "CFBundleIconFile": "AppIcon",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": version,
        "CFBundleVersion": version,
        "CFBundleInfoDictionaryVersion": "6.0",
        "LSApplicationCategoryType": "public.app-category.arcade-games",
        "LSMinimumSystemVersion": minos,
        "NSHighResolutionCapable": True,
        "NSSupportsAutomaticGraphicsSwitching": True,
        "NSPrincipalClass": "NSApplication",
        "NSHumanReadableCopyright": "Code: senjin-recomped (MIT). Game data: your own copy © M2.",
    }
    with open(contents / "Info.plist", "wb") as f:
        plistlib.dump(plist, f)

    print("8. Ad-hoc signing bottom-up (no --deep)...")
    for bn in sorted(real_to_name.values()):
        run(["codesign", "--force", "--sign", "-", str(fw / bn)])
    run(["codesign", "--force", "--sign", "-", str(app_ff)])
    run(["codesign", "--force", "--sign", "-", str(app_bin)])
    run(["codesign", "--force", "--sign", "-", str(app)])
    run(["codesign", "--verify", "--deep", "--strict", str(app)])
    print("DONE:", app)

    if args.install:
        install_dir = Path(args.install).expanduser()
        install_dir.mkdir(parents=True, exist_ok=True)
        dst = install_dir / "Senjin Aleste.app"
        # Refuse to clobber a running instance
        pg = subprocess.run(["pgrep", "-f", str(dst / "Contents/MacOS/senjin_aleste")], stdout=subprocess.DEVNULL)
        if pg.returncode == 0:
            print(f"SKIP INSTALL: {dst} is currently running. Quit it first, then re-run --install.", file=sys.stderr)
            sys.exit(2)
        stage = install_dir / ".Senjin Aleste.app.new"
        bak = install_dir / ".Senjin Aleste.app.old"
        if stage.exists():
            shutil.rmtree(stage)
        if bak.exists():
            shutil.rmtree(bak)
        run(["ditto", str(app), str(stage)])
        run(["codesign", "--verify", "--deep", "--strict", str(stage)])
        if dst.exists():
            os.rename(dst, bak)
        try:
            os.rename(stage, dst)
        except Exception:
            if bak.exists() and not dst.exists():
                os.rename(bak, dst)
            raise
        if bak.exists():
            shutil.rmtree(bak)
        print("INSTALLED:", dst)

if __name__ == "__main__":
    main()
