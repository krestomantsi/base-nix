# strix-halo-ollama

Declarative NixOS + script setup for maximum-throughput local AI inference with **Ollama** on **AMD Strix Halo** (**Ryzen AI Max+ 395 / Radeon 8060S, `gfx1151`, 128 GB unified memory**).

## Why This Tuning Matters on Strix Halo

1. **Unlocks 112 GiB of Unified GPU Memory (vs. 62.5 GiB Linux Default):**
   With a small 512 MiB BIOS VRAM carveout, Linux leaves all 125 GiB available to the OS at idle, while `ttm.pages_limit`, `ttm.page_pool_size`, and `amdgpu.gttsize` allow the Radeon 8060S to dynamically allocate up to **112 GiB** for large MoE models and huge KV caches.
2. **ROCm 7.2+ Native `gfx1151` Default + 1-Command Vulkan Switch:**
   `pkgs.ollama-rocm` and `pkgs.ollama-vulkan` are both cached on `cache.nixos.org` (no local compilation). ROCm is enabled by default for faster long-context prompt prefill (`pp`) and Flash Attention; you can switch to Mesa RADV Vulkan anytime to compare tok/s directly with `benchmark.sh`.
3. **Zero-Friction Storage on `/mnt/fakedrive`:**
   Models live in `/mnt/fakedrive/ollama/models` under a static `ollama:ollama` system user with a minimal traverse-only ACL (`u:ollama:--x`) on `/mnt/fakedrive`, keeping `/mnt/fakedrive` mode `0700` for everyone else.
4. **Bandwidth-Optimal MoE Models + Inference Tuning:**
   Strix Halo has ~256 GB/s LPDDR5X-8000 bandwidth. Sparse MoE models give frontier quality at high tok/s, paired with:
   - `OLLAMA_FLASH_ATTENTION=1`
   - `OLLAMA_KV_CACHE_TYPE=q8_0`
   - `OLLAMA_MAX_LOADED_MODELS=1` & `OLLAMA_NUM_PARALLEL=1`
   - `OLLAMA_CONTEXT_LENGTH=65536`
   - `OLLAMA_KEEP_ALIVE=30m`

## Quickstart

```bash
cd ~/base-nix/hosts/framework/ollama

# 1. Preview what will happen (optional)
./scripts/setup.sh --dry-run

# 2. Install NixOS module, rebuild, pull inkling-2-mini:26b-a5b-iq4_NL, and run diagnostics
./scripts/setup.sh

# 3. Chat immediately
ollama run inkling-2-mini:26b-a5b-iq4_NL

# 4. Measure actual prefill (pp) and generation (tg) tokens/sec + verify 100% GPU offload
./scripts/benchmark.sh
```

> **Note on rebooting:** `inkling-2-mini:26b-a5b-iq4_NL` (~19 GB) runs at 100% GPU offload immediately after `setup.sh`. Reboot once to activate the **112 GiB** `ttm.pages_limit` kernel parameter before running 65–90 GB models (`qwen3.5:122b`, `gpt-oss:120b`, `nemotron-3.5-super`).

## Switching Backends (ROCm vs. Vulkan) & Comparing Speed

```bash
# Benchmark current backend (ROCm by default)
./scripts/benchmark.sh --model inkling-2-mini:26b-a5b-iq4_NL

# Switch to Mesa RADV Vulkan and benchmark again
./scripts/setup.sh --backend vulkan --no-pull --benchmark

# Switch back to ROCm
./scripts/setup.sh --backend rocm --no-pull --benchmark
```

## Curated Model Profiles

```bash
./scripts/pull-models.sh --list
./scripts/pull-models.sh --profile speed-coding   # inkling-2-mini + flint-1.1:40b-a2b + qwen3-coder-next
./scripts/pull-models.sh --profile flagship       # qwen3.5:122b-a10b + qwen3-coder-next (after reboot)
./scripts/pull-models.sh --profile balanced       # inkling-2-mini + gpt-oss:120b + gemma4:26b-a4b-it-q8_0
./scripts/pull-models.sh --profile qwen4          # qwen4:35b-a3b-q4_K_M (requires Ollama >= 0.40.21)
```

## Diagnostics

```bash
./scripts/doctor.sh
```

## Layout

```text
strix-halo-ollama/
├── README.md
├── config/
│   └── profiles.env           # Curated MoE model profiles & GTT/version gates
├── nix/
│   └── ollama-strix-halo.nix  # Declarative NixOS module installed to hosts/framework/services/ollama.nix
└── scripts/
    ├── setup.sh               # End-to-end installer + NixOS rebuild orchestrator
    ├── doctor.sh              # Verifies GTT unlock, /dev/kfd, storage, service & GPU offload
    ├── pull-models.sh         # Curated model profile downloader
    └── benchmark.sh           # Measures pp tok/s, tg tok/s, load time & GPU offload %
```
