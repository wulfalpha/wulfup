#!/usr/bin/env bash
# wulfup-lib.sh - Shared functions for wulfup scripts

WULFUP_LIB_LOADED=1

# Exit codes
readonly WULFUP_EXIT_SUCCESS=0
readonly WULFUP_EXIT_ERROR=1
readonly WULFUP_EXIT_PRECONDITION=2
readonly WULFUP_EXIT_ABORTED=3

# Behavior (overridden by config / CLI)
AUTO_YES="${AUTO_YES:-no}"
CONTINUE_ON_ERROR="${CONTINUE_ON_ERROR:-no}"
PACMAN_NOCONFIRM="${PACMAN_NOCONFIRM:-no}"
SEND_NOTIFICATION="${SEND_NOTIFICATION:-no}"
FAILURES=()

# Color definitions
if [[ -t 1 ]] || [[ -t 2 ]]; then
    RED=$'\e[0;31m'
    GREEN=$'\e[0;32m'
    YELLOW=$'\e[0;33m'
    BLUE=$'\e[0;34m'
    CYAN=$'\e[0;36m'
    BOLD=$'\e[1m'
    RESET=$'\e[0m'
else
    RED='' GREEN='' YELLOW='' BLUE='' CYAN='' BOLD='' RESET=''
fi

# Start recording before configuration is sourced, so broken configuration is
# captured too. These controls deliberately come from the environment only.
start_logging() {
    [[ -z "${WULFUP_LOGGED:-}" ]] || return 0
    case "${WULFUP_LOG:-yes}" in
        no) return 0 ;;
        yes) ;;
        *) error "WULFUP_LOG must be yes or no"; exit "$WULFUP_EXIT_ERROR" ;;
    esac

    command -v script >/dev/null 2>&1 || {
        error "Logging requires script; install it or set WULFUP_LOG=no"
        exit "$WULFUP_EXIT_ERROR"
    }
    local log_dir="${WULFUP_LOG_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/wulfup}"
    local log_file command_line
    # Restrict newly created directories/files without changing updater umask.
    if ! log_file=$(
        umask 077
        mkdir -p -- "$log_dir" &&
        mktemp "$log_dir/${0##*/}-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX"
    ); then
        error "Cannot create log in $log_dir; set WULFUP_LOG_DIR or WULFUP_LOG=no"
        exit "$WULFUP_EXIT_ERROR"
    fi
    export WULFUP_LOG_FILE="$log_file" WULFUP_LOGGED=1
    printf 'wulfup: recording to %s\n' "$log_file" >&2
    if [[ "$(uname -s)" == "Darwin" ]]; then
        exec script -q "$log_file" "$BASH" "$0" "$@"
    else
        # util-linux script invokes $SHELL; %q requires Bash, not sh/fish.
        printf -v command_line '%q ' "$BASH" "$0" "$@"
        SHELL="$BASH" exec script -q -e -f -c "$command_line" "$log_file"
    fi
}

#==============================================================================
# Output functions
#==============================================================================

info() {
    echo -e "${BLUE}${BOLD}==>${RESET} ${BOLD}$*${RESET}" >&2
}

success() {
    echo -e "${GREEN}${BOLD}==>${RESET} ${GREEN}$*${RESET}" >&2
}

warn() {
    echo -e "${YELLOW}${BOLD}==> WARNING:${RESET} ${YELLOW}$*${RESET}" >&2
}

error() {
    echo -e "${RED}${BOLD}==> ERROR:${RESET} ${RED}$*${RESET}" >&2
}

step() {
    echo -e "${CYAN}${BOLD}::${RESET} $*" >&2
}

die() {
    local code="${1:-$WULFUP_EXIT_ERROR}"
    shift || true
    error "$*"
    exit "$code"
}

#==============================================================================
# Config and confirmation
#==============================================================================

