#!/usr/bin/env bash
# Measure real prompt prefill (pp tok/s), token generation (tg tok/s), load time,
# and GPU offload percentage on Strix Halo via Ollama's HTTP API.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=../config/profiles.env
source "$PROJECT_DIR/config/profiles.env"

OLLAMA_URL="${OLLAMA_URL:-http://127.0.0.1:11434}"
NUM_PREDICT="${NUM_PREDICT:-256}"
NUM_CTX="${NUM_CTX:-32768}"
MODELS=()
INCLUDE_LONG=1

usage() {
  cat <<EOF
Usage: $0 [--model TAG ...] [--tokens N] [--ctx N] [--short-only]

Options:
  --model TAG    Model tag to benchmark (repeatable). Defaults to all installed models
                 (or ${DEFAULT_MODEL} if specified).
  --tokens N     Max output tokens per run (default: ${NUM_PREDICT})
  --ctx N        Context window for benchmark request (default: ${NUM_CTX})
  --short-only   Skip the ~4K-token long-context prefill benchmark
  -h, --help     Show this help
EOF
}

while (( $# > 0 )); do
  case "$1" in
    --model)
      MODELS+=("${2:-}")
      shift 2
      ;;
    --tokens)
      NUM_PREDICT="${2:-}"
      shift 2
      ;;
    --ctx)
      NUM_CTX="${2:-}"
      shift 2
      ;;
    --short-only)
      INCLUDE_LONG=0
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

if ! curl -fsS --max-time 3 "${OLLAMA_URL}/api/version" >/dev/null 2>&1; then
  echo "Error: Ollama server is not reachable at ${OLLAMA_URL}." >&2
  exit 1
fi

python3 - "$OLLAMA_URL" "$NUM_PREDICT" "$NUM_CTX" "$INCLUDE_LONG" "${MODELS[@]}" <<'PY'
import json, sys, time, urllib.error, urllib.request

url = sys.argv[1].rstrip("/")
num_predict = int(sys.argv[2])
num_ctx = int(sys.argv[3])
include_long = sys.argv[4] == "1"
models = sys.argv[5:]

def get_json(path):
    with urllib.request.urlopen(f"{url}{path}", timeout=30) as r:
        return json.loads(r.read().decode("utf-8"))

def post_json(path, payload):
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        f"{url}{path}",
        data=data,
        headers={"Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(req, timeout=600) as r:
            return json.loads(r.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", errors="replace").strip()
        print(f"HTTP {e.code} from {path}: {body}", file=sys.stderr)
        sys.exit(1)

if not models:
    tags = get_json("/api/tags").get("models", [])
    models = [m["name"] for m in tags]
    if not models:
        print("No models installed. Run ./scripts/pull-models.sh first.", file=sys.stderr)
        sys.exit(1)

short_prompt = (
    "Write a concise, production-quality Rust function implementing an LRU cache "
    "with O(1) get and put using only the standard library, plus unit tests."
)

# ~4,000-token realistic code/log prefill workload to measure ROCm vs Vulkan prefill throughput.
long_block = (
    "fn process_event(id: u64, payload: &[u8], retries: u32) -> Result<usize, &'static str> {\n"
    "    if payload.is_empty() { return Err(\"empty payload\"); }\n"
    "    let checksum: u64 = payload.iter().fold(id, |acc, &b| acc.wrapping_mul(31).wrapping_add(b as u64));\n"
    "    if retries > 5 && checksum % 7 == 0 { return Err(\"transient backoff\"); }\n"
    "    Ok((checksum as usize) ^ payload.len())\n"
    "}\n"
)
long_prompt = (
    "Review the following repeated Rust module snippets and summarize in 5 bullet points "
    "the 3 highest-impact correctness or performance improvements:\n\n"
    + (long_block * 55)
)

ver = get_json("/api/version").get("version", "unknown")
print(f"Ollama {ver} @ {url} | num_ctx={num_ctx} | num_predict={num_predict}")
print("=" * 98)
print(f"{'Model':<32} {'Test':<7} {'Load(s)':>7} {'PP tok/s':>10} {'TG tok/s':>10} {'Tokens':>8} {'GPU%':>6}")
print("-" * 98)

def run_case(model, label, prompt):
    payload = {
        "model": model,
        "prompt": prompt,
        "stream": False,
        "keep_alive": "15m",
        "options": {
            "num_predict": num_predict,
            "num_ctx": num_ctx,
            "temperature": 0.0,
        },
    }
    res = post_json("/api/generate", payload)
    load_s = res.get("load_duration", 0) / 1e9
    pp_cnt = res.get("prompt_eval_count", 0)
    pp_ns = res.get("prompt_eval_duration", 0)
    tg_cnt = res.get("eval_count", 0)
    tg_ns = res.get("eval_duration", 0)

    pp_tps = (pp_cnt / (pp_ns / 1e9)) if pp_ns > 0 else 0.0
    tg_tps = (tg_cnt / (tg_ns / 1e9)) if tg_ns > 0 else 0.0

    # Check GPU offload ratio from /api/ps
    gpu_pct = "?"
    try:
        ps = get_json("/api/ps").get("models", [])
        candidates = {model, f"{model}:latest"}
        for entry in ps:
            if entry.get("name") in candidates or entry.get("model") in candidates:
                total = entry.get("size", 0)
                vram = entry.get("size_vram", 0)
                if total > 0:
                    gpu_pct = f"{round(100.0 * vram / total)}%"
                break
    except Exception:
        pass

    print(f"{model:<32} {label:<7} {load_s:>7.2f} {pp_tps:>10.1f} {tg_tps:>10.1f} {tg_cnt:>8d} {gpu_pct:>6}")

for model in models:
    # Warm-up (loads weights into GPU memory so short/long reflect steady-state + cold load)
    run_case(model, "cold", short_prompt)
    run_case(model, "warm", short_prompt)
    if include_long:
        run_case(model, "long4k", long_prompt)

print("=" * 98)
PY
