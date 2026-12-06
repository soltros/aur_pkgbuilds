#!/usr/bin/env bash
set -euo pipefail

AUR_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

DRY_RUN=0
NO_BUILD=0
TARGET_PKG=""

usage() {
    cat <<'EOF'
Usage: update_pkgbuilds.sh [OPTIONS]

Scan upstream release tags/commits for all packaged apps in this repository,
update any outdated PKGBUILDs, print an update report, and pull/build updated
packages with makepkg.

Options:
  --dry-run          Scan and print the report without modifying PKGBUILDs or building
  --no-build         Update PKGBUILDs and print the report, but skip makepkg
  --package <name>   Only check/update a single package (AUR pkgname)
  -h, --help         Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --no-build)
            NO_BUILD=1
            shift
            ;;
        --package)
            TARGET_PKG="${2:-}"
            [[ -z "$TARGET_PKG" ]] && { echo "Missing value for --package" >&2; exit 2; }
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

UPDATED_LIST_FILE="$(mktemp)"
trap 'rm -f "$UPDATED_LIST_FILE"' EXIT

python3 - "$AUR_DIR" "$DRY_RUN" "$TARGET_PKG" "$UPDATED_LIST_FILE" <<'PY'
import hashlib
import io
import json
import os
from pathlib import Path
import re
import sys
import shutil
import subprocess
import tarfile
import urllib.parse
import urllib.request

aur_dir = Path(sys.argv[1])
dry_run = sys.argv[2] == "1"
target_pkg = sys.argv[3].strip()
updated_list_file = Path(sys.argv[4])

TRACKS = {
    "brave-bin": {"kind": "release", "repo": "brave/brave-browser", "prefix": "v", "multi_arch": True},
    "chatgpt-bin": {"kind": "chatgpt", "multi_arch": True},
    "codex-bin": {"kind": "release", "repo": "openai/codex", "prefix": "rust-v", "multi_arch": True},
    "lichii-bin": {"kind": "release", "repo": "zortos293/Lichii", "prefix": "build-", "multi_arch": True},
    "recomplauncher-bin": {"kind": "prerelease", "repo": "elripalda/RecompLauncher", "prefix": "v"},
    "sharpemu-bin": {"kind": "release", "repo": "sharpemu/sharpemu", "prefix": "v"},
    "waterfox-bin": {"kind": "release", "repo": "WaterfoxCo/Waterfox", "prefix": "G", "multi_arch": True},
    "vacuumtube-bin": {"kind": "release", "repo": "shy1132/VacuumTube", "prefix": "v", "multi_arch": True},
    "fresh-editor-bin": {
        "kind": "release_asset",
        "repo": "sinelaw/fresh",
        "asset_pattern": r"^fresh-editor_(?P<version>[0-9][^_]*)_amd64\.deb$",
    },
    "bitwarden-bin": {
        "kind": "release_asset",
        "repo": "bitwarden/clients",
        "tag_prefix": "desktop-v",
        "asset_pattern": r"^Bitwarden-(?P<version>[0-9.]+)-amd64\.deb$",
    },
    "zettlr-bin": {
        "kind": "release_asset",
        "repo": "Zettlr/Zettlr",
        "asset_pattern": r"^Zettlr-(?P<version>[0-9.]+)-amd64\.deb$",
    },
    "discord-bin": {"kind": "discord"},
    "browseros-bin": {
        "kind": "release_asset",
        "repo": "browseros-ai/BrowserOS",
        "asset_pattern": r"^BrowserOS_neo_v(?P<version>[0-9.]+)_amd64\.deb$",
    },
    "supernova-tui-bin": {"kind": "release", "repo": "soltros/supernova-tui", "prefix": "v"},
    "silo-bin": {"kind": "release", "repo": "no-faff/Silo", "prefix": "v"},
    "hellonzb-bin": {"kind": "local"},
    "termsmith": {"kind": "local"},
    "aurtui": {"kind": "commit", "repo": "soltros/aurtui", "branch": "main"},
    "hyprland-settings": {"kind": "commit", "repo": "soltros/hyprland-settings", "branch": "main"},
    "sshtui": {"kind": "commit", "repo": "soltros/sshtui", "branch": "main"},
    "pantheon-studio": {"kind": "local"},
    "vpn-manager": {"kind": "local"},
    "quick-settings-tray": {"kind": "commit", "repo": "soltros/quick-settings-tray", "branch": "main"},
    "addwater": {"kind": "tag", "repo": "largestgithubuseronearth/addwater", "prefix": "v"},
    "hideout": {"kind": "release", "repo": "trikko/hideout", "prefix": "v"},
    "xenia": {"kind": "commit", "repo": "xenia-project/xenia", "branch": "master"},
    "xemu-perf": {"kind": "release", "repo": "xemu-project/xemu", "prefix": "v"},
}


def fetch_json(url: str):
    headers = {"User-Agent": "soltros-aur-updater", "Accept": "application/vnd.github+json"}
    if url.startswith("https://api.github.com/") and os.environ.get("GH_TOKEN"):
        headers["Authorization"] = "Bearer " + os.environ["GH_TOKEN"]
    with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=30) as resp:
        return json.load(resp)


def ver_tuple(v: str):
    return tuple(int(p) if p.isdigit() else p for p in re.split(r"([0-9]+)", v))


def chatgpt_version() -> str:
    url = "https://persistent.oaistatic.com/codex-app-prod/linux/deb/latest/chatgpt_amd64.deb"
    req = urllib.request.Request(url, headers={"User-Agent": "soltros-aur-updater", "Range": "bytes=0-1048575"})
    with urllib.request.urlopen(req, timeout=30) as res:
        data = res.read(1048576)
    if not data.startswith(b"!<arch>\n"):
        raise ValueError("Invalid Debian archive")
    offset = 8
    while offset + 60 <= len(data):
        header = data[offset:offset + 60]
        size = int(header[48:58])
        body = data[offset + 60:offset + 60 + size]
        offset += 60 + size + (size % 2)
        if b"control.tar" in header[:16]:
            with tarfile.open(fileobj=io.BytesIO(body)) as tar:
                member = next(m for m in tar.getmembers() if m.name in ["control", "./control"])
                for line in tar.extractfile(member).read().decode().splitlines():
                    if line.startswith("Version: "):
                        return line[9:]
    raise ValueError("No version found in upstream control archive")


def check_upstream(track: dict):
    kind = track["kind"]
    extra = {}
    if kind == "local":
        return None, extra
    if kind == "release_asset":
        releases = fetch_json(f"https://api.github.com/repos/{track['repo']}/releases?per_page=100")
        pattern = re.compile(track["asset_pattern"])
        candidates = []
        for rel in releases:
            if rel.get("draft") or rel.get("prerelease"):
                continue
            if not rel["tag_name"].startswith(track.get("tag_prefix", "")):
                continue
            for asset in rel.get("assets", []):
                m = pattern.fullmatch(asset["name"])
                if m:
                    candidates.append((m["version"], asset))
        if not candidates:
            raise ValueError("No release asset matched " + track["asset_pattern"])
        latest, asset = max(candidates, key=lambda x: ver_tuple(x[0]))
        extra["url"] = asset["browser_download_url"]
        if (asset.get("digest") or "").startswith("sha256:"):
            extra["sha256"] = asset["digest"].split(":", 1)[1]
        return latest, extra
    if kind == "tag":
        tags = fetch_json(f"https://api.github.com/repos/{track['repo']}/tags?per_page=100")
        prefix = track.get("prefix", "")
        versions = [
            t["name"].removeprefix(prefix)
            for t in tags
            if t["name"].startswith(prefix) and re.fullmatch(r"[0-9]+(?:\.[0-9]+)*", t["name"].removeprefix(prefix))
        ]
        if not versions:
            raise ValueError("No upstream tags found")
        return max(versions, key=ver_tuple), extra
    if kind == "discord":
        latest = fetch_json("https://discord.com/api/updates/stable?platform=linux")["name"]
        extra["url"] = f"https://stable.dl2.discordapp.net/distro/app/stable/linux/x64/{latest}/Discord.deb"
        return latest, extra
    if kind == "chatgpt":
        return chatgpt_version(), extra
    if kind == "commit":
        sha = fetch_json(f"https://api.github.com/repos/{track['repo']}/commits/{track['branch']}")["sha"]
        return sha, extra
    endpoint = "releases?per_page=100" if kind == "prerelease" else "releases/latest"
    rel = fetch_json(f"https://api.github.com/repos/{track['repo']}/{endpoint}")
    if isinstance(rel, list):
        rel = next(x for x in rel if not x["draft"])
    return rel["tag_name"].removeprefix(track.get("prefix", "")), extra


def arch_pkgver(ver: str) -> str:
    return re.sub(r"[-:\s]+", "_", ver)


def read_pkgbuild_vars(pb_path: Path) -> dict:
    text = pb_path.read_text()
    vars_found = {}
    for key in ("pkgname", "pkgver", "_pkgver", "_commit", "pkgrel", "epoch", "url"):
        m = re.search(rf"(?m)^{key}=([^\n#]+)", text)
        if m:
            vars_found[key] = m.group(1).strip().strip("'\"")
    return vars_found


def sha256_url(url: str) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": "soltros-aur-updater"})
    sha = hashlib.sha256()
    with urllib.request.urlopen(req, timeout=180) as resp:
        while chunk := resp.read(1024 * 1024):
            sha.update(chunk)
    return sha.hexdigest()


def replace_var(text: str, key: str, value: str) -> str:
    return re.sub(rf"(?m)^{key}=.*$", f"{key}={value}", text, count=1)


def expand_urls(pb_text: str, var_name: str, pkgver: str, raw_ver: str) -> list:
    m = re.search(rf"(?ms)^{var_name}=\((.*?)\)", pb_text)
    if not m:
        return []
    items = re.findall(r'"([^"]+)"|\'([^\']+)\'', m.group(1))
    urls = []
    for a, b in items:
        s = (a or b).split("::", 1)[-1]
        base_url = re.search(r"(?m)^url=['\"]?([^'\"\n]+)", pb_text)
        if base_url:
            s = s.replace("${url}", base_url.group(1)).replace("$url", base_url.group(1))
        s = s.replace("${pkgver}", pkgver).replace("$pkgver", pkgver)
        s = s.replace("${_pkgver}", raw_ver).replace("$_pkgver", raw_ver)
        if s.startswith("https://"):
            urls.append(s)
    return urls


def update_pkgbuild(pb_path: Path, track: dict, latest: str, extra: dict) -> None:
    text = pb_path.read_text()
    kind = track["kind"]
    if kind == "commit":
        text = replace_var(text, "_commit", latest)
        if pb_path.parent.name == "xenia":
            text = replace_var(text, "pkgver", f"0.r0.g{latest[:7]}")
        rel = "1" if pb_path.parent.name == "xenia" else str(int(read_pkgbuild_vars(pb_path).get("pkgrel", "1")) + 1)
        text = replace_var(text, "pkgrel", rel)
        pb_path.write_text(text)
        return

    raw_ver = latest
    arch_ver = arch_pkgver(raw_ver)
    if re.search(r"(?m)^_pkgver=", text):
        text = replace_var(text, "_pkgver", raw_ver)
    text = replace_var(text, "pkgver", arch_ver)
    text = replace_var(text, "pkgrel", "1")

    if re.search(r"(?m)^_commit=", text) and track.get("repo"):
        tag = track.get("prefix", "") + raw_ver
        commit_info = fetch_json(
            f"https://api.github.com/repos/{track['repo']}/commits/{urllib.parse.quote(tag, safe='')}"
        )
        text = replace_var(text, "_commit", commit_info["sha"])

    if kind == "release_asset" and extra.get("url"):
        url = extra["url"]
        if re.search(r"(?m)^source=\(", text):
            text = re.sub(r"(?m)^source=\([^)]*\)", f'source=("{url}")', text)
            noext = urllib.parse.unquote(urllib.parse.urlsplit(url).path.rsplit("/", 1)[-1])
            if re.search(r"(?m)^noextract=\(", text):
                text = re.sub(r"(?m)^noextract=\([^)]*\)", f'noextract=("{noext}")', text)

    if track.get("multi_arch"):
        for s_var, h_var in [("source_x86_64", "sha256sums_x86_64"), ("source_aarch64", "sha256sums_aarch64")]:
            urls = expand_urls(text, s_var, arch_ver, raw_ver)
            if urls:
                sums = " ".join(f"'{sha256_url(u)}'" for u in urls)
                text = re.sub(rf"(?m)^{h_var}=\([^)]*\)", f"{h_var}=({sums})", text)
    else:
        urls = expand_urls(text, "source", arch_ver, raw_ver)
        if urls:
            if extra.get("sha256") and len(urls) == 1:
                sums = f"'{extra['sha256']}'"
            else:
                sums = " ".join(f"'{sha256_url(u)}'" for u in urls)
            text = re.sub(r"(?m)^sha256sums=\([^)]*\)", f"sha256sums=({sums})", text)

    pb_path.write_text(text)


def installed_version(name):
    if not shutil.which("pacman"):
        return None
    result = subprocess.run(["pacman", "-Q", name], capture_output=True, text=True)
    if result.returncode == 0:
        return result.stdout.strip().split(maxsplit=1)[1]
    return None


def package_version(vars_found):
    epoch = vars_found.get("epoch", "0")
    return (epoch + ":" if epoch != "0" else "") + vars_found["pkgver"] + "-" + vars_found["pkgrel"]


def compare_versions(a, b):
    if shutil.which("vercmp"):
        return int(subprocess.check_output(["vercmp", a, b], text=True).strip())
    return (ver_tuple(a) > ver_tuple(b)) - (ver_tuple(a) < ver_tuple(b))


rows = []
updated_pkgs = []

