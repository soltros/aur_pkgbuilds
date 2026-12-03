#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

DRY_RUN=0
BUILD_ONLY=0
FORCE=0
CONTINUE_ON_ERROR=1
INCLUDE_GNOME=0
TARGET_PKG=""

usage() {
    cat <<'EOF'
Usage: build_all.sh [OPTIONS]

Build and install every PKGBUILD (including aurtui, hyprland-settings, and supernova-tui-bin) using a single batched
dependency install and a single batched package install (minimizing sudo prompts).

Options:
  --dry-run             List packages in build order without running makepkg
  --build-only          Build packages without installing them
  --force               Pass -f to makepkg to rebuild existing packages
  --fail-fast           Stop immediately if a package fails to build
  --continue-on-error   Continue building remaining packages if one fails (default)
  --include-gnome       Include GNOME-only packages (e.g. quick-settings-tray)
  --package <name>      Build/install only the named package directory
  -h, --help            Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --build-only)
            BUILD_ONLY=1
            shift
            ;;
        --force)
            FORCE=1
            shift
            ;;
        --fail-fast)
            CONTINUE_ON_ERROR=0
            shift
            ;;
        --continue-on-error)
            CONTINUE_ON_ERROR=1
            shift
            ;;
        --include-gnome)
            INCLUDE_GNOME=1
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

if [[ "$DRY_RUN" -eq 0 && "$EUID" -eq 0 ]]; then
    echo "Error: makepkg cannot be run as root. Run this script as your normal user." >&2
    exit 1
fi

mapfile -t ALL_PKGBUILDS < <(find "$ROOT_DIR" -mindepth 2 -maxdepth 2 -name PKGBUILD | sort)
PKGBUILDS=()
for pb in "${ALL_PKGBUILDS[@]}"; do
    pkg_name="$(basename "$(dirname "$pb")")"
    if [[ -n "$TARGET_PKG" && "$pkg_name" != "$TARGET_PKG" ]]; then
        continue
    fi
    if [[ "$INCLUDE_GNOME" -eq 0 && "$pkg_name" == "quick-settings-tray" ]]; then
        continue
    fi
    PKGBUILDS+=("$pb")
done

if [[ "${#PKGBUILDS[@]}" -eq 0 ]]; then
    if [[ -n "$TARGET_PKG" ]]; then
        echo "No PKGBUILD found for package '${TARGET_PKG}' under ${ROOT_DIR}." >&2
    else
        echo "No PKGBUILD files found under ${ROOT_DIR}." >&2
    fi
    exit 1
fi

