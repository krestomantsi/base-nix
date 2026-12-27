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

# 2. Install NixOS module, rebuild, pull Qwen4-35B-A3B (Q6_K), and run diagnostics
./scripts/setup.sh

# 3. Chat immediately (500k context alias)
ollama run qwen4

# 4. Measure actual prefill (pp) and generation (tg) tokens/sec + verify 100% GPU offload
./scripts/benchmark.sh
```

> **Note on rebooting:** Reboot once after the first `setup.sh` / `rebuild.sh` to activate the **112 GiB** `ttm.pages_limit` kernel parameter so `qwen4` (`Q6_K`, ~52 GB + 500k context KV cache) runs at 100% GPU offload.

## Switching Backends (ROCm vs. Vulkan) & Comparing Speed

```bash
# Benchmark current backend (ROCm by default)
./scripts/benchmark.sh --model qwen4

# Switch to Mesa RADV Vulkan and benchmark again
./scripts/setup.sh --backend vulkan --no-pull --benchmark

# Switch back to ROCm
./scripts/setup.sh --backend rocm --no-pull --benchmark
```

## Model Profile

```bash
./scripts/pull-models.sh --list
./scripts/pull-models.sh --profile qwen4          # hf.co/lmstudio-community/Qwen4-35B-A3B-GGUF:Q6_K (~52 GB, 500k ctx `qwen4` alias)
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
