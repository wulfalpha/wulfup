# wulfup

A Bash updater for Arch Linux, Debian/Ubuntu, and macOS that shows update commands as it runs them. It brings package upgrades, maintenance checks, and optional developer-tool updates into one command.

## Supported platforms

| Platform | Package managers | What it does |
| --- | --- | --- |
| Arch Linux and derivatives | `pacman`, with optional `paru` or `yay` | Checks locks, disk space, and package databases; upgrades system and AUR packages; optionally refreshes keyrings, trims the cache, and runs `pacdiff`. |
| Debian / Ubuntu | `nala` when available, otherwise `apt-get` | Checks locks, dpkg state, repositories, and held packages; runs upgrade and full-upgrade; performs cleanup and checks for restart needs. |
| macOS | Homebrew, MacPorts, or both | Updates packages, Homebrew casks, and Mac App Store apps through `mas` when installed; cleans up old versions; optionally runs health checks. |

On Arch, helper detection prefers `paru`, then `yay`, and falls back to `pacman`. On macOS, both Homebrew and MacPorts are used when both are available, unless you select one.

## Requirements

- Bash, `sudo`, and the `script` terminal-recording utility.
- A supported package manager already installed and configured.
- An interactive terminal and network access for normal updates.
- On Arch: `bsdtar` for database validation, plus utilities such as `findmnt` and `fuser` for pre-update checks.

Optional integrations run when their tools are installed. These include `checkupdates`, `paccache`, and `pacdiff` on Arch; `needrestart` and `apt-listchanges` on Debian/Ubuntu; and `mas` on macOS.

Run `wulfup` as your regular user. It uses `sudo` for privileged commands and refuses to run as root.

## Installation

Clone the repository and run it directly:

```sh
git clone https://github.com/wulfalpha/wulfup.git
cd wulfup
./wulfup --help
./wulfup
```

To install for your user, copy all three files into the same directory:

```sh
mkdir -p "$HOME/.local/bin"
install -m 755 wulfup wulfup-other "$HOME/.local/bin/"
install -m 644 wulfup-lib.sh "$HOME/.local/bin/"
```

Make sure `$HOME/.local/bin` is on your `PATH`. Both executables require `wulfup-lib.sh` beside them, or at `/usr/lib/wulfup/wulfup-lib.sh`.

To update a copied installation, pull the latest repository changes and repeat the install commands.

## Usage

```sh
wulfup                      # Update using detected package managers
wulfup --other              # Also update supported tools and plugins
wulfup --help               # Show the complete option reference
wulfup --version
```

### Arch Linux

```sh
wulfup --helper yay --cache-limit 2 --pacdiff
wulfup --no-aur              # Use pacman only
wulfup --keys                # Refresh installed keyrings before upgrading
```

The normal upgrade uses `pacman -Syu`, followed by AUR updates if a helper is available. Keyrings are refreshed first only with `--keys`. A recognized missing-key or stale-trust failure offers a keyring refresh and one upgrade retry automatically.

Cache trimming and `pacdiff` are opt-in. `--cache-limit N` keeps 1–5 versions of each package using `paccache`. The default free-space threshold is 1 GiB; change it with `--min-free-bytes N`.

For troubleshooting:

```sh
wulfup --check-databases
wulfup --clear-databases
wulfup --reset-keyrings
```

The last two commands rebuild package databases or reset signing keyrings; use them when addressing those specific problems.

### Debian / Ubuntu

```sh
wulfup --nala --other
wulfup --no-nala             # Force apt-get
wulfup --force-phased --changelog
wulfup --no-autoremove --no-autoclean
```

Updates run both an upgrade and a full-upgrade with `-y`. Full upgrades may remove packages to resolve dependencies. Autoremove and autoclean are enabled by default; `--clean-cache` additionally clears the package cache completely.

Repository, held-package, kernel, and service-restart checks are enabled by default. See `--help` for the individual switches to disable them. `--force-phased` requests inclusion of Ubuntu phased updates, and `--changelog` enables changelog viewing when the required tool is installed.

### macOS

```sh
wulfup --pkg-manager brew
wulfup --pkg-manager port
wulfup --pkg-manager both --doctor
wulfup --no-casks --no-mas --no-cleanup
```

Homebrew cask updates use `brew upgrade --cask --greedy`. Mac App Store updates run through `mas` when available. Cleanup is enabled by default; health checks are opt-in with `--doctor` and report warnings without aborting the update.

