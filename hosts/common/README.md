# Shared dev terminal tooling

`dev-terminal.nix` is imported by both Framework and laptop configurations.

- Zoxide is initialized in interactive Bash and Zsh, and through Nushell's
  vendor autoload directory. Use `z <directory>` or `zi` (fzf is installed by
  both hosts). Your existing Nushell configuration is not overwritten.
- `zellij` supplies both the `zellij` CLI multiplexer and the
  `zellij terminal` / `zellij-terminal` GUI terminal (with desktop entry).
- The wrapped `zellij` / `zellij-terminal` sets `SHELL` and passes
  `options --default-shell <devShell>` to a dev-shell launcher (even if
  `~/.config/zellij/config.kdl` sets `default_shell`). New local panes source
  the precomputed `/etc/dev-shell-env.sh` environment from
  `shells/dev/shell.nix` and then run interactive Nushell, keeping the caller's
  working directory without invoking `nix-shell` on every launch. POSIX
  `-c`/`-ic`/`-lic` invocations use Bash inside the same dev environment. Other
  terminal apps and your default login shell are unchanged.
- VS Code's `code` launcher, integrated terminals and tasks receive the same
  precomputed `shells/dev/shell.nix` environment (`rustup`/`cargo`, `odin`,
  `ols`, `just`, `uv`, `python312`, `gcc`/`cc`, `binutils`, `pkg-config`,
  `cmake`, `gnumake`, and the `NIX_CFLAGS_COMPILE`, `NIX_LDFLAGS`,
  `PKG_CONFIG_PATH` and `LD_LIBRARY_PATH` flags for `raylib`, `raygui`, `curl`,
  `sqlite`, `openssl`, etc.) via `/etc/dev-shell-env.sh` without running
  Electron inside a transient `nix-shell` `TMPDIR`. It also exports
  `__ETC_PROFILE_DONE=1` and `__NIXOS_SET_ENVIRONMENT_DONE=1` so interactive
  Bash/Zsh shells inside VS Code do not reset `PATH` when the host login shell
  is Nushell. Install a Rust toolchain with `rustup default stable` if you have
  not already.

Apply on each machine with its `hosts/<host>/rebuild.sh`, then open a new
terminal for zoxide. Quit any already-running VS Code and Zellij sessions/windows
before relaunching them (existing Code windows and running Zellij server
sessions keep their old environment/options).
Remote terminals use the remote machine's environment and are not changed.

Changes to `shells/dev/shell.nix` take effect in Zellij panes and VS Code after
rebuilding the host (new panes pick up `/etc/dev-shell-env.sh` immediately after
rebuild). Inside a new Zellij terminal, check `$env.IN_NIX_SHELL`, `which odin`,
`which uv`, and `which rustup`.
