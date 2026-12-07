#!/usr/bin/env bash
# End-to-end setup script for local Ollama AI inference on NixOS + AMD Strix Halo (128 GB).
#
# What this script does:
#   1. Installs nix/ollama-strix-halo.nix into /home/nick/base-nix/hosts/framework/services/ollama.nix
#   2. Ensures configuration.nix imports ./services/ollama.nix (idempotent, with backup)
#   3. Optionally writes backend / GPU memory / storage overrides cleanly
#   4. Rebuilds NixOS via /home/nick/base-nix/hosts/framework/rebuild.sh switch
#   5. Waits for Ollama API, pulls your selected model profile (default: inkling-2-mini:26b-a5b-iq4_NL)
#   6. Runs doctor.sh (and optionally benchmark.sh)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=../config/profiles.env
source "$PROJECT_DIR/config/profiles.env"

if [[ -z "${HOST_DIR:-}" ]]; then
  if [[ -f "$PROJECT_DIR/../configuration.nix" ]]; then
    HOST_DIR="$(cd "$PROJECT_DIR/.." && pwd)"
  else
    HOST_DIR="/home/nick/base-nix/hosts/framework"
  fi
fi
TARGET_MODULE="$HOST_DIR/services/ollama.nix"
HOST_CONFIG="$HOST_DIR/configuration.nix"
REBUILD_SCRIPT="$HOST_DIR/rebuild.sh"

BACKEND="rocm"
GPU_MEM_GIB="112"
MODELS_DIR="/mnt/fakedrive/ollama/models"
CONTEXT_LENGTH="65536"
PROFILE="$DEFAULT_PROFILE"
DO_REBUILD=1
DO_PULL=1
DO_BENCHMARK=0
DRY_RUN=0

usage() {
  cat <<EOF
Usage: $0 [options]

Options:
  --backend rocm|vulkan   GPU backend (default: ${BACKEND})
  --gpu-mem-gib N         Dynamic GTT/TTM GPU memory limit in GiB (default: ${GPU_MEM_GIB})
  --models-dir PATH       Model storage directory (default: ${MODELS_DIR})
  --ctx N                 Default OLLAMA_CONTEXT_LENGTH (default: ${CONTEXT_LENGTH})
  --profile NAME          Model profile to pull (default: ${PROFILE}; see pull-models.sh --list)
  --no-rebuild            Install NixOS module files only; skip nixos-rebuild
  --no-pull               Skip pulling models after rebuild
  --benchmark             Run scripts/benchmark.sh after pulling
  --dry-run               Print planned actions without modifying files or rebuilding
  -h, --help              Show this help
EOF
}

while (( $# > 0 )); do
  case "$1" in
    --backend)
      BACKEND="${2:-}"
      if [[ "$BACKEND" != "rocm" && "$BACKEND" != "vulkan" ]]; then
        echo "Error: --backend must be 'rocm' or 'vulkan'" >&2
        exit 2
      fi
      shift 2
      ;;
    --gpu-mem-gib)
      GPU_MEM_GIB="${2:-}"
      shift 2
      ;;
    --models-dir)
      MODELS_DIR="${2:-}"
      shift 2
      ;;
    --ctx)
      CONTEXT_LENGTH="${2:-}"
      shift 2
      ;;
    --profile)
      PROFILE="${2:-}"
      shift 2
      ;;
    --no-rebuild)
      DO_REBUILD=0
      shift
      ;;
    --no-pull)
      DO_PULL=0
      shift
      ;;
    --benchmark)
      DO_BENCHMARK=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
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

step() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

if [[ ! -d "$HOST_DIR" || ! -f "$HOST_CONFIG" ]]; then
  echo "Error: NixOS framework host config not found at $HOST_DIR" >&2
  exit 1
fi

step "Configuration Summary"
printf '  Project:        %s\n' "$PROJECT_DIR"
printf '  Host config:    %s\n' "$HOST_CONFIG"
printf '  Target module:  %s\n' "$TARGET_MODULE"
printf '  Backend:        %s\n' "$BACKEND"
printf '  GPU GTT limit:  %s GiB\n' "$GPU_MEM_GIB"
printf '  Models dir:     %s\n' "$MODELS_DIR"
printf '  Context length: %s\n' "$CONTEXT_LENGTH"
printf '  Model profile:  %s\n' "$PROFILE"

if (( DRY_RUN )); then
  echo ""
  echo "[dry-run] Would install $TARGET_MODULE, ensure ./services/ollama.nix is imported in $HOST_CONFIG,"
  echo "[dry-run] run $REBUILD_SCRIPT switch, pull profile '$PROFILE', and run doctor.sh."
  exit 0
fi

step "1/5 Configuring NixOS module at $TARGET_MODULE"
mkdir -p "$(dirname "$TARGET_MODULE")"
if [[ -f "$PROJECT_DIR/nix/ollama-strix-halo.nix" ]]; then
  cp "$PROJECT_DIR/nix/ollama-strix-halo.nix" "$TARGET_MODULE"