for aur_name, track in TRACKS.items():
    if target_pkg and target_pkg != aur_name:
        continue
    pb_path = aur_dir / aur_name / "PKGBUILD"
    if not pb_path.is_file():
        rows.append({"aur": aur_name, "status": "error", "current": "missing", "latest": "unknown", "error": f"Missing {pb_path}"})
        continue

    pb_vars = read_pkgbuild_vars(pb_path)
    if track["kind"] == "commit":
        pb_current = pb_vars.get("_commit") or pb_vars.get("pkgver", "unknown")
    else:
        pb_current = pb_vars.get("_pkgver") or pb_vars.get("pkgver", "unknown")

    if track["kind"] == "local":
        rows.append({"aur": aur_name, "status": "local", "current": pb_current, "latest": "bundled source"})
        continue

    try:
        latest, extra = check_upstream(track)
        if track["kind"] == "commit":
            is_update = not latest.startswith(pb_current)
        else:
            is_update = compare_versions(arch_pkgver(latest), pb_vars["pkgver"]) > 0

        installed = installed_version(pb_vars.get("pkgname", aur_name))
        desired = dict(pb_vars)
        if is_update:
            if track["kind"] == "commit":
                if aur_name == "xenia":
                    desired["pkgver"] = f"0.r0.g{latest[:7]}"
                    desired["pkgrel"] = "1"
                else:
                    desired["pkgrel"] = str(int(pb_vars["pkgrel"]) + 1)
            else:
                desired["pkgver"] = arch_pkgver(latest)
                desired["pkgrel"] = "1"
            if not dry_run:
                update_pkgbuild(pb_path, track, latest, extra)
        wanted = package_version(desired)
        pending = (is_update if installed is None else
                   (installed != wanted if aur_name == "xenia" else compare_versions(installed, wanted) < 0))
        if pending:
            updated_pkgs.append(aur_name)
        status = "update" if pending else ("recipe" if is_update else "current")
        rows.append({"aur": aur_name, "status": status,
                     "current": installed or package_version(pb_vars), "latest": wanted,
                     "recipe_changed": is_update})
    except Exception as exc:
        rows.append({"aur": aur_name, "status": "error", "current": pb_current, "latest": "unknown", "error": str(exc)})

updates = [r for r in rows if r["status"] == "update"]
errors = [r for r in rows if r["status"] == "error"]

print("# AUR PKGBUILD Update Report\n")
print(f"Scanned: {len(rows)} | Updates: {len(updates)} | Errors: {len(errors)}\n")
print(f"{'Package':<24} {'Status':<10} {'Current':<24} {'Latest'}")
print(f"{'-'*24} {'-'*10} {'-'*24} {'-'*24}")
for r in rows:
    print(f"{r['aur']:<24} {r['status']:<10} {r['current']:<24} {r['latest']}")

if updates:
    print("\n## Updates Available:")
    for r in updates:
        action = "(dry-run)" if dry_run else "(PKGBUILD updated)" if r.get("recipe_changed") else "(installation pending)"
        print(f"  - {r['aur']}: {r['current']} -> {r['latest']} {action}")

if errors:
    print("\n## Errors:")
    for r in errors:
        print(f"  - {r['aur']}: {r.get('error')}")

updated_list_file.write_text("\n".join(updated_pkgs) + ("\n" if updated_pkgs else ""))
PY

if [[ "$DRY_RUN" -eq 1 ]]; then
    echo ""
    echo "[dry-run] Skipping build step."
    exit 0
fi

if [[ "$NO_BUILD" -eq 1 ]]; then
    echo ""
    echo "[--no-build] Skipping build step."
    exit 0
fi

if [[ ! -s "$UPDATED_LIST_FILE" ]]; then
    echo ""
    echo "No pending package builds detected. See report above for scan errors."
    exit 0
fi

echo ""
if ! command -v makepkg >/dev/null 2>&1; then
    echo "Warning: 'makepkg' is not installed on this system (not Arch Linux)." >&2
    echo "Updated PKGBUILDs were written, and syntax was checked, but package building requires makepkg." >&2
    while IFS= read -r pkg; do
        [[ -z "$pkg" ]] && continue
        bash -n "${AUR_DIR}/${pkg}/PKGBUILD"
        echo "  [syntax ok] ${AUR_DIR}/${pkg}/PKGBUILD"
    done < "$UPDATED_LIST_FILE"
    exit 0
fi

echo "## Pulling sources and building updated packages..."
sudo -v
(
    while true; do
        sudo -n true
        sleep 50
        kill -0 "$$" 2>/dev/null || exit 0
    done
) 2>/dev/null &
SUDO_KEEPALIVE_PID=$!
trap 'kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true; rm -f "$UPDATED_LIST_FILE"' EXIT

while IFS= read -r pkg; do
    [[ -z "$pkg" ]] && continue
    echo "==> Building ${pkg}..."
    (
        cd "${AUR_DIR}/${pkg}"
        makepkg -sif --needed --noconfirm
    )
done < "$UPDATED_LIST_FILE"