if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[dry-run] Found ${#PKGBUILDS[@]} packages:"
    for pb in "${PKGBUILDS[@]}"; do
        echo "  - $(basename "$(dirname "$pb")")"
    done
    exit 0
fi

if ! command -v makepkg >/dev/null 2>&1; then
    echo "Error: 'makepkg' is not installed (run on Arch Linux)." >&2
    exit 1
fi

# 1. Collect all dependencies across all PKGBUILDs and install missing ones in ONE sudo call.
mapfile -t ALL_DEPS < <(
    python3 - "${PKGBUILDS[@]}" <<'PY'
import subprocess, sys
deps = set()
for pb in sys.argv[1:]:
    out = subprocess.check_output(
        ['bash', '-c', f'source "{pb}"; printf "%s\\n" "${{depends[@]}}" "${{makedepends[@]}}" "${{checkdepends[@]}}"'],
        text=True
    )
    for line in out.splitlines():
        d = line.strip()
        if d:
            deps.add(d)
for d in sorted(deps):
    print(d)
PY
)

if [[ "${#ALL_DEPS[@]}" -gt 0 ]]; then
    mapfile -t MISSING_DEPS < <(pacman -T "${ALL_DEPS[@]}" || true)
    if [[ "${#MISSING_DEPS[@]}" -gt 0 ]]; then
        echo "==> Installing ${#MISSING_DEPS[@]} missing dependencies in one batch..."
        sudo pacman -S --needed --noconfirm "${MISSING_DEPS[@]}"
    fi
fi

# 2. Build all discovered packages as normal user (no sudo prompts during builds).
MAKEPKG_FLAGS=(--noconfirm)
[[ "$FORCE" -eq 1 ]] && MAKEPKG_FLAGS+=(-f)

SUCCEEDED=()
SKIPPED=()
FAILED=()
BUILT_PKGS=()

for pb in "${PKGBUILDS[@]}"; do
    pkg_dir="$(dirname "$pb")"
    pkg_name="$(basename "$pkg_dir")"
    idx=$(( ${#SUCCEEDED[@]} + ${#SKIPPED[@]} + ${#FAILED[@]} + 1 ))

    # Query actual package names (not directory aliases) and full Arch versions.
    mapfile -t PACKAGE_META < <(cd "$pkg_dir" && bash -c 'source ./PKGBUILD; printf "%s\n" "${epoch:+$epoch:}$pkgver-$pkgrel" "${pkgname[@]}"')
    if [[ "$FORCE" -eq 0 && "$BUILD_ONLY" -eq 0 && "${#PACKAGE_META[@]}" -gt 1 ]]; then
        pkg_ver="${PACKAGE_META[0]}"
        all_current=1
        for actual_name in "${PACKAGE_META[@]:1}"; do
            installed_ver="$(pacman -Q "$actual_name" 2>/dev/null | awk '{print $2}' || true)"
            if [[ -z "$installed_ver" ]] || [[ "$(vercmp "$installed_ver" "$pkg_ver")" -lt 0 ]]; then
                all_current=0
                break
            fi
        done
        # Pinned VCS recipes can use non-monotonic hash-derived versions.
        if [[ "$pkg_name" == "xenia" && "$installed_ver" != "$pkg_ver" ]]; then
            all_current=0
        fi
        if [[ "$all_current" -eq 1 ]]; then
            echo "==> [${idx}/${#PKGBUILDS[@]}] Skipping ${pkg_name} (installed version current)"
            SKIPPED+=("$pkg_name")
            continue
        fi
    fi

    mapfile -t EXPECTED_PKGS < <(cd "$pkg_dir" && makepkg --packagelist)
    ALL_BUILT=1
    for pkgfile in "${EXPECTED_PKGS[@]}"; do
        if [[ ! -f "$pkgfile" ]]; then
            ALL_BUILT=0
            break
        fi
    done

    if [[ "$FORCE" -eq 0 && "$ALL_BUILT" -eq 1 && "${#EXPECTED_PKGS[@]}" -gt 0 ]]; then
        pkg_ver="$(bash -c "source \"$pb\"; echo \"\${pkgver}-\${pkgrel}\"")"
        installed_ver="$(pacman -Q "$pkg_name" 2>/dev/null | awk '{print $2}' || true)"
        if [[ "$BUILD_ONLY" -eq 0 && "$installed_ver" == "$pkg_ver" ]]; then
            echo "==> [${idx}/${#PKGBUILDS[@]}] Skipping ${pkg_name} (already built and installed: ${pkg_ver})"
        else
            echo "==> [${idx}/${#PKGBUILDS[@]}] Using existing build for ${pkg_name} (queued for install)"
            BUILT_PKGS+=("${EXPECTED_PKGS[@]}")
        fi
        SKIPPED+=("$pkg_name")
        continue
    fi

    echo ""
    echo "==> [${idx}/${#PKGBUILDS[@]}] Building ${pkg_name}..."
    if (cd "$pkg_dir" && makepkg "${MAKEPKG_FLAGS[@]}"); then
        SUCCEEDED+=("$pkg_name")
        for pkgfile in "${EXPECTED_PKGS[@]}"; do
            [[ -f "$pkgfile" ]] && BUILT_PKGS+=("$pkgfile")
        done
    else
        FAILED+=("$pkg_name")
        echo "FAILED: ${pkg_name}" >&2
        if [[ "$CONTINUE_ON_ERROR" -eq 0 ]]; then
            exit 1
        fi
    fi
done

# 3. Install all built packages in ONE sudo pacman -U call.
if [[ "$BUILD_ONLY" -eq 0 && "${#BUILT_PKGS[@]}" -gt 0 ]]; then
    echo ""
    echo "==> Installing ${#BUILT_PKGS[@]} built packages in one batch..."
    sudo pacman -U --needed --noconfirm "${BUILT_PKGS[@]}"
fi

echo ""
echo "=== Build Summary ==="
echo "Built (${#SUCCEEDED[@]}):     ${SUCCEEDED[*]:-none}"
echo "Skipped (${#SKIPPED[@]}):   ${SKIPPED[*]:-none}"
if [[ "${#FAILED[@]}" -gt 0 ]]; then
    echo "Failed (${#FAILED[@]}): ${FAILED[*]}" >&2
    exit 1
fi