load_config() {
    local config_file
    for config_file in \
        "${XDG_CONFIG_HOME:-$HOME/.config}/wulfup/config" \
        "/etc/wulfup.conf"; do
        if [[ -f "$config_file" ]]; then
            info "Loading config: $config_file"
            # Validate first so syntax errors cannot partially apply settings.
            "$BASH" -n "$config_file" || die "$WULFUP_EXIT_ERROR" "Invalid config: $config_file"
            # shellcheck source=/dev/null
            source "$config_file"
            info "Loaded config: $config_file"
            return 0
        fi
    done
}

# mkdir is atomic on Linux and macOS; do not guess whether a stale lock is safe
# to remove (a package-manager child might still be running).
acquire_run_lock() {
    local state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/wulfup"
    WULFUP_RUN_LOCK="$state_dir/run.lock"
    local owner=''
    if [[ -f "$WULFUP_RUN_LOCK/pid" ]]; then
        read -r owner < "$WULFUP_RUN_LOCK/pid" || true
    fi
    if [[ "${WULFUP_LOCK_PARENT:-}" == "$PPID" && "$owner" == "$PPID" ]]; then
        return 0
    fi
    (umask 077; mkdir -p -- "$state_dir") ||
        die "$WULFUP_EXIT_PRECONDITION" "Cannot create lock directory: $state_dir"
    if ! (umask 077; mkdir -- "$WULFUP_RUN_LOCK") 2>/dev/null; then
        die "$WULFUP_EXIT_PRECONDITION" "Another run holds $WULFUP_RUN_LOCK (PID ${owner:-unknown}). If stale, verify no updater or package-manager children remain before removing pid and the empty lock directory."
    fi
    trap 'release_run_lock' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP
    printf '%s\n' "$$" > "$WULFUP_RUN_LOCK/pid"
}

release_run_lock() {
    local owner=''
    if [[ -f "$WULFUP_RUN_LOCK/pid" ]]; then
        read -r owner < "$WULFUP_RUN_LOCK/pid" || true
    fi
    if [[ "$owner" == "$$" ]]; then
        rm -f -- "$WULFUP_RUN_LOCK/pid"
        rmdir -- "$WULFUP_RUN_LOCK" || true
    fi
}

prune_logs() {
    local days="${WULFUP_LOG_KEEP_DAYS:-30}" file name
    [[ "$days" =~ ^(0|[1-9][0-9]{0,3})$ ]] ||
        die "$WULFUP_EXIT_ERROR" "WULFUP_LOG_KEEP_DAYS must be an integer from 0 to 9999 (0 keeps all logs)"
    [[ "$days" != 0 && -n "${WULFUP_LOG_FILE:-}" && "${WULFUP_LOG:-yes}" != no ]] || return 0
    # Only direct, regular transcript files with our exact naming conventions.
    # No recursion, symlink following, or cleanup of arbitrary .log files.
    while IFS= read -r -d '' file; do
        name="${file##*/}"
        [[ "$name" =~ ^wulfup(-other)?-([0-9]{8}T[0-9]{6}Z-[[:alnum:]]{6}|[0-9]{8}-[0-9]{6}\.log)$ ]] || continue
        [[ "$file" != "$WULFUP_LOG_FILE" ]] || continue
        rm -f -- "$file" || warn "Could not remove expired log: $file"
    done < <(find "${WULFUP_LOG_FILE%/*}" -mindepth 1 -maxdepth 1 -type f -mtime "+$days" -print0)
}

