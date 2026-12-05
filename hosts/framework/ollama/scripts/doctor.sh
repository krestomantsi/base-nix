#!/usr/bin/env bash
# Diagnostic check for Strix Halo (gfx1151) + NixOS + Ollama local AI setup.
set -euo pipefail

OLLAMA_URL="${OLLAMA_URL:-http://127.0.0.1:11434}"
MODELS_DIR="${MODELS_DIR:-/mnt/fakedrive/ollama/models}"

ok()   { printf '\033[1;32m[OK]\033[0m   %s\n' "$*"; }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31m[FAIL]\033[0m %s\n' "$*"; }
hdr()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

hdr "Hardware & Kernel"
printf 'Kernel: %s\n' "$(uname -r)"
printf 'CPU:    %s\n' "$(lscpu | awk -F: '/Model name/ {gsub(/^[ \t]+/, "", $2); print $2; exit}')"
printf 'RAM:    %s\n' "$(free -h | awk '/^Mem:/ {print $2 " total, " $7 " available"}')"

hdr "Unified GPU Memory (GTT / TTM)"
CARD_DIR=""
for d in /sys/class/drm/card*/device; do
  if [[ -f "$d/mem_info_gtt_total" ]]; then
    CARD_DIR="$d"
    break
  fi
done

if [[ -n "$CARD_DIR" ]]; then
  vram_bytes="$(cat "$CARD_DIR/mem_info_vram_total")"
  gtt_bytes="$(cat "$CARD_DIR/mem_info_gtt_total")"
  gtt_used="$(cat "$CARD_DIR/mem_info_gtt_used")"
  vram_mib=$(( vram_bytes / 1024 / 1024 ))
  gtt_gib=$(( gtt_bytes / 1024 / 1024 / 1024 ))
  gtt_used_mib=$(( gtt_used / 1024 / 1024 ))
  printf 'VRAM carveout: %d MiB\n' "$vram_mib"
  printf 'GTT total:     %d GiB (used: %d MiB)\n' "$gtt_gib" "$gtt_used_mib"
  if (( gtt_gib >= 96 )); then
    ok "GTT unified memory unlocked (${gtt_gib} GiB >= 96 GiB)"
  else
    warn "GTT is only ${gtt_gib} GiB (Linux default 50%). Reboot after nixos-rebuild switch so ttm.pages_limit takes effect."
  fi
else
  fail "Could not find /sys/class/drm/card*/device/mem_info_gtt_total"
fi

if grep -q 'ttm\.pages_limit=' /proc/cmdline; then
  ok "Kernel cmdline contains ttm.pages_limit: $(grep -oE '(ttm\.[^ ]+|amdgpu\.gttsize=[^ ]+)' /proc/cmdline | tr '\n' ' ')"
else
  warn "Kernel cmdline does not yet contain ttm.pages_limit (reboot needed after rebuild)"
fi

hdr "GPU Device Nodes"
for dev in /dev/kfd /dev/dri/renderD128; do
  if [[ -e "$dev" ]]; then
    ok "$dev present ($(stat -c '%A %U:%G' "$dev"))"
  else
    fail "$dev missing"
  fi
done

hdr "Model Storage"
if [[ -d "$MODELS_DIR" ]]; then
  avail="$(df -h "$MODELS_DIR" | awk 'NR==2 {print $4 " free on " $6}')"
  ok "$MODELS_DIR exists ($avail, $(stat -c '%A %U:%G' "$MODELS_DIR"))"
elif [[ -d "$(dirname "$MODELS_DIR")" ]]; then
  parent="$(dirname "$MODELS_DIR")"
  avail="$(df -h "$parent" | awk 'NR==2 {print $4 " free on " $6}')"
  ok "$parent exists ($avail, $(stat -c '%A %U:%G' "$parent"); subdir owned by ollama)"
else
  warn "$MODELS_DIR does not exist yet"
fi

hdr "Ollama Service & API"
if systemctl is-active --quiet ollama.service 2>/dev/null; then
  ok "ollama.service is active"
  exec_bin="$(systemctl show -p ExecStart --value ollama.service | sed -n 's/.*path=\([^ ;]*\).*/\1/p')"
  [[ -n "$exec_bin" ]] && printf 'Binary: %s\n' "$exec_bin"
  env_line="$(systemctl show -p Environment --value ollama.service)"
  printf 'Tuning: %s\n' "$(printf '%s\n' "$env_line" | tr ' ' '\n' | grep -E '^(OLLAMA_FLASH_ATTENTION|OLLAMA_KV_CACHE_TYPE|OLLAMA_CONTEXT_LENGTH|OLLAMA_VULKAN|OLLAMA_MODELS|OLLAMA_KEEP_ALIVE)=' | tr '\n' ' ')"
else
  fail "ollama.service is not active (run ./scripts/setup.sh or check: journalctl -u ollama -n 50)"
fi

if command -v ollama >/dev/null 2>&1; then
  ok "ollama CLI: $(ollama --version 2>&1)"
else
  fail "ollama CLI not on PATH"
fi

if curl -fsS --max-time 3 "${OLLAMA_URL}/api/version" >/dev/null 2>&1; then
  ver="$(curl -fsS --max-time 3 "${OLLAMA_URL}/api/version")"
  ok "Ollama API reachable at ${OLLAMA_URL} (${ver})"
else
  fail "Ollama API not reachable at ${OLLAMA_URL}"
fi

if command -v ollama >/dev/null 2>&1 && curl -fsS --max-time 3 "${OLLAMA_URL}/api/version" >/dev/null 2>&1; then
  hdr "Installed Models"
  ollama list || true
  hdr "Loaded Models & GPU Offload"
  ollama ps || true
fi
