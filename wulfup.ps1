#Requires -Version 7.2
# wulfup.ps1 - A transparent system updater for Windows
# Updates Scoop, Chocolatey, and WinGet packages, showing each command it runs.
#
# Arguments use the same GNU-style flags as the Bash wulfup (e.g. --other),
# so there is intentionally no param() block.

$progname = [IO.Path]::GetFileNameWithoutExtension($PSCommandPath)
$VERSION = '1.3.1'

# Informational requests must work without logging, configuration, sudo, or a
# supported package manager. Keep help plain for completion tools.
function Show-Usage {
    @"
wulfup - Transparent system updater for Windows (Scoop, Chocolatey, WinGet)

USAGE:
    $progname [OPTIONS]

OPTIONS:
    -h, --help              Show this help message
    -v, --version           Show version information

    Update Options:
    --other                 Run wulfup-other.ps1 for additional updates
    --continue-on-error     Warn and continue when a step fails
    --dry-run               Show what would run; only read-only queries execute
    --no-preview            Skip listing pending updates before upgrading
    --no-cleanup            Skip removing old Scoop versions and download cache
    --doctor                Run 'scoop checkup' (advisory)
    --no-reboot-check       Skip the pending-reboot check at the end

    Package Managers:
    --no-scoop              Skip Scoop
    --no-choco              Skip Chocolatey
    --no-winget             Skip WinGet
    --winget-user-only      Skip machine-scope WinGet packages (no elevation)

ELEVATION:
    Run wulfup from a normal (non-admin) shell. Chocolatey, machine-scope
    WinGet packages, and global Scoop apps are upgraded through Windows sudo,
    and only when updates are pending. Inline output needs sudo in normal mode
    (run once from an admin shell): sudo config --enable normal

CONFIGURATION:
    First existing file wins (PowerShell data file, never executed):
      `$env:XDG_CONFIG_HOME\wulfup\config.psd1  (default ~\.config\wulfup\config.psd1)
      `$env:ProgramData\wulfup\config.psd1

LOGS:
    `$env:XDG_STATE_HOME\wulfup\  (default ~\.local\state\wulfup\)

EXIT CODES:
    0  Success
    1  General error
    2  Failed precondition
    3  User aborted
"@
}

foreach ($arg in $args) {
    switch -CaseSensitive ($arg) {
        { $_ -in '-h', '--help' } { Show-Usage; exit 0 }
        { $_ -in '-v', '--version' } { "$progname version $VERSION"; exit 0 }
    }
}

$_wulfupLib = Join-Path $PSScriptRoot 'wulfup-lib.ps1'
if (-not (Test-Path -LiteralPath $_wulfupLib -PathType Leaf)) {
    [Console]::Error.WriteLine('wulfup-lib.ps1 not found')
    exit 1
}
. $_wulfupLib

#==============================================================================
# Settings (config keys share names with the Bash config where they overlap)
#==============================================================================

$RUN_OTHER_UPDATES = 'no'
$SKIP_PREVIEW = 'no'
$RUN_CLEANUP = 'yes'
$RUN_DOCTOR = 'no'
$CHECK_REBOOT = 'yes'
$UPDATE_SCOOP = 'yes'
$UPDATE_CHOCO = 'yes'
$UPDATE_WINGET = 'yes'
$WINGET_MACHINE = 'yes'

$CONFIG_KEYS = @(
    'RUN_OTHER_UPDATES', 'CONTINUE_ON_ERROR', 'SKIP_PREVIEW', 'RUN_CLEANUP',
    'RUN_DOCTOR', 'CHECK_REBOOT', 'UPDATE_SCOOP', 'UPDATE_CHOCO',
    'UPDATE_WINGET', 'WINGET_MACHINE'
)

$SUDO_MODE = ''

$WINGET_COMMON_ARGS = @(
    '--silent', '--accept-package-agreements', '--accept-source-agreements',
    '--disable-interactivity'
)

#==============================================================================
# Helpers
#==============================================================================

# Can elevated steps run? Warns once about sudo modes that hide output.
function Test-CanElevate([string]$What) {
    switch ($SUDO_MODE) {
        'missing' {
            Write-Warn "Skipping $What`: Windows sudo is not available (Windows 11 24H2 or later)"
            return $false
        }
        'disabled' {
            Write-Warn "Skipping $What`: sudo is disabled. Enable it from an admin shell: sudo config --enable normal"
            return $false
        }
    }
    return $true
}

function Show-Settings {
    $managers = @()
    if ($UPDATE_SCOOP -eq 'yes' -and (Test-CommandExists scoop)) { $managers += 'scoop' }
    if ($UPDATE_CHOCO -eq 'yes' -and (Test-CommandExists choco)) { $managers += 'choco' }
    if ($UPDATE_WINGET -eq 'yes' -and (Test-CommandExists winget)) { $managers += 'winget' }

    Write-Info 'Settings:'
    Write-Host "  Package managers:  $(if ($managers) { $managers -join ', ' } else { 'none' })"
    Write-Host "  Sudo mode:         $SUDO_MODE"
    Write-Host "  WinGet machine:    $WINGET_MACHINE"
    Write-Host "  Cleanup:           $RUN_CLEANUP"
    Write-Host "  Other updates:     $RUN_OTHER_UPDATES"
    Write-Host "  Continue on error: $CONTINUE_ON_ERROR"
    if ($DRY_RUN -eq 'yes') { Write-Host '  Dry run:           yes' }
    Write-Host ''
}

#==============================================================================
# Scoop
#==============================================================================

function Get-ScoopGlobalAppsDir {
    $globalRoot = if ($env:SCOOP_GLOBAL) { $env:SCOOP_GLOBAL } else { Join-Path $env:ProgramData 'scoop' }
    return (Join-Path $globalRoot 'apps')
}

function Update-Scoop {
    if ($UPDATE_SCOOP -ne 'yes' -or -not (Test-CommandExists scoop)) { return }

    Write-Info 'Updating Scoop...'
    Write-Host ''

    Write-Step 'Updating Scoop and buckets...'
    if (-not (Invoke-WulfupCommand scoop @('update'))) {
        Invoke-WulfupFailure 'Scoop update'
        return
    }
    Write-Host ''

    if ($SKIP_PREVIEW -ne 'yes') {
        Write-Step 'Checking for outdated apps...'
        # Advisory only: the upgrade below is what matters.
        Invoke-WulfupCommand scoop @('status') | Out-Null
        Write-Host ''
    }

    Write-Step 'Upgrading apps...'
    if (-not (Invoke-WulfupCommand scoop @('update', '*'))) {
        Invoke-WulfupFailure 'Scoop app upgrade'
    }
    Write-Host ''

    $globalApps = Get-ScoopGlobalAppsDir
    if ((Test-Path -LiteralPath $globalApps) -and (Get-ChildItem -LiteralPath $globalApps -Directory -ErrorAction Ignore)) {
        if (Test-CanElevate 'global Scoop apps') {
            Write-Step 'Upgrading global apps...'
            if (-not (Invoke-WulfupCommand -Elevate scoop @('update', '*', '--global'))) {
                Invoke-WulfupFailure 'Scoop global app upgrade'
            }
            Write-Host ''
        }
    }

    if ($RUN_CLEANUP -eq 'yes') {
        Write-Step 'Removing old versions and outdated download cache...'
        if (-not (Invoke-WulfupCommand scoop @('cleanup', '--all', '--cache'))) {
            Write-Warn 'scoop cleanup reported errors (often an app that is still running)'
        }
        Write-Host ''
    }

    if ($RUN_DOCTOR -eq 'yes') {
        Write-Step 'Running scoop checkup...'
        # Advisory only, like brew doctor in the Bash wulfup.
        if (-not (Invoke-WulfupCommand scoop @('checkup'))) {
            Write-Warn 'scoop checkup reported warnings (advisory, not fatal)'
        }
        Write-Host ''
    }
}

#==============================================================================
# Chocolatey
#==============================================================================

function Update-Chocolatey {
    if ($UPDATE_CHOCO -ne 'yes' -or -not (Test-CommandExists choco)) { return }

    Write-Info 'Updating Chocolatey...'
    Write-Host ''

    # Listing outdated packages needs no elevation, so check first and only
    # ask for UAC when there is something to upgrade.
    Write-Step 'Checking for outdated packages...'
    Write-Host "$($C.Green)$($C.Bold)`$$($C.Reset) choco outdated -r"
    $outdated = @(Get-CommandOutput choco @('outdated', '-r') |
        Where-Object { $_ -match '^[^|\s]+\|[^|]+\|[^|]+\|false$' })

    if ($outdated.Count -eq 0) {
        Write-Info 'Chocolatey packages are up to date'
        Write-Host ''
        return
    }

    if ($SKIP_PREVIEW -ne 'yes') {
        foreach ($line in $outdated) {
            $fields = $line.Split('|')
            Write-Host ("  {0,-32} {1} -> {2}" -f $fields[0], $fields[1], $fields[2])
        }
    }
    Write-Host ''

    if (-not (Test-CanElevate 'Chocolatey upgrades')) { return }

    Write-Step 'Upgrading packages...'
    # 1641/3010: success, reboot required
    if (-not (Invoke-WulfupCommand -Elevate -SuccessCodes 0, 1641, 3010 choco @('upgrade', 'all', '-y', '--no-progress'))) {
        Invoke-WulfupFailure 'Chocolatey upgrade'
    }
    Write-Host ''
}

#==============================================================================
# WinGet
#==============================================================================

# Does `winget upgrade --scope <scope>` list anything? Unknown output (for
# example a localized message) counts as "yes" so upgrades are never skipped.
function Test-WingetUpdatesPending([string]$Scope, [bool]$Show) {
    $listing = Get-CommandOutput winget @('upgrade', '--scope', $Scope,
        '--accept-source-agreements', '--disable-interactivity')
    $text = $listing -join "`n"

    if ($Show) {
        $listing | Where-Object { $_ -match '\S' -and $_ -notmatch '^\s*[-\\|/]\s*$' } | Out-Host
    }

    if ($text -match '\d+ upgrades? available') { return $true }
    if ($text -match 'No available upgrade found|No installed package found matching input criteria') { return $false }
    return $true
}

function Update-Winget {
    if ($UPDATE_WINGET -ne 'yes' -or -not (Test-CommandExists winget)) { return }

    Write-Info 'Updating WinGet packages...'
    Write-Host ''

    $show = $SKIP_PREVIEW -ne 'yes'

    # Packages whose version is unknown are left out (no --include-unknown);
    # they would otherwise be "upgraded" on every run. Pinned packages are
    # skipped by winget itself; pin anything another manager owns.
    # `winget upgrade --all` prints the same table itself, so only show the
    # user-scope listing when the upgrade won't run (dry run).
    $showUser = $show -and $DRY_RUN -eq 'yes'
    Write-Step 'Checking user-scope packages...'
    if ($showUser) {
        Write-Host "$($C.Green)$($C.Bold)`$$($C.Reset) winget upgrade --scope user"
    }
    if (Test-WingetUpdatesPending 'user' $showUser) {
        Write-Host ''
        Write-Step 'Upgrading user-scope packages...'
        if (-not (Invoke-WulfupCommand winget (@('upgrade', '--all', '--scope', 'user') + $WINGET_COMMON_ARGS))) {
            Invoke-WulfupFailure 'WinGet user-scope upgrade'
        }
    } else {
        Write-Info 'User-scope packages are up to date'
    }
    Write-Host ''

    if ($WINGET_MACHINE -ne 'yes') { return }

    Write-Step 'Checking machine-scope packages...'
    Write-Host "$($C.Green)$($C.Bold)`$$($C.Reset) winget upgrade --scope machine"
    if (-not (Test-WingetUpdatesPending 'machine' $show)) {
        Write-Info 'Machine-scope packages are up to date'
        Write-Host ''
        return
    }
    Write-Host ''

    if (-not (Test-CanElevate 'machine-scope WinGet upgrades')) { return }

    Write-Step 'Upgrading machine-scope packages...'
    if (-not (Invoke-WulfupCommand -Elevate winget (@('upgrade', '--all', '--scope', 'machine') + $WINGET_COMMON_ARGS))) {
        Invoke-WulfupFailure 'WinGet machine-scope upgrade'
    }
    Write-Host ''
}

#==============================================================================
# Post-update checks
#==============================================================================

function Test-PendingReboot {
    if ($REBOOT_REQUESTED) { return $true }
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    )
    foreach ($key in $keys) {
        if (Test-Path -LiteralPath $key) { return $true }
    }
    return $false
}

function Invoke-OtherUpdates {
    if ($RUN_OTHER_UPDATES -ne 'yes') { return }

    $other = Join-Path $PSScriptRoot 'wulfup-other.ps1'
    if (-not (Test-Path -LiteralPath $other -PathType Leaf)) {
        Write-Info 'No wulfup-other.ps1 found, skipping additional updates'
        return
    }

    Write-Info "Running additional updates from $other..."
    $saved = @{ CONTINUE_ON_ERROR = $env:CONTINUE_ON_ERROR; WULFUP_DRY_RUN = $env:WULFUP_DRY_RUN }
    try {
        $env:CONTINUE_ON_ERROR = $CONTINUE_ON_ERROR
        $env:WULFUP_DRY_RUN = $DRY_RUN
        $global:LASTEXITCODE = 0
        & $other
        $code = $LASTEXITCODE
    } finally {
        $env:CONTINUE_ON_ERROR = $saved.CONTINUE_ON_ERROR
        $env:WULFUP_DRY_RUN = $saved.WULFUP_DRY_RUN
    }
    if ($code -ne 0) {
        Invoke-WulfupFailure 'Additional updates (wulfup-other.ps1) failed'
    }
}

#==============================================================================
# Argument parsing
#==============================================================================

function Read-Arguments([string[]]$Arguments) {
    foreach ($arg in $Arguments) {
        switch -CaseSensitive ($arg) {
            '--other' { $script:RUN_OTHER_UPDATES = 'yes' }
            '--continue-on-error' { $script:CONTINUE_ON_ERROR = 'yes' }
            '--dry-run' { $script:DRY_RUN = 'yes' }
            '--no-preview' { $script:SKIP_PREVIEW = 'yes' }
            '--no-cleanup' { $script:RUN_CLEANUP = 'no' }
            '--doctor' { $script:RUN_DOCTOR = 'yes' }
            '--no-reboot-check' { $script:CHECK_REBOOT = 'no' }
            '--no-scoop' { $script:UPDATE_SCOOP = 'no' }
            '--no-choco' { $script:UPDATE_CHOCO = 'no' }
            '--no-winget' { $script:UPDATE_WINGET = 'no' }
            '--winget-user-only' { $script:WINGET_MACHINE = 'no' }
            default { Stop-Wulfup $WULFUP_EXIT_ERROR "Unknown option: $arg`nUse --help for usage information" }
        }
    }
}

#==============================================================================
# Main entry point
#==============================================================================

function Invoke-Main([string[]]$Arguments) {
    if (-not $IsWindows) {
        Stop-Wulfup $WULFUP_EXIT_PRECONDITION 'wulfup.ps1 is for Windows. Use the Bash wulfup on Linux and macOS.'
    }

    # Mirrors "do not run as root": elevation happens per command through sudo.
    if (Test-IsAdmin) {
        Stop-Wulfup $WULFUP_EXIT_ERROR 'Do not run wulfup from an elevated shell. It uses sudo when needed.'
    }

    Import-WulfupConfig $CONFIG_KEYS
    Read-Arguments $Arguments

    $script:SUDO_MODE = Get-SudoMode
    if ($SUDO_MODE -eq 'newWindow') {
        Write-Warn 'sudo is in Force New Window mode: elevated output opens in a separate window and is not logged.'
        Write-Warn 'For inline output, run once from an admin shell: sudo config --enable normal'
    }

    $found = @('scoop', 'choco', 'winget') | Where-Object { Test-CommandExists $_ }
    if (-not $found) {
        Stop-Wulfup $WULFUP_EXIT_PRECONDITION 'No supported package manager found (scoop, choco, or winget required)'
    }

    Write-Info 'Starting system update (Windows)...'
    Write-Host ''
    Show-Settings

    Update-Scoop
    Update-Chocolatey
    Update-Winget
    Invoke-OtherUpdates

    if ($CHECK_REBOOT -eq 'yes' -and (Test-PendingReboot)) {
        Write-Host ''
        Write-Warn 'A reboot is pending to finish installing updates.'
    }

    Write-Host ''
    if (Show-WulfupFailures) {
        Write-Success 'System update complete!'
    } else {
        Stop-Wulfup $WULFUP_EXIT_ERROR 'System update finished with errors'
    }
}

$_logStarted = $false
try {
    $_logStarted = Start-WulfupLog $progname
    Invoke-Main $args
    exit $WULFUP_EXIT_SUCCESS
} finally {
    Stop-WulfupLog $_logStarted
}
