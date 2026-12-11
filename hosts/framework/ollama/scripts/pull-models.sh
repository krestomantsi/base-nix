#!/usr/bin/env bash
# Pull curated high-tok/s models for Strix Halo via Ollama.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=../config/profiles.env
source "$PROJECT_DIR/config/profiles.env"

OLLAMA_URL="${OLLAMA_URL:-http://127.0.0.1:11434}"

usage() {
  cat <<EOF
Usage: $0 [--profile NAME | --model TAG] [--list] [--force]

Profiles:
  inkling        Default: inkling-2-mini:26b-a5b-iq4_NL (~19 GB, 79.2% SWE-Bench Verified)
  speed-coding   inkling-2-mini + flint-1.1:40b-a2b-q4_K_M + qwen3-coder-next:q4_K_M
  flagship       qwen3.5:122b-a10b-q4_K_M + qwen3-coder-next:q4_K_M (needs 112 GiB GTT)
  balanced       inkling-2-mini + gpt-oss:120b + gemma4:26b-a4b-it-q8_0
  nemotron       nemotron-3.5-super:120b-a12b-q4_K_M (~90 GB, 1M ctx, vision)
  qwen4          qwen4:35b-a3b-q4_K_M (~37 GB, requires Ollama >= 0.40.21)

Options:
  --profile NAME   Pull all models in a curated profile (default: ${DEFAULT_PROFILE})
  --model TAG      Pull an explicit Ollama model tag (can be passed multiple times)
  --list           List available profiles and exit
  --force          Pull even if current live GTT < recommended minimum
  -h, --help       Show this help
EOF
}

ver_ge() {
  # Returns 0 if version $1 >= $2 (numeric dotted versions)
  python3 - "$1" "$2" <<'PY'
import sys, re
def parse(v):
    m = re.search(r'(\d+(?:\.\d+)*)', v)
    return tuple(int(x) for x in m.group(1).split('.')) if m else (0,)
sys.exit(0 if parse(sys.argv[1]) >= parse(sys.argv[2]) else 1)
PY
}

get_live_gtt_gib() {
  for f in /sys/class/drm/card*/device/mem_info_gtt_total; do
    if [[ -f "$f" ]]; then
      echo $(( $(cat "$f") / 1024 / 1024 / 1024 ))
      return
    fi
  done
  echo 0
}

PROFILE="$DEFAULT_PROFILE"
FORCE=0
CUSTOM_MODELS=()

while (( $# > 0 )); do
  case "$1" in
    --profile)
      PROFILE="${2:-}"
      shift 2
      ;;
    --model)
      CUSTOM_MODELS+=("${2:-}")
      shift 2
      ;;
    --list)
      for p in inkling speed-coding flagship balanced nemotron qwen4; do
        printf '\n[%s]\n' "$p"
        while IFS='|' read -r tag min_gtt min_ver desc; do
          [[ -z "${tag// /}" ]] && continue
          printf '  %-38s (>=%3s GiB GTT, ollama >=%-7s) %s\n' "$tag" "$min_gtt" "$min_ver" "$desc"
        done <<< "${PROFILE_MODELS[$p]}"
      done
      exit 0
      ;;
    --force)
      FORCE=1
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

if ! command -v ollama >/dev/null 2>&1; then
  echo "Error: ollama CLI not found. Run ./scripts/setup.sh first." >&2
  exit 1
fi

if ! curl -fsS --max-time 3 "${OLLAMA_URL}/api/version" >/dev/null 2>&1; then
  echo "Error: Ollama server is not responding at ${OLLAMA_URL}. Check: systemctl status ollama" >&2
  exit 1
fi

OLLAMA_VER="$(curl -fsS "${OLLAMA_URL}/api/version" | python3 -c 'import sys,json; print(json.load(sys.stdin).get("version","0.0.0"))')"
LIVE_GTT_GIB="$(get_live_gtt_gib)"
printf 'Ollama server version: %s | Live GTT: %d GiB\n' "$OLLAMA_VER" "$LIVE_GTT_GIB"

if (( ${#CUSTOM_MODELS[@]} > 0 )); then
  for tag in "${CUSTOM_MODELS[@]}"; do
    printf '\n==> Pulling %s\n' "$tag"
    ollama pull "$tag"
  done
  exit 0
fi

if [[ -z "${PROFILE_MODELS[$PROFILE]+x}" ]]; then
  echo "Error: unknown profile '$PROFILE'. Run $0 --list to see profiles." >&2
  exit 2
fi

printf '==> Pulling profile: %s\n' "$PROFILE"
while IFS='|' read -r tag min_gtt min_ver desc; do
  [[ -z "${tag// /}" ]] && continue
  printf '\n--- %s ---\n%s\n' "$tag" "$desc"

  if ! ver_ge "$OLLAMA_VER" "$min_ver"; then
    echo "Skipping $tag: requires Ollama >= $min_ver (running $OLLAMA_VER)." >&2
    echo "Run /home/nick/base-nix/hosts/framework/rebuild.sh once nixos-unstable ships >= $min_ver." >&2
    continue
  fi

  if (( LIVE_GTT_GIB > 0 && LIVE_GTT_GIB < min_gtt && FORCE == 0 )); then
    echo "Warning: $tag recommends >= ${min_gtt} GiB GTT, but live GTT is ${LIVE_GTT_GIB} GiB."
    echo "It will download now and run at full GPU offload after you reboot (or pass --force to skip this notice)."
  fi

  ollama pull "$tag"

  # Create the ready-to-use `inkling-2-mini` alias tuned for 500k context on Strix Halo
  # (num_batch=512 keeps compute buffer ~53 GiB so 500k context fits in 112 GiB GTT at 100% GPU;
  # on Ollama < 0.40.19, also sets draft_num_predict=0 to bypass the DFlash tensor shape mismatch).
  if [[ "$tag" == "inkling-2-mini:26b-a5b-iq4_NL" ]]; then
    echo "Configuring zero-overhead alias 'inkling-2-mini' (num_ctx=500000, num_batch=512)..."
    mf="$(mktemp)"
    {
      printf 'FROM %s\n' "$tag"
      printf 'PARAMETER num_ctx 500000\n'
      printf 'PARAMETER num_batch 512\n'
      if ! ver_ge "$OLLAMA_VER" "0.40.19"; then
        printf 'PARAMETER draft_num_predict 0\n'
      fi
    } > "$mf"
    ollama create inkling-2-mini -f "$mf"
    rm -f "$mf"
  fi

  # Create a ready-to-use `flint-1.1` alias unlocked to its full 262K native context (~25 GB total).
  if [[ "$tag" == "flint-1.1:40b-a2b-q4_K_M" ]]; then
    echo "Configuring zero-overhead alias 'flint-1.1' (num_ctx=262144)..."
    mf="$(mktemp)"
    printf 'FROM %s\nPARAMETER num_ctx 262144\n' "$tag" > "$mf"
    ollama create flint-1.1 -f "$mf"
    rm -f "$mf"
  fi

  # Create a ready-to-use `qwen4` alias configured for 500k context.
  if [[ "$tag" == "qwen4:35b-a3b-q4_K_M" ]]; then
    echo "Configuring zero-overhead alias 'qwen4' (num_ctx=500000)..."
    mf="$(mktemp)"
    printf 'FROM %s\nPARAMETER num_ctx 500000\n' "$tag" > "$mf"
    ollama create qwen4 -f "$mf"
    rm -f "$mf"
  fi
done <<< "${PROFILE_MODELS[$PROFILE]}"

printf '\n==> Installed models:\n'
ollama list