elif [[ ! -f "$TARGET_MODULE" ]]; then
  echo "Error: NixOS module not found at $TARGET_MODULE or $PROJECT_DIR/nix/ollama-strix-halo.nix" >&2
  exit 1
fi

# Apply chosen defaults directly into the installed copy so re-running setup.sh with
# --backend vulkan / --gpu-mem-gib / --models-dir / --ctx updates cleanly without cluttering configuration.nix.
python3 - "$TARGET_MODULE" "$BACKEND" "$GPU_MEM_GIB" "$MODELS_DIR" "$CONTEXT_LENGTH" <<'PY'
import pathlib, re, sys

path = pathlib.Path(sys.argv[1])
backend, gpu_mem, models_dir, ctx_len = sys.argv[2:6]
text = path.read_text()

text = re.sub(r'(backend = lib\.mkOption \{.*?default = )"[^"]+"(;)', rf'\g<1>"{backend}"\2', text, count=1, flags=re.S)
text = re.sub(r'(gpuMemoryGiB = lib\.mkOption \{.*?default = )\d+(;)', rf'\g<1>{gpu_mem}\2', text, count=1, flags=re.S)
text = re.sub(r'(modelsDir = lib\.mkOption \{.*?default = )"[^"]+"(;)', rf'\g<1>"{models_dir}"\2', text, count=1, flags=re.S)
text = re.sub(r'(contextLength = lib\.mkOption \{.*?default = )\d+(;)', rf'\g<1>{ctx_len}\2', text, count=1, flags=re.S)

path.write_text(text)
PY
echo "Installed $TARGET_MODULE"

step "2/5 Ensuring $HOST_CONFIG imports ./services/ollama.nix"
if grep -qE '^\s*\./services/ollama\.nix\b' "$HOST_CONFIG"; then
  echo "Already imported in $HOST_CONFIG"
else
  backup="${TMPDIR:-/tmp}/framework-configuration.nix.bak.$(date +%Y%m%d-%H%M%S)"
  cp "$HOST_CONFIG" "$backup"
  echo "Backed up $HOST_CONFIG -> $backup"
  python3 - "$HOST_CONFIG" <<'PY'
import pathlib, re, sys

path = pathlib.Path(sys.argv[1])
text = path.read_text()

# Insert ./services/ollama.nix right after ../common/flatpak.nix (or before the closing ] of imports)
m = re.search(r'(imports\s*=\s*\[\s*.*?)(\n\s*\];)', text, flags=re.S)
if not m:
    print("Error: could not locate imports = [ ... ]; block in configuration.nix", file=sys.stderr)
    sys.exit(1)

new_block = m.group(1) + "\n      ./services/ollama.nix" + m.group(2)
updated = text[:m.start()] + new_block + text[m.end():]
path.write_text(updated)
PY
  echo "Added ./services/ollama.nix to imports in $HOST_CONFIG"
fi

if (( DO_REBUILD )); then
  step "3/5 Rebuilding NixOS via $REBUILD_SCRIPT switch"
  "$REBUILD_SCRIPT" switch
else
  step "3/5 Skipping NixOS rebuild (--no-rebuild)"
  echo "Run manually when ready: $REBUILD_SCRIPT switch"
  exit 0
fi

step "4/5 Waiting for Ollama API to come online"
for i in $(seq 1 30); do
  if curl -fsS --max-time 2 http://127.0.0.1:11434/api/version >/dev/null 2>&1; then
    echo "Ollama is ready: $(curl -fsS http://127.0.0.1:11434/api/version)"
    break
  fi
  if (( i == 30 )); then
    echo "Error: Ollama did not respond within 30s. Inspect logs with: journalctl -u ollama -n 50" >&2
    exit 1
  fi
  sleep 1
done

if (( DO_PULL )); then
  step "5/5 Pulling model profile: $PROFILE"
  "$SCRIPT_DIR/pull-models.sh" --profile "$PROFILE"
else
  step "5/5 Skipping model pull (--no-pull)"
fi

"$SCRIPT_DIR/doctor.sh"

if (( DO_BENCHMARK )); then
  step "Running Benchmark"
  if [[ "$PROFILE" == "inkling" ]] && ollama list | awk 'NR>1 {print $1}' | grep -qx 'inkling-2-mini:latest'; then
    "$SCRIPT_DIR/benchmark.sh" --model inkling-2-mini
  elif [[ "$PROFILE" == "qwen4" ]]; then
    "$SCRIPT_DIR/benchmark.sh" --model qwen4:35b-a3b-q4_K_M
  else
    "$SCRIPT_DIR/benchmark.sh"
  fi
fi

if ! grep -q 'ttm\.pages_limit=' /proc/cmdline; then
  printf '\n\033[1;33mNOTE:\033[0m Your kernel params for the %s GiB unified GPU memory unlock are now installed.\n' "$GPU_MEM_GIB"
  printf '      - %s (~19 GB) works right now even before rebooting.\n' "$DEFAULT_MODEL"
  printf '      - Reboot once to activate the full %s GiB GTT pool for 65–90 GB heavyweight models.\n' "$GPU_MEM_GIB"
fi

printf '\nDone! Try running:\n  ollama run %s\n' "$DEFAULT_MODEL"
