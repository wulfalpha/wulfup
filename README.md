# wulfup

A Bash updater for Arch Linux, Debian/Ubuntu, and macOS that shows update commands as it runs them, with a PowerShell version for Windows. It brings package upgrades, maintenance checks, and optional developer-tool updates into one command.

## Supported platforms

| Platform | Package managers | What it does |
| --- | --- | --- |
| Arch Linux and derivatives | `pacman`, with optional `paru` or `yay` | Checks locks, disk space, and package databases; upgrades system and AUR packages; optionally refreshes keyrings, trims the cache, and runs `pacdiff`. |
| Debian / Ubuntu | `nala` when available, otherwise `apt-get` | Checks locks, dpkg state, repositories, and held packages; runs upgrade and full-upgrade; performs cleanup and checks for restart needs. |
| macOS | Homebrew, MacPorts, or both | Updates packages, Homebrew casks, and Mac App Store apps through `mas` when installed; cleans up old versions; optionally runs health checks. |
| Windows 11 ([PowerShell version](#windows)) | Scoop, Chocolatey, and WinGet, in any combination | Updates Scoop buckets and apps, Chocolatey packages, and user- and machine-scope WinGet packages; elevates through Windows `sudo` only when needed; cleans up old Scoop versions; reports pending reboots. |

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

`--help` and `--version` (including `-h` and `-v`) are handled before startup, even when combined with other options. They do not record logs, prune files, acquire locks, load configuration, or require sudo or a supported package manager.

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
- Multi-step optional updaters stop their remaining steps when an update command fails.
- `--continue-on-error` allows supported optional steps to record failures and continue. Core pacman, AUR, and APT upgrade failures still stop the run. Recorded failures produce an error summary at the end.
- `--notify` enables desktop notifications where `notify-send` and a graphical Linux session are available. Notifications are disabled by default.

## Configuration

Both scripts load the **first existing** configuration file from:

1. `${XDG_CONFIG_HOME:-$HOME/.config}/wulfup/config`
2. `/etc/wulfup.conf`

The files are not merged. Configuration is sourced as Bash code, so use shell assignments and only load configuration you trust. Command-line options override valid configuration in the main updater. After loading, known boolean settings must be `yes` or `no`; `NALA_MODE` and `CHECK_UBUNTU_PRO` also accept `auto`. Package-manager selections and numeric limits are validated before package operations. Invalid values stop the run with the setting name. Configuration remains Bash code: arbitrary variable names and commands are allowed, so unknown assignment names are not rejected.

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
| uv tools | `WULFUP_OTHER_UV` |
| Yazi plugins | `WULFUP_OTHER_YAZI` |
| Cargo packages through cargo-update | `WULFUP_OTHER_CARGO` |
| Go tools through gup | `WULFUP_OTHER_GO` |
| tldr cache | `WULFUP_OTHER_TLDR` |
| Antibody plugins | `WULFUP_OTHER_ANTIBODY` |
| tmux plugins through TPM | `WULFUP_OTHER_TMUX` |

Set a toggle to `"no"` to skip it. The npm integration skips global package trees under Homebrew or `/usr` and requires a writable user-managed global package directory.

The uv integration runs `uv tool upgrade --all`. Both uv and pipx integrations can run together; disable either independently with its toggle.

## Windows

`wulfup.ps1`, `wulfup-other.ps1`, and `wulfup-lib.ps1` are a PowerShell version of the same tool. They use the same GNU-style flags, output style, and exit codes as the Bash scripts. They require PowerShell 7.2 or later on Windows 11.

### Installation

Copy the three `.ps1` files into one directory on your `PATH`, for example:

```powershell
git clone https://github.com/wulfalpha/wulfup.git
cd wulfup
New-Item -ItemType Directory -Force ~\.local\bin | Out-Null
Copy-Item wulfup.ps1, wulfup-other.ps1, wulfup-lib.ps1 ~\.local\bin\
```

PowerShell runs `wulfup.ps1` when you type `wulfup` if that directory is on your `PATH`. If you download the files instead of cloning, run `Unblock-File` on them first.

From Git Bash, cmd, or a scheduled task, start it through `pwsh`. `-NoProfile` skips your PowerShell profile, so it starts faster and its output isn't mixed in:

```sh
pwsh -NoProfile -File ./wulfup.ps1 --dry-run
```

### Usage

```powershell
wulfup                      # Update Scoop, Chocolatey, and WinGet packages
wulfup --other              # Also update developer tools
wulfup --dry-run --other    # Show what would run without changing anything
wulfup --no-choco --winget-user-only
wulfup --help
```

Each package manager runs when it is installed, in this order:

1. **Scoop**: `scoop update`, `scoop status`, `scoop update *`, then `scoop cleanup --all --cache`. Global apps are upgraded with `--global` when any are installed. `--doctor` runs `scoop checkup`.
2. **Chocolatey**: `choco outdated` lists pending upgrades without elevation, then `choco upgrade all -y` runs through `sudo` only if there is something to upgrade.
3. **WinGet**: user-scope packages are upgraded without elevation. Machine-scope packages are upgraded through `sudo`, and only when updates are pending.

WinGet packages whose installed version cannot be determined are skipped, since WinGet would otherwise offer them on every run.

### Elevation

Run `wulfup` from a normal shell; it refuses to run elevated, like the Bash version refuses to run as root. Steps that need administrator rights run through [Windows `sudo`](https://learn.microsoft.com/windows/advanced-settings/sudo/), with one UAC prompt per elevated step.

Enable sudo in its inline mode so elevated output appears in your terminal and in the log. Run this once from an administrator shell:

```powershell
sudo config --enable normal
```

In **Force New Window** mode the updates still run, but their output opens in a separate window and is not logged. If sudo is disabled or unavailable, `wulfup` skips the elevated steps with a warning.

### Packages managed twice

WinGet sees every program in Apps & Features, including programs installed by Chocolatey. To stop WinGet from upgrading a program another manager owns, or a program that updates itself, pin it:

```powershell
winget pin add --id LLVM.LLVM
winget pin list
```

### Configuration

Configuration is a PowerShell data file, parsed as data and never executed. The first existing file is used:

1. `$env:XDG_CONFIG_HOME\wulfup\config.psd1` (default `~\.config\wulfup\config.psd1`)
2. `$env:ProgramData\wulfup\config.psd1`

Command-line options override configuration. Unknown keys are reported and ignored. The Bash scripts' `config` file is not read on Windows; if `wulfup` finds one and no `config.psd1`, it warns.

```powershell
@{
    RUN_OTHER_UPDATES = 'yes'
    CONTINUE_ON_ERROR = 'no'
    SKIP_PREVIEW      = 'no'
    RUN_CLEANUP       = 'yes'
    RUN_DOCTOR        = 'no'
    CHECK_REBOOT      = 'yes'
    UPDATE_SCOOP      = 'yes'
    UPDATE_CHOCO      = 'yes'
    UPDATE_WINGET     = 'yes'
    WINGET_MACHINE    = 'yes'   # 'no' is the same as --winget-user-only

    # Additional updaters
    WULFUP_OTHER_UV   = 'yes'
    WULFUP_OTHER_DOOM = 'no'
}
```

### Additional updates

`wulfup --other` runs `wulfup-other.ps1`. Each integration defaults to enabled and skips when its tools are absent:

| Integration | Configuration toggle |
| --- | --- |
| Rust toolchains through rustup | `WULFUP_OTHER_RUST` |
| Cargo packages through cargo-update | `WULFUP_OTHER_CARGO` |
| User-managed global npm packages | `WULFUP_OTHER_NPM` |
| pipx packages | `WULFUP_OTHER_PIPX` |
| uv tools and uv-managed Python versions | `WULFUP_OTHER_UV` |
| Go tools through gup | `WULFUP_OTHER_GO` |
| tldr cache | `WULFUP_OTHER_TLDR` |
| Neovim plugins through lazy.nvim | `WULFUP_OTHER_LAZY_NVIM` |
| Yazi plugins | `WULFUP_OTHER_YAZI` |
| Doom Emacs | `WULFUP_OTHER_DOOM` |

The npm integration skips global packages under `C:\Program Files`.

### Logs

Runs are recorded with `Start-Transcript` in `$env:XDG_STATE_HOME\wulfup\` (default `~\.local\state\wulfup\`). The exit codes are the same as the Bash scripts'.

## Concurrent runs (Bash)

Both Bash scripts share a per-user lock at `${XDG_STATE_HOME:-$HOME/.local/state}/wulfup/run.lock`, independent of the log directory. A second run exits with code 2 before configuration or package operations. The companion launched by `wulfup --other` shares its parent's lock. Separate users and package managers launched outside wulfup are still governed by the package managers' own locks.

The lock is released on normal exit and handled signals. A forced kill or crash can leave it behind. The error reports its location and recorded PID; verify that no updater or package-manager children remain, then remove the `pid` file and empty `run.lock` directory. Stale locks are never removed automatically.

## Logs and exit codes (Bash)

Runs are recorded using `script` in:

```text
${XDG_STATE_HOME:-$HOME/.local/state}/wulfup/<script-name>-YYYYMMDDTHHMMSSZ-<random>
```

Logging is enabled by default and starts before configuration is loaded, so configuration errors are recorded. The log path is printed at startup. New log files are private (mode `600`), with UTC timestamps and a random suffix to avoid collisions. Existing directory permissions are left unchanged.

Control logging through environment variables, **not the configuration file**:

```sh
WULFUP_LOG_DIR="$HOME/debug-logs" wulfup  # Override the log directory
WULFUP_LOG=no wulfup                    # Explicitly disable recording
WULFUP_LOG=yes wulfup                   # Default
WULFUP_LOG_KEEP_DAYS=7 wulfup            # Keep roughly a week of logs
WULFUP_LOG_KEEP_DAYS=0 wulfup            # Disable automatic log removal
```

`WULFUP_LOG` accepts only `yes` or `no`. If recording cannot start, the updater stops with an error and explains how to change the directory or disable logging. `WULFUP_LOG_FILE` is exported for child processes to identify the current transcript; `WULFUP_LOGGED` is an internal nesting guard and should not be set manually.

When invoked through `--other`, the companion updater shares the main run's transcript. Linux transcripts are flushed as output arrives, and the recorder preserves the updater's exit status. Transcripts contain raw terminal output, including escape sequences and anything printed by package managers or configuration; review them before sharing. At startup, after acquiring the run lock, recognized transcripts older than 30 days are removed from the selected log directory. `WULFUP_LOG_KEEP_DAYS` accepts 0–9999 (default 30; 0 disables cleanup). Age uses modification time in complete 24-hour periods, so removal occurs after the specified number of days plus one full day. Cleanup includes the earlier timestamp-only `.log` naming format, skips symlinks and the current transcript, and does not recurse into subdirectories. Disabling logging also disables cleanup.

Configuration syntax is checked before sourcing to avoid partially applying a file with syntax errors. Runtime failures in configuration are still possible because configuration is executable Bash.

| Code | Meaning |
| --- | --- |
| `0` | Success |
| `1` | General error |
| `2` | Failed precondition, such as an active lock or invalid package database |
| `3` | User aborted |

These are the scripts' defined exit codes. External commands that fail directly can return their own status. Linux recording preserves that status; macOS uses the platform-provided `script` exit-status behavior.


## Development checks

Run the isolated regression suite without updating any packages:

```sh
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -v
bash -n wulfup wulfup-other wulfup-lib.sh
shellcheck -e SC2034 wulfup wulfup-other wulfup-lib.sh
```

The tests use temporary state and stub updater commands. They cover logging exit codes, recorded signal exits, lock cleanup and contention, retention, config validation, informational CLI requests, and optional-updater failures. `TEST_BASH=/bin/bash` selects a specific Bash for tests. CI runs the suite with the system Bash on Linux and macOS, plus ShellCheck on Linux. SC2034 is excluded because shared-library variables are consumed by the entry points.