validate_config() {
    local name value
    local booleans=(AUTO_YES CONTINUE_ON_ERROR PACMAN_NOCONFIRM SEND_NOTIFICATION
        RUN_OTHER_UPDATES RUN_PACDIFF RUN_SYNC UPDATE_KEYRINGS SKIP_PREVIEW
        UPDATE_CASKS UPDATE_MAS RUN_CLEANUP RUN_DOCTOR CLEAN_CACHE RUN_AUTOREMOVE
        RUN_AUTOCLEAN CHECK_HELD CHECK_NEEDRESTART CHECK_REPOS CHECK_KERNEL
        SHOW_CHANGELOG FORCE_PHASED)
    for name in "${booleans[@]}" ${!WULFUP_OTHER_@}; do
        [[ -n "${!name+x}" ]] || continue
        value="${!name}"
        [[ "$value" == yes || "$value" == no ]] ||
            die "$WULFUP_EXIT_ERROR" "Invalid $name: expected yes or no"
    done
    for name in NALA_MODE CHECK_UBUNTU_PRO; do
        [[ -n "${!name+x}" ]] || continue
        [[ "${!name}" =~ ^(auto|yes|no)$ ]] ||
            die "$WULFUP_EXIT_ERROR" "Invalid $name: expected auto, yes, or no"
    done
    [[ "${AUR_HELPER:-}" =~ ^(yay|paru|pacman)?$ ]] || die 1 "Invalid AUR_HELPER: expected yay, paru, pacman, or empty"
    [[ "${PKG_MANAGER:-}" =~ ^(brew|port|both)?$ ]] || die 1 "Invalid PKG_MANAGER: expected brew, port, both, or empty"
    [[ "${PKG_MANAGER:-}" != both ]] || PKG_MANAGER=''
    [[ "${CACHE_LIMIT:-}" =~ ^[1-5]?$ ]] || die 1 "Invalid CACHE_LIMIT: expected 1-5 or empty"
    if [[ -n "${MIN_FREE_BYTES+x}" ]]; then
        # Canonical decimal, bounded below signed 64-bit overflow.
        [[ "$MIN_FREE_BYTES" =~ ^(0|[1-9][0-9]{0,17})$ ]] ||
            die 1 "Invalid MIN_FREE_BYTES: expected 0 or a positive decimal integer (up to 18 digits)"
    fi
}

confirm() {
    local prompt="$1"
    local default_yes="${2:-no}"

    if [[ "$AUTO_YES" == "yes" ]]; then
        return 0
    fi

    if [[ "$default_yes" == "yes" ]]; then
        read -p "$prompt" -n 1 -r < /dev/tty
        echo
        [[ $REPLY =~ ^[Nn]$ ]] && return 1
        return 0
    fi

    read -p "$prompt" -n 1 -r < /dev/tty
    echo
    [[ $REPLY =~ ^[Yy]$ ]]
}

record_failure() {
    FAILURES+=("$1")
}

#==============================================================================
# Command execution - shows command before running
#==============================================================================

run_cmd() {
    echo -e "${GREEN}${BOLD}\$${RESET} $*" >&2
    "$@"
}

run_sudo() {
    echo -e "${GREEN}${BOLD}\$ sudo${RESET} $*" >&2
    sudo "$@"
}

pacman_noconfirm_args() {
    if [[ "$PACMAN_NOCONFIRM" == "yes" ]]; then
        echo --noconfirm
    fi
}

handle_failure() {
    local context="$1"
    local code="${2:-$WULFUP_EXIT_ERROR}"

    if [[ "$CONTINUE_ON_ERROR" == "yes" ]]; then
        warn "$context (continuing due to --continue-on-error)"
        record_failure "$context"
        return 0
    fi

    die "$code" "$context"
}

report_failures() {
    if [[ ${#FAILURES[@]} -eq 0 ]]; then
        return 0
    fi

    echo >&2
    error "The following steps failed:"
    local failure
    for failure in "${FAILURES[@]}"; do
        echo "  - $failure" >&2
    done
    return 1
}

#==============================================================================
# Desktop notifications (cross-platform)
#==============================================================================

send_desktop_notification() {
    local title="${1:-System Update Complete}"
    local message="${2:-Update finished}"

    if [[ "$SEND_NOTIFICATION" == "no" ]]; then
        return 0
    fi

    if [[ -z "${DISPLAY:-}" ]] && [[ -z "${WAYLAND_DISPLAY:-}" ]]; then
        return 0
    fi

    if ! command -v notify-send &>/dev/null; then
        return 0
    fi

    run_cmd notify-send "$title" "$message" --icon=software-update-available || true
}