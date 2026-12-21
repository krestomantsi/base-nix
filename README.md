# base-nix

my nix dotfiles (WIP)

Plain NixOS: `<nixpkgs>` from a channel, `nixos-rebuild -f`, `nix-shell`.
No flake files, no lockfile.

## Hosts

| Host | Config | Rebuild |
|---|---|---|
| `framework` | `hosts/framework/` — Framework Desktop, full AMD (Ryzen AI Max / Strix Halo), COSMIC | `~/base-nix/hosts/framework/rebuild.sh` |
| `laptop` | `hosts/laptop/` — AMD CPU + NVIDIA dGPU, CUDA, COSMIC | `~/base-nix/hosts/laptop/rebuild.sh` |
| `raspberry` | `hosts/raspberry/` — Raspberry Pi 5 (`aarch64-linux`), minimal Sway + app host (`yggdrasil`, `rust_repo`, Tailscale) | `~/base-nix/hosts/raspberry/rebuild.sh` |

All host configurations import `hosts/common/cli.nix`: it installs
`mimir` (`hosts/common/mimir.nix`) and `oh-my-pi` (`omp`, packaged in
`hosts/common/omp.nix`) system-wide and disables Nushell's welcome banner,
including its first-commit age and startup-time display.
These changes take effect after rebuilding; open a new terminal afterwards.

## How a host is built

**Why two files per host:** `nixos-rebuild -f FILE` evaluates FILE and reads
`config.system.build.*` from it, so FILE must be a *system* expression →
`default.nix`. `nixos-install` instead passes the file as `-I nixos-config=`,
so it wants a *module* → `configuration.nix`.

```sh
# on the laptop: update nixos-unstable, then switch (asks for sudo)
~/base-nix/hosts/laptop/rebuild.sh

# on the framework: same policy (replace its hardware template first)
~/base-nix/hosts/framework/rebuild.sh

# on the raspberry pi 5: same policy (replace its hardware template first)
~/base-nix/hosts/raspberry/rebuild.sh

# or by hand, using an already-updated root channel
sudo nixos-rebuild switch -f ~/base-nix/hosts/framework/default.nix \
  -I nixpkgs=/nix/var/nix/profiles/per-user/root/channels/nixos
```

Both scripts have identical behavior: `switch` (default), `boot`, `test`,
`build`, `dry-build`, `dry-activate`, or `--install /mnt`, plus forwarded flags
such as `--show-trace`. They always update root's `nixos` channel to
`nixos-unstable`, including for installs, and stop if the update fails. Neither
uses a local `nixpkgs.nix` pin. This means latest **channel-tested** packages,
not necessarily every application's newest upstream release.