The macOS workflow updates these package managers and apps; it does not run Apple's macOS system software updater.

### Prompts and failures

- `--yes` accepts **wulfup's own prompts**, including recovery prompts. Package-manager prompts are controlled separately.
- `--noconfirm` applies to automated pacman keyring steps. It does not make the full pacman or AUR upgrade noninteractive.
- Debian/APT upgrades already use `-y`, and some additional updaters also auto-confirm their operations.
- `--continue-on-error` allows supported optional steps to record failures and continue. Core pacman, AUR, and APT upgrade failures still stop the run. Recorded failures produce an error summary at the end.
- `--notify` enables desktop notifications where `notify-send` and a graphical Linux session are available. Notifications are disabled by default.

## Configuration

Both scripts load the **first existing** configuration file from:

1. `${XDG_CONFIG_HOME:-$HOME/.config}/wulfup/config`
2. `/etc/wulfup.conf`

The files are not merged. Configuration is sourced as Bash code, so use shell assignments and only load configuration you trust. Command-line options override configuration in the main updater.

Create your user configuration:

```sh
mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}/wulfup"
${EDITOR:-vi} "${XDG_CONFIG_HOME:-$HOME/.config}/wulfup/config"
```

Example settings; keep the ones relevant to your system:

```bash
# Common behavior
RUN_OTHER_UPDATES="yes"
AUTO_YES="no"
CONTINUE_ON_ERROR="no"
SEND_NOTIFICATION="no"

# Arch
CACHE_LIMIT="2"
RUN_PACDIFF="yes"
UPDATE_KEYRINGS="no"

# Debian / Ubuntu
NALA_MODE="auto"             # auto, yes, or no
RUN_AUTOREMOVE="yes"
RUN_AUTOCLEAN="yes"

# macOS
UPDATE_CASKS="yes"
UPDATE_MAS="yes"
RUN_CLEANUP="yes"
RUN_DOCTOR="no"

# Additional updaters: disable individual integrations
WULFUP_OTHER_NPM="no"
WULFUP_OTHER_DOOM="no"
```

## Additional updates

`wulfup --other` runs the companion `wulfup-other` script after the platform update. You can also run `wulfup-other` directly; its settings come from the shared configuration rather than CLI flags.

Each integration defaults to enabled and skips when its required tools or files are absent:

| Integration | Configuration toggle |
| --- | --- |
| hblock hosts file | `WULFUP_OTHER_HBLOCK` |
| Flatpak applications | `WULFUP_OTHER_FLATPAK` |
| Snap packages | `WULFUP_OTHER_SNAP` |
| Pacstall packages | `WULFUP_OTHER_PACSTALL` |
| AppImages under `~/Applications` | `WULFUP_OTHER_APPIMAGE` |
| Doom Emacs | `WULFUP_OTHER_DOOM` |
| Neovim plugins through lazy.nvim | `WULFUP_OTHER_LAZY_NVIM` |
| Rust toolchains through rustup | `WULFUP_OTHER_RUST` |
| User-managed global npm packages | `WULFUP_OTHER_NPM` |
| pipx packages | `WULFUP_OTHER_PIPX` |
| Yazi plugins | `WULFUP_OTHER_YAZI` |
| Cargo packages through cargo-update | `WULFUP_OTHER_CARGO` |
| Go tools through gup | `WULFUP_OTHER_GO` |
| tldr cache | `WULFUP_OTHER_TLDR` |
| Antibody plugins | `WULFUP_OTHER_ANTIBODY` |
| tmux plugins through TPM | `WULFUP_OTHER_TMUX` |

Set a toggle to `"no"` to skip it. The npm integration skips global package trees under Homebrew or `/usr` and requires a writable user-managed global package directory.

## Logs and exit codes

Runs are recorded using `script` in:

```text
${XDG_STATE_HOME:-$HOME/.local/state}/wulfup/<script-name>-YYYYMMDD-HHMMSS.log
```

When invoked through `--other`, the companion updater shares the main run's transcript.

| Code | Meaning |
| --- | --- |
| `0` | Success |
| `1` | General error |
| `2` | Failed precondition, such as an active lock or invalid package database |
| `3` | User aborted |

These are the scripts' defined exit codes. External commands that fail directly can return their own status, and the terminal-recording wrapper can affect the status observed by the calling shell.
