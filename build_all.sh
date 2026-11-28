#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

DRY_RUN=0
BUILD_ONLY=0
FORCE=0
CONTINUE_ON_ERROR=0

usage() {
    cat <<'EOF'
Usage: build_all.sh [OPTIONS]

Build and install every PKGBUILD in this repository one by one using makepkg.

Options:
  --dry-run             List packages in build order without running makepkg
  --build-only          Build packages (makepkg -s) without installing (-i)
  --force               Pass -f to makepkg to rebuild existing packages
  --continue-on-error   Continue building remaining packages if one fails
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
        --continue-on-error)
            CONTINUE_ON_ERROR=1
            shift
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

mapfile -t PKGBUILDS < <(find "$ROOT_DIR" -mindepth 2 -maxdepth 2 -name PKGBUILD | sort)

if [[ "${#PKGBUILDS[@]}" -eq 0 ]]; then
    echo "No PKGBUILD files found under ${ROOT_DIR}." >&2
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

# Authenticate sudo once and keep the credential timestamp alive for all 24 builds
sudo -v
(
    while true; do
        sudo -n true
        sleep 50
        kill -0 "$$" 2>/dev/null || exit 0
    done
) 2>/dev/null &
SUDO_KEEPALIVE_PID=$!
trap 'kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true' EXIT

MAKEPKG_FLAGS=(-s --needed --noconfirm)
[[ "$BUILD_ONLY" -eq 0 ]] && MAKEPKG_FLAGS+=(-i)
[[ "$FORCE" -eq 1 ]] && MAKEPKG_FLAGS+=(-f)

SUCCEEDED=()
FAILED=()

for pb in "${PKGBUILDS[@]}"; do
    pkg_dir="$(dirname "$pb")"
    pkg_name="$(basename "$pkg_dir")"
    echo ""
    echo "==> [${#SUCCEEDED[@]}/${#PKGBUILDS[@]}] Building ${pkg_name}..."
    if (cd "$pkg_dir" && makepkg "${MAKEPKG_FLAGS[@]}"); then
        SUCCEEDED+=("$pkg_name")
    else
        FAILED+=("$pkg_name")
        echo "FAILED: ${pkg_name}" >&2
        if [[ "$CONTINUE_ON_ERROR" -eq 0 ]]; then
            exit 1
        fi
    fi
done

echo ""
echo "=== Build Summary ==="
echo "Succeeded (${#SUCCEEDED[@]}): ${SUCCEEDED[*]:-none}"
if [[ "${#FAILED[@]}" -gt 0 ]]; then
    echo "Failed (${#FAILED[@]}): ${FAILED[*]}" >&2
    exit 1
fi