A switch activates packages/services now; **reboot to load the new kernel**
(and the laptop's NVIDIA module). Latest kernels can expose NVIDIA compatibility
issues; keep a previous boot generation available. A manual `nixos-rebuild` does
not refresh the channel, so use the corresponding host's script for upgrades.
Scripts refuse `switch`, `boot`, `test`, and installs with missing hardware files
or placeholder disk UUIDs. Builds/dry runs can still evaluate a template.

## Files

- `hosts/<host>/configuration.nix` — the NixOS module (all settings).
- `hosts/<host>/default.nix` — the `-f` entry point (system expression wrapping the module).
- `hosts/<host>/hardware-configuration.nix` — `nixos-generate-config` output.
- `hosts/<host>/rebuild.sh` — rebuild/install helper, updates `nixos-unstable` first and passes an explicit nixpkgs store path because `sudo` drops `NIX_PATH`.
- `hosts/framework/bootloader-bios.nix` — imported by `default.nix` **only when `/sys/firmware/efi` is missing**; a BIOS install (e.g. the QEMU/Boxes test VM) keeps GRUB on `/dev/vda` instead of trying systemd-boot. Real UEFI hardware is unaffected.
- `hosts/framework/hardware-configuration.vm.nix` — the QEMU/Boxes machine's scan; copy it over `hardware-configuration.nix` when rebuilding the VM.
- `hosts/framework/nixpkgs.nix.example` — manual-debugging tarball example only; both rebuild scripts ignore it and any `nixpkgs.nix` copy.
- `hosts/framework/services/ollama.nix` — declarative Strix Halo tuned Ollama service (ROCm 7.2+ native `gfx1151` or Vulkan toggle, 112 GiB dynamic GTT/TTM memory unlock, models on `/mnt/fakedrive/ollama/models`, Flash Attention + Q8_0 KV cache).
- `hosts/framework/ollama/` — helper scripts (`setup.sh`, `doctor.sh`, `pull-models.sh`, `benchmark.sh`) and curated MoE model profiles (`config/profiles.env`) for Strix Halo.
- `hosts/framework/services/yggdrasil.nix` — declarative yggdrasil service + backup timer (see below; not imported yet).
- `hosts/framework/vm.nix` — SPICE/QEMU guest integration (clipboard, shared folders, USB) for testing in GNOME Boxes; not imported on bare metal.
- `hosts/framework/diagnose.sh` — build fresh unstable through `rebuild.sh build` (no activation/boot changes), print only the failing derivation(s), keyword matches and `df -h / /nix`.
- `hosts/raspberry/services/yggdrasil.nix` — declarative `yggdrasil` service + daily backup timer imported by `hosts/raspberry/configuration.nix` (with `ConditionPathExists` so first boot succeeds before the binary is built).
- `shells/dev/shell.nix` — **one dev shell with Odin (`odin` + `ols`), Rust (`rustup`) and Python (`uv`)**, plus `nvim`/`tree-sitter`/`ripgrep`/`fd` for the Zellij + nvim workflow.
- `shells/rust_repo/shell.nix`, `shells/yggdrasil/shell.nix` — dev shells, copy/symlink into the repos.
- `shells/omp/shell.nix` — a shell with `oh-my-pi` (`omp`).

```sh
# dev shells
nix-shell ~/base-nix/shells/dev/shell.nix        # odin + ols + rustup + uv + nvim
cp ~/base-nix/shells/rust_repo/shell.nix ~/rust_repo/
cp ~/base-nix/shells/yggdrasil/shell.nix ~/yggdrasil/
cd ~/rust_repo && nix-shell
cd ~/yggdrasil && nix-shell
nix-shell ~/base-nix/shells/omp/shell.nix --run "omp --version"
```

## The laptop host

Same shape as the framework host. Same 26.05 option names, `nix-ld` libraries
for prebuilt GUI apps, `EDITOR`/`VISUAL`/`GIT_EDITOR=nvim`, skipped
`doc` outputs, Docker/libvirt, Steam + gamemode, zram, `fwupd`. Both hosts use
a shared VS Code wrapper adds `rustup`/`cargo`, `odin`/`ols` and `uv` to Code's
`PATH` for GUI launches, extensions and integrated terminals (without running
Electron inside `nix-shell`). The underlying `vscode` stays unmodified and uses
the binary cache.

Kept laptop-specific, deliberately different from the framework:

| | laptop | framework |
|---|---|---|
| Desktop | COSMIC + COSMIC greeter | COSMIC + COSMIC greeter |
| GPU | `services.xserver.videoDrivers = [ "nvidia" ]`, PRIME power management, `cudaSupport` + cuda cache | none (Radeon 8060S) |
| `system.stateVersion` | **23.11** (install release — never bump) | 26.05 (fresh install) |
| kernel | `linuxPackages_latest`, NVIDIA stable from the same kernel package set | `linuxPackages_latest` |
| power | `powerManagement.enable`, powertop, zram 25%, `services.libinput` | `power-profiles-daemon`, zram 15% |
| extra | `services.xserver.wacom` (stylus), touchpad | — |

Both hosts follow `python3` rather than the old `python312` package and
`nodejs_latest` rather than the default Node LTS package.

### Wayland clipboard on both hosts

`wl-clipboard` is installed system-wide for CLI/editor clipboard access, plus
`xclip` for legacy XWayland clients. COSMIC on both the Framework and laptop
manages the desktop clipboard; no extra clipboard daemon is needed.
After rebuilding, in a terminal inside the
Wayland session:

```sh
printf 'clipboard test' | wl-copy
wl-paste
```

In terminals use **Ctrl+Shift+C / Ctrl+Shift+V**; ordinary GUI apps use
**Ctrl+C / Ctrl+V**. In Neovim, `"+y` / `"+p` use the system clipboard; for
all yanks/pastes, add `vim.opt.clipboard = "unnamedplus"` to your own config.
Installing these helpers fixes missing CLI clipboard access, not arbitrary
application-specific shortcut or clipboard bugs.

## Setting up the Framework Desktop

### 1. BIOS / firmware

1. Boot the machine and press **F2** to enter the BIOS.
2. **Security → Secure Boot → Disabled** (systemd-boot here is not signed).
   Re-enable later with `lanzaboote` if you want Secure Boot.
3. Check the BIOS version and update it via USB if it is older than the
   version listed on Framework's support page.
4. Set the boot order so USB comes first for the install.

### 2. Installer USB

Download the **NixOS unstable (COSMIC or minimal) ISO** — older release ISO
kernels cannot drive the Radeon 8060S / MT7925 reliably:

```sh
# replace sdX with the USB stick (check with lsblk!)
sudo dd if=nixos-unstable.iso of=/dev/sdX bs=4M status=progress oflag=sync
```

### 3. Partitioning (from the ISO)

```sh
sudo -i
lsblk                                  # identify the NVMe(s)

# GPT + 1G ESP + rest as root
parted /dev/nvme0n1 -- mklabel gpt
parted /dev/nvme0n1 -- mkpart ESP fat32 1MiB 1025MiB
parted /dev/nvme0n1 -- set 1 esp on
parted /dev/nvme0n1 -- mkpart root ext4 1025MiB 100%

mkfs.fat -F 32 -n BOOT /dev/nvme0n1p1
mkfs.ext4 -L nixos /dev/nvme0n1p2

mount /dev/disk/by-label/nixos /mnt
mkdir -p /mnt/boot
mount /dev/disk/by-label/BOOT /mnt/boot
```

### 4. Generate the real hardware config

```sh
nixos-generate-config --root /mnt
```

This writes `/mnt/etc/nixos/hardware-configuration.nix`. **Copy that file over
`hosts/framework/hardware-configuration.nix`** in this repo — the committed one
has placeholder UUIDs and will not boot as-is.

### 5. Get this repo onto the target and install

```sh
git clone https://github.com/krestomantsi/base-nix /mnt/home/nick/base-nix
cp /mnt/etc/nixos/hardware-configuration.nix /mnt/home/nick/base-nix/hosts/framework/

# fresh nixpkgs on the live ISO (its bundled one can be old) and copy it to
# the target so the installed system has a channel
nix-channel --add https://nixos.org/channels/nixos-unstable nixos
nix-channel --update

# NOTE: nixos-install takes a MODULE via NIXOS_CONFIG, not -f
NIXOS_CONFIG=/mnt/home/nick/base-nix/hosts/framework/configuration.nix \
  nixos-install --root /mnt \
  -I nixpkgs=/nix/var/nix/profiles/per-user/root/channels/nixos
```

or simply `./hosts/framework/rebuild.sh --install /mnt` from inside the repo.

`nixos-install` asks for a root password; set one, then reboot.

### 6. First boot

```sh
sudo ~/base-nix/hosts/framework/rebuild.sh
# or: sudo nixos-rebuild switch -f ~/base-nix/hosts/framework/default.nix \
#       -I nixpkgs=/nix/var/nix/profiles/per-user/root/channels/nixos

passwd                       # set nick's password
fwupdmgr get-devices         # Framework BIOS/EC firmware updates via LVFS
```

No separate channel setup is needed when using `rebuild.sh`: it adds/updates
root's unstable channel on every run, even if the installer did not copy one.

### 7. Sanity checks

```sh
lspci -k | grep -A3 -E 'VGA|3D'   # expect amdgpu + Radeon 8060S
vulkaninfo --summary              # expect RADV / gfx1151
sensors                           # amdgpu temps
ip -br a                          # 5GbE + Wi-Fi 7
bluetoothctl show
```

### 8. Local AI inference (Ollama on Strix Halo)

`hosts/framework/services/ollama.nix` is already imported by `configuration.nix`:
it unlocks **112 GiB** of dynamic GTT/TTM unified GPU memory (keeping the 512 MiB
BIOS carveout so Linux retains idle RAM), enables `pkgs.ollama-rocm` (native
`gfx1151` via ROCm 7.2+, or `--backend vulkan` for Mesa RADV), stores models on
`/mnt/fakedrive/ollama/models`, and enables Flash Attention + `q8_0` KV cache.

```sh
cd ~/base-nix/hosts/framework/ollama

# Rebuild NixOS, start Ollama, pull inkling-2-mini:26b-a5b-iq4_NL, and benchmark tok/s
./scripts/setup.sh --benchmark

# Run the model
ollama run inkling-2-mini:26b-a5b-iq4_NL

# Diagnostics, extra model profiles, or ROCm vs. Vulkan A/B benchmark
./scripts/doctor.sh
./scripts/pull-models.sh --list
./scripts/setup.sh --backend vulkan --no-pull --benchmark
```

Reboot once after the first switch to activate the full 112 GiB GTT pool for
65–90 GB models (`qwen3.5:122b-a10b-q4_K_M`, `gpt-oss:120b`, `nemotron-3.5-super`);
`inkling-2-mini` (~19 GB) runs at 100% GPU offload immediately even before rebooting.

## Setting up the Raspberry Pi 5 (`raspberry`)

Minimal ARM64 (`aarch64-linux`) app host for `~/yggdrasil` and `~/rust_repo`:
no desktop/media/browser/gaming GUI packages, no X11/XWayland, no PipeWire or
Bluetooth — only `greetd`/`tuigreet` + `sway` (`foot`, `wmenu`, `i3status`),
Rust (`rustup` + `trunk`/`wasm-bindgen-cli`/`binaryen` + native libs), Odin
(`odin` + `ols` + `gcc`/`binutils`/`curl`/`sqlite`), Docker, Tailscale, SSH,
and the declarative `yggdrasil` service/backup timer.

### 1. Flash & boot (microSD or USB)

Use the official **`nixos-unstable` generic AArch64 SD image** (`nixos.sd_image_new_kernel.aarch64-linux`
from Hydra — **not** the generic PC/UEFI `.iso`, which has no Pi 5 firmware and will not boot).
It uses Raspberry Pi EEPROM/firmware → U-Boot → `generic-extlinux-compatible` and expands its
root partition (`NIXOS_SD`) automatically on first boot. No separate installer ISO or `nixos-install`
is needed:

```sh
# Flash directly to microSD (or a USB drive — Pi 5 boots both); double-check sdX / mmcblkX!
zstdcat nixos-image-sd-card-*-aarch64-linux.img.zst | sudo dd of=/dev/sdX bs=4M status=progress oflag=sync
```

Boot the Pi 5 (auto-logs in as `nixos`), clone this repo, replace the placeholder
`hosts/raspberry/hardware-configuration.nix`, switch, and **set `nick`'s password
before rebooting** (otherwise `tuigreet` and SSH will lock you out):

```sh
git clone https://github.com/krestomantsi/base-nix ~/base-nix
sudo nixos-generate-config --show-hardware-config > ~/base-nix/hosts/raspberry/hardware-configuration.nix
# Stay root across the switch: switching removes `nixos` from /etc/passwd,
# so a separate `sudo passwd nick` afterwards would fail.
sudo bash -c '~/base-nix/hosts/raspberry/rebuild.sh && passwd nick'
sudo reboot
```

### 2. First boot & services

```sh
sudo tailscale up
rustup toolchain install stable && rustup default stable
rustup target add wasm32-unknown-unknown
```

- **Firewall**: TCP `22` (SSH), `5151` (`rust_repo`), `5152` (`yggdrasil`),
  plus `tailscale0` trusted.
- **Sway keys**: `Mod+Enter` opens `foot`, `Mod+d` opens `wmenu`,
  `Mod+Shift+q` closes a window, `Mod+Shift+e` exits Sway.
- **yggdrasil**: `hosts/raspberry/services/yggdrasil.nix` is already imported.
  Build the binary inside `shells/yggdrasil/shell.nix` so Odin links `curl`,
  `raylib`, and compiled `raygui`, then configure `~/.config/yggdrasil/server.env`
  (e.g. `YGGDRASIL_BIND=0.0.0.0`, `YGGDRASIL_PORT=5152`, `YGGDRASIL_THREADS=4`):

  ```sh
  nix-shell ~/base-nix/shells/yggdrasil/shell.nix --run 'cd ~/yggdrasil && ./build_server.sh'
  sudo systemctl restart yggdrasil
  ```

- **rust_repo**: Docker is enabled (`~/rust_repo/docker_setup.sh`). Note that
  `~/rust_repo/Cargo.toml` currently enables `ndarray-linalg` with `intel-mkl`,
  which is x86_64-only; native ARM64 builds on the Pi 5 will need OpenBLAS (or
  a conditional feature) in `rust_repo`.

## Deploying apps on the host

- **yggdrasil**: `hosts/framework/services/yggdrasil.nix` is a declarative
  replacement for the unit-writing half of `~/yggdrasil/install_server_service.sh`
  (server unit, memory limits, daily backup timer). The binary is still built by
  `~/yggdrasil/build_server.sh`. Import it from the host:

  ```nix
  imports = [ ... ./services/yggdrasil.nix ];
  ```

- **rust_repo**: keep `~/rust_repo/docker_setup.sh` for building/loading the
  image. To have the container start on boot, declare it:

  ```nix
  virtualisation.oci-containers.containers.rust-server = {
    image = "rust-server-app:latest";
    volumes = [
      "/home/nick/onedrive/data_sources:/mnt/onedrive/data_sources:ro"
      "rust-server-peer-benchmarking:/usr/app/projects/peer_benchmarking/IMO_DCS"
    ];
    ports = [ "5152:5152" ];
  };
  ```

- Never move runtime state into Nix: `$HOME`, `server.env` (mode 600), the
  routing graph, SQLite files and model artifacts stay outside the store.

## Notes

- **Bare metal:** `hosts/framework/configuration.nix` does not import `vm.nix`,
  so no SPICE/QEMU guest services are enabled. Add `./vm.nix` back to `imports`
  if you boot this host in GNOME Boxes/QEMU.
- **Replace `hosts/framework/hardware-configuration.nix`** with the output of
  `nixos-generate-config` from the real machine (step 4). The tracked file is a
  template with placeholder UUIDs (an ESP on `/boot`, NVMe, AMD microcode);
  `rebuild.sh` refuses to `switch`/`boot`/`test` or install while those
  placeholders are there.
  The QEMU/Boxes test VM's generated file is kept as
  `hosts/framework/hardware-configuration.vm.nix` — copy it over the template
  when rebuilding the VM:
  `cp hosts/framework/hardware-configuration.vm.nix hosts/framework/hardware-configuration.nix`
- `system.stateVersion` remains `26.05` on the framework and `23.11` on the
  laptop (the install releases recorded in these configs). It is not a nixpkgs
  pin — don't bump it when upgrading packages.
- Bootloader: `configuration.nix` asks for systemd-boot (correct on the real
  Framework, which is UEFI). `default.nix` additionally imports
  `bootloader-bios.nix` when `/sys/firmware/efi` is absent, which keeps GRUB on
  `/dev/vda` for BIOS installs instead of failing on systemd-boot.
- `environment.extraOutputsToInstall` is forced to `[ "man" "info" ]`: skip
  large or uncached `doc` outputs, which previously broke builds with
  `python3.12-doc` (sphinx/docutils).
- Both hosts use the shared `hosts/common/dev-terminal.nix` Zellij + VS Code
  wrappers: `zellij` / `zellij-terminal` launch `shells/dev/shell.nix` with
  Nushell, and `code` gets the same Rust/Odin/uv binaries on `PATH`.
- `microsoft-edge` is dropped: its build fails and is not in the binary cache.
- Editor/multiplexer: `EDITOR`/`VISUAL`/`GIT_EDITOR` are set to `nvim`, and the
  `programs.nix-ld` library list carries what prebuilt GUI apps
  dlopen: X11/xcb(+keysyms/wm)/xkbcommon, Wayland, vulkan, mesa/libGL, DRM/GBM,
  ALSA/PulseAudio, libnotify and fonts. `tree-sitter` is installed for
  nvim-treesitter.
- `nix.settings.experimental-features = [ "nix-command" ]` — that is the `nix`
  subcommand family (`nix build`, `nix shell`, `nix profile`, `nix store`), not
  the flake feature.
- `hosts/framework` is the full-AMD host: no NVIDIA driver, no CUDA, no
  `cuda-maintainers` substituter. It enables `linuxPackages_latest`,
  `hardware.graphics` (32-bit included), firmware blobs, `fwupd`,
  `power-profiles-daemon`, Bluetooth, zram, Docker/libvirt and the Steam stack.
- ROCm is commented out in `hardware.graphics.extraPackages` — gfx1151 works
  with recent ROCm but the closure is huge. Add `"render"`/`"video"` to the
  user's `extraGroups` when enabling it (already done in the framework host).
- `hosts/framework` and `hosts/laptop` target **current unstable (26.05+)**.
  Both use `services.desktopManager.cosmic` and
  `services.displayManager.cosmic-greeter`. They also use current
  options/packages such as `services.pulseaudio`, `services.libinput`,
  `transmission_4-gtk`, `protonup-ng` and `libglvnd`. On an older channel those
  are `services.xserver.*` / `transmission-gtk` / `protonup` / `libEGL` — both
  hosts' `rebuild.sh` scripts keep the channel current automatically.
