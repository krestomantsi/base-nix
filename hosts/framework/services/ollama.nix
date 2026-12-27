# Declarative NixOS module for high-throughput local Ollama inference on
# AMD Strix Halo (Ryzen AI Max+ 395 / Radeon 8060S, gfx1151) with 128 GB unified RAM.
#
# Key optimizations:
#   1. Unlocks dynamic unified GPU memory (GTT/TTM) from the 50% Linux default (~62.5 GiB)
#      up to `gpuMemoryGiB` (default 112 GiB), keeping BIOS carveout small (512 MiB) so
#      Linux retains all RAM when models are not loaded.
#   2. Uses ROCm (`pkgs.ollama-rocm`, native gfx1151 on ROCm 7.2+) by default for fast
#      prompt prefill + Flash Attention, with a 1-line toggle to `vulkan` (Mesa RADV).
#   3. Stores models on `/mnt/fakedrive/ollama/models` under a dedicated `ollama` user,
#      using a POSIX traverse ACL so `/mnt/fakedrive` can remain mode 0700.
#   4. Tunes Ollama for maximum single-user tokens/sec (Flash Attention, Q8_0 KV cache,
#      single loaded model, single parallel slot, long keep-alive).
#
# Import in /home/nick/base-nix/hosts/framework/configuration.nix:
#   imports = [ ... ./services/ollama.nix ];
#
# Optional overrides in configuration.nix:
#   services.strixHaloOllama.backend = "vulkan"; # or "rocm" (default)
#   services.strixHaloOllama.gpuMemoryGiB = 112;
#   services.strixHaloOllama.contextLength = 65536;
{ config, pkgs, lib, ... }:

let
  cfg = config.services.strixHaloOllama;

  # 1 GiB = 262,144 pages (4 KiB/page) = 1,024 MiB.
  ttmPages = cfg.gpuMemoryGiB * 262144;
  gttMiB = cfg.gpuMemoryGiB * 1024;

  baseOllamaPkg =
    if cfg.backend == "rocm" then pkgs.ollama-rocm
    else pkgs.ollama-vulkan;

  # Automatically pull the Hydra-cached package from nixos-unstable-small while
  # nixos-unstable is older than 0.40.21 (needed for Qwen4-35B-A3B & Inkling2 DFlash).
  # Once nixos-unstable catches up to >= 0.40.21, lazy eval skips this completely.
  unstableSmallPkgs = import (builtins.fetchTarball "https://channels.nixos.org/nixos-unstable-small/nixexprs.tar.xz") {
    system = pkgs.stdenv.hostPlatform.system;
    config = { allowUnfree = true; };
  };

  ollamaPackage =
    if lib.versionAtLeast baseOllamaPkg.version "0.40.21" then
      baseOllamaPkg
    else if cfg.backend == "rocm" then
      unstableSmallPkgs.ollama-rocm
    else
      unstableSmallPkgs.ollama-vulkan;

  modelsOnFakedrive = lib.hasPrefix "/mnt/fakedrive/" cfg.modelsDir;
  modelsParentDir = builtins.dirOf cfg.modelsDir;
in
{
  options.services.strixHaloOllama = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Strix Halo tuned Ollama service and unified GPU memory unlock.";
    };

    backend = lib.mkOption {
      type = lib.types.enum [ "rocm" "vulkan" ];
      default = "rocm";
      description = ''
        GPU acceleration backend:
        - "rocm": pkgs.ollama-rocm (native gfx1151 via ROCm 7.2+, fastest long-context prefill)
        - "vulkan": pkgs.ollama-vulkan (Mesa RADV, smaller closure, fast token decode)
      '';
    };

    gpuMemoryGiB = lib.mkOption {
      type = lib.types.int;
      default = 112;
      description = ''
        Maximum unified memory (GiB) dynamically allocatable by the Radeon 8060S via GTT/TTM.
        Leaves ~13 GiB for NixOS/COSMIC on a 128 GB (125 GiB usable) Strix Halo system.
        Requires a reboot after the first switch to take effect.
      '';
    };

    modelsDir = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/fakedrive/ollama/models";
      description = "Directory where Ollama stores downloaded model blobs and manifests.";
    };

    host = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = "Bind address for the Ollama HTTP API.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 11434;
      description = "TCP port for the Ollama HTTP API.";
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Open the Ollama port globally in the NixOS firewall (prefer allowedSubnets for LAN-only access).";
    };

    allowedSubnets = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "192.168.1.0/24" ];
      description = ''
        IPv4 CIDR subnets permitted to reach the Ollama TCP port through the NixOS firewall
        without opening the port globally (used when openFirewall = false).
      '';
    };

    contextLength = lib.mkOption {
      type = lib.types.int;
      default = 65536;
      description = ''
        Default context window (OLLAMA_CONTEXT_LENGTH). 65536 is fast and memory-efficient
        with Q8_0 KV cache; raise up to 131072+ for huge repository sessions.
      '';
    };

    kvCacheType = lib.mkOption {
      type = lib.types.enum [ "f16" "q8_0" "q4_0" ];
      default = "q8_0";
      description = "KV cache quantization (q8_0 halves KV bandwidth/memory with negligible quality loss).";
    };

    keepAlive = lib.mkOption {
      type = lib.types.str;
      default = "30m";
      description = "How long to keep loaded models hot in unified GPU memory between requests.";
    };

    maxLoadedModels = lib.mkOption {
      type = lib.types.int;
      default = 1;
      description = "Maximum simultaneously loaded models (1 maximizes available memory and tok/s).";
    };

    numParallel = lib.mkOption {
      type = lib.types.int;
      default = 1;
      description = "Parallel inference slots per model (1 avoids splitting bandwidth or duplicating KV cache).";
    };
  };

  config = lib.mkIf cfg.enable {
    # Unlock unified memory (GTT/TTM) for the Radeon 8060S without a large static BIOS carveout.
    boot.kernelParams = [
      "ttm.pages_limit=${toString ttmPages}"
      "ttm.page_pool_size=${toString ttmPages}"
      "amdgpu.gttsize=${toString gttMiB}"
    ];

    # ROCm OpenCL/HIP ICD for gfx1151 when using the ROCm backend.
    hardware.graphics.extraPackages = lib.mkIf (cfg.backend == "rocm") [
      pkgs.rocmPackages.clr.icd
    ];

    # Useful monitoring utility alongside amdgpu_top / nvtop.
    environment.systemPackages = lib.mkIf (cfg.backend == "rocm") [
      pkgs.rocmPackages.rocm-smi
    ];

    services.ollama = {
      enable = true;
      package = ollamaPackage;
      user = "ollama";
      group = "ollama";
      home = "/var/lib/ollama";
      modelsDir = cfg.modelsDir;
      host = cfg.host;
      port = cfg.port;
      openFirewall = cfg.openFirewall;

      environmentVariables = {
        OLLAMA_FLASH_ATTENTION = "1";
        OLLAMA_KV_CACHE_TYPE = cfg.kvCacheType;
        OLLAMA_KEEP_ALIVE = cfg.keepAlive;
        OLLAMA_MAX_LOADED_MODELS = toString cfg.maxLoadedModels;
        OLLAMA_NUM_PARALLEL = toString cfg.numParallel;
        OLLAMA_CONTEXT_LENGTH = toString cfg.contextLength;
        OLLAMA_LOAD_TIMEOUT = "15m";
        OLLAMA_IGPU_ENABLE = "1";
      } // lib.optionalAttrs (cfg.backend == "rocm") {
        # Ensure ROCm/HIP allows single-buffer allocations up to the unlocked GTT limit.
        GPU_MAX_HEAP_SIZE = "100";
        GPU_MAX_ALLOC_PERCENT = "100";
        GPU_SINGLE_ALLOC_PERCENT = "100";
      } // lib.optionalAttrs (cfg.backend == "vulkan") {
        OLLAMA_VULKAN = "1";
      };
    };

    # Prepare model directory and traverse-only ACL on /mnt/fakedrive BEFORE ollama.service
    # sets up its mount namespace (ReadWritePaths). Doing this in a dedicated oneshot unit
    # avoids systemd-tmpfiles' "unsafe path transition" refusal across a non-root-owned mount.
    systemd.services.ollama-prepare = {
      description = "Prepare Ollama model storage directory";
      unitConfig = lib.optionalAttrs modelsOnFakedrive {
        RequiresMountsFor = [ "/mnt/fakedrive" ];
      };
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        ${lib.optionalString modelsOnFakedrive ''
          ${pkgs.acl}/bin/setfacl -m u:ollama:--x /mnt/fakedrive
        ''}
        ${pkgs.coreutils}/bin/install -d -m 0750 -o ollama -g ollama ${lib.escapeShellArg modelsParentDir}
        ${pkgs.coreutils}/bin/install -d -m 0750 -o ollama -g ollama ${lib.escapeShellArg cfg.modelsDir}
      '';
    };

    systemd.services.ollama = {
      requires = [ "ollama-prepare.service" ];
      after = [ "ollama-prepare.service" ];
      unitConfig = lib.optionalAttrs modelsOnFakedrive {
        RequiresMountsFor = [ "/mnt/fakedrive" ];
      };
      serviceConfig = {
        # Use the real static `ollama` user/group cleanly with external mounts & GPU device groups.
        DynamicUser = lib.mkForce false;
        PrivateUsers = lib.mkForce false;
        SupplementaryGroups = [ "video" "render" ];
        LimitMEMLOCK = "infinity";
      };
    };

    # Restrict remote Ollama API access to explicit LAN subnets when openFirewall is false.
    networking.firewall.extraCommands = lib.mkIf (cfg.allowedSubnets != [ ] && !cfg.openFirewall && !config.networking.nftables.enable) (
      lib.concatMapStringsSep "\n" (cidr:
        "iptables -w -A nixos-fw -p tcp -s ${lib.escapeShellArg cidr} --dport ${toString cfg.port} -j nixos-fw-accept"
      ) cfg.allowedSubnets
    );

    networking.firewall.extraInputRules = lib.mkIf (cfg.allowedSubnets != [ ] && !cfg.openFirewall && config.networking.nftables.enable) (
      lib.concatMapStringsSep "\n" (cidr:
        "ip saddr ${cidr} tcp dport ${toString cfg.port} accept"
      ) cfg.allowedSubnets
    );
  };
}
