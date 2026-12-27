#!/usr/bin/env bash
# Remote-rebuild the Raspberry Pi from this host (laptop / framework).
#
# Evaluates the aarch64-linux Pi system locally and builds on the Pi by default
# (x86_64 hosts without binfmt/aarch64 emulation cannot build aarch64 locally).
# Set BUILD_HOST=localhost if you have aarch64 emulation or cross-building set up.
#
# Prereqs (one-time):
#   * SSH key auth to the Pi as a sudo-capable user (PermitRootLogin is disabled
#     in hosts/raspberry/configuration.nix, so REMOTE_USER defaults to nick).
#   * Same nixpkgs revision on both hosts — this script mirrors rebuild.sh's
#     channel path so the evaluated nixpkgs matches what the Pi uses.
#
# Usage:
#   ./rebuild_pi.sh                 # switch (activate) remotely
#   ./rebuild_pi.sh boot            # build + activate, boot into it next reboot
#   ./rebuild_pi.sh test            # activate without making it the boot default
#   ./rebuild_pi.sh build           # build the system closure only
#   ./rebuild_pi.sh dry-activate    # evaluate + build, show what would change
#   BUILD_HOST=localhost ./rebuild_pi.sh   # build locally (needs aarch64 binfmt)
#
# Env overrides:
#   REMOTE_HOST   default: rasberrypi (matches ~/.ssh/config); set an IP or
#                 hostname to override.
#   REMOTE_USER   default: nick (sudo user; root SSH login is disabled).
#   BUILD_HOST    default: $REMOTE_USER@$REMOTE_HOST (build on the Pi itself).
#   NIXPKGS       explicit nixpkgs path; otherwise read from root's channel.

set -euo pipefail

HOST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SYSTEM="$HOST_DIR/default.nix"

ACTION="${1:-switch}"
case "$ACTION" in
    switch|boot|test|build|dry-activate|dry-build) ;;
    -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
    *) echo "unknown action: $ACTION (see --help)" >&2; exit 2 ;;
esac

REMOTE_HOST="${REMOTE_HOST:-rasberrypi}"
REMOTE_USER="${REMOTE_USER:-nick}"
TARGET="${REMOTE_USER}@${REMOTE_HOST}"
BUILD_HOST="${BUILD_HOST:-$TARGET}"

# Mirror rebuild.sh: refresh root's nixos-unstable channel so the nixpkgs we
# evaluate against matches what the Pi would pull. Uses the local root channel.
CHANNEL_PATH="/nix/var/nix/profiles/per-user/root/channels/nixos"
if [[ -z "${NIXPKGS:-}" ]]; then
    if (( EUID == 0 )); then
        echo "==> updating root's nixos channel to nixos-unstable"
        nix-channel --add https://nixos.org/channels/nixos-unstable nixos
        nix-channel --update nixos
    else
        echo "==> using existing root nixos channel (run without sudo to keep your SSH key)"
    fi
    NIXPKGS="$(readlink -f "$CHANNEL_PATH" 2>/dev/null || echo "")"
fi

if [[ -n "${NIXPKGS:-}" && -d "$NIXPKGS/nixos" ]]; then
    echo "==> nixpkgs: $NIXPKGS"
    extra=(-I "nixpkgs=$NIXPKGS" --option tarball-ttl 0)
else
    echo "==> using ambient <nixpkgs>"
    extra=()
fi

elevate_args=()
if [[ "$REMOTE_USER" != "root" && "$ACTION" =~ ^(switch|boot|test|dry-activate)$ ]]; then
    elevate_args=(--sudo)
    if [[ -t 0 ]] && ! ssh -o BatchMode=yes "$TARGET" sh -s <<<"sudo -n true >/dev/null 2>&1"; then
        elevate_args+=(--ask-sudo-password)
    fi
fi

echo "==> nixos-rebuild $ACTION --target-host $TARGET --build-host $BUILD_HOST"
exec nixos-rebuild "$ACTION" \
    -f "$SYSTEM" \
    --target-host "$TARGET" \
    --build-host "$BUILD_HOST" \
    "${elevate_args[@]}" \
    "${extra[@]}"