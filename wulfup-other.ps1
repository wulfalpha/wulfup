#Requires -Version 7.2
# wulfup-other.ps1 - Additional updates for developer tools on Windows
# Called by wulfup.ps1 when --other is used; can also be run directly.

$_wulfupLog = $false
$_wulfupLib = Join-Path $PSScriptRoot 'wulfup-lib.ps1'
if (-not (Test-Path -LiteralPath $_wulfupLib -PathType Leaf)) {
    [Console]::Error.WriteLine('wulfup-lib.ps1 not found')
    exit 1
}
. $_wulfupLib

# Updater toggles (override in config.psd1)
$WULFUP_OTHER_RUST = 'yes'
$WULFUP_OTHER_CARGO = 'yes'
$WULFUP_OTHER_NPM = 'yes'
$WULFUP_OTHER_PIPX = 'yes'
$WULFUP_OTHER_UV = 'yes'
$WULFUP_OTHER_GO = 'yes'
$WULFUP_OTHER_TLDR = 'yes'
$WULFUP_OTHER_LAZY_NVIM = 'yes'
$WULFUP_OTHER_YAZI = 'yes'
$WULFUP_OTHER_DOOM = 'yes'

# Keys wulfup.ps1 owns are accepted silently, since both share one config file.
$CONFIG_KEYS = @(
    'WULFUP_OTHER_RUST', 'WULFUP_OTHER_CARGO', 'WULFUP_OTHER_NPM',
    'WULFUP_OTHER_PIPX', 'WULFUP_OTHER_UV', 'WULFUP_OTHER_GO',
    'WULFUP_OTHER_TLDR', 'WULFUP_OTHER_LAZY_NVIM', 'WULFUP_OTHER_YAZI',
    'WULFUP_OTHER_DOOM', 'CONTINUE_ON_ERROR',
    'RUN_OTHER_UPDATES', 'SKIP_PREVIEW', 'RUN_CLEANUP', 'RUN_DOCTOR',
    'CHECK_REBOOT', 'UPDATE_SCOOP', 'UPDATE_CHOCO', 'UPDATE_WINGET',
    'WINGET_MACHINE'
)

# Run one updater; exceptions and $false results become recorded failures.
function Invoke-Updater([string]$Name, [scriptblock]$Updater) {
    try {
        $ok = & $Updater
    } catch {
        Write-Err $_.Exception.Message
        $ok = $false
    }
    if ($ok -eq $false) {
        Invoke-WulfupFailure $Name
    }
}

#==============================================================================
# Update functions: return $false on failure, anything else means success/skip
#==============================================================================

function Update-Rust {
    if ($WULFUP_OTHER_RUST -ne 'yes' -or -not (Test-CommandExists rustup)) { return }
    Write-Step 'Updating Rust toolchain...'
    Invoke-WulfupCommand rustup @('update')
}

function Update-CargoPackages {
    if ($WULFUP_OTHER_CARGO -ne 'yes') { return }
    if (-not (Test-CommandExists cargo) -or -not (Test-CommandExists cargo-install-update)) { return }
    Write-Step 'Updating cargo-installed packages...'
    Invoke-WulfupCommand cargo @('install-update', '-a')
}

function Update-NpmGlobals {
    if ($WULFUP_OTHER_NPM -ne 'yes' -or -not (Test-CommandExists npm)) { return }

    $npmRoot = (Get-CommandOutput npm @('root', '-g') | Select-Object -Last 1)
    if (-not $npmRoot -or -not (Test-Path -LiteralPath $npmRoot)) { return }

    # Don't fight an installer over its own tree (e.g. C:\Program Files\nodejs).
    if ($npmRoot.StartsWith($env:ProgramFiles, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Info "npm globals live under $npmRoot (system-managed), skipping"
        return
    }

    $probe = Join-Path $npmRoot ".wulfup-write-test-$PID"
    try {
        New-Item -ItemType File -Path $probe -ErrorAction Stop | Out-Null
        Remove-Item -LiteralPath $probe -ErrorAction Ignore
    } catch {
        Write-Warn "npm global root not writable: $npmRoot"
        return $false
    }

    # Count real globals, ignoring the tree root line and npm itself.
    $packages = @(Get-CommandOutput npm @('ls', '-g', '--depth=0', '--parseable') |
        Select-Object -Skip 1 |
        Where-Object { $_ -and $_ -notmatch '[\\/]node_modules[\\/]npm$' })
    if ($packages.Count -eq 0) {
        Write-Info 'No user-installed global npm packages, skipping'
        return
    }

    Write-Step 'Updating global npm packages...'
    Invoke-WulfupCommand npm @('update', '-g')
}

function Update-Pipx {
    if ($WULFUP_OTHER_PIPX -ne 'yes' -or -not (Test-CommandExists pipx)) { return }

    $list = (Get-CommandOutput pipx @('list', '--short')) -join "`n"
    if (-not $list.Trim()) {
        Write-Info 'No pipx packages installed, skipping'
        return
    }

    Write-Step 'Updating pipx packages...'
    Invoke-WulfupCommand pipx @('upgrade-all')
}

function Update-Uv {
    if ($WULFUP_OTHER_UV -ne 'yes' -or -not (Test-CommandExists uv)) { return }
    # uv itself is left to whichever package manager installed it.

    $tools = (Get-CommandOutput uv @('tool', 'list')) -join "`n"
    if ($tools -match '(?m)^\S+ v\S+') {
        Write-Step 'Updating uv tools...'
        if (-not (Invoke-WulfupCommand uv @('tool', 'upgrade', '--all'))) { return $false }
    }

    $pythons = (Get-CommandOutput uv @('python', 'list', '--only-installed', '--managed-python')) -join "`n"
    if ($pythons.Trim()) {
        Write-Step 'Updating uv-managed Python versions...'
        Invoke-WulfupCommand uv @('python', 'upgrade')
    }
}

function Update-GoPackages {
    if ($WULFUP_OTHER_GO -ne 'yes') { return }
    if (-not (Test-CommandExists go) -or -not (Test-CommandExists gup)) { return }
    Write-Step 'Updating Go packages...'
    Invoke-WulfupCommand gup @('update')
}

function Update-Tldr {
    if ($WULFUP_OTHER_TLDR -ne 'yes' -or -not (Test-CommandExists tldr)) { return }
    Write-Step 'Updating tldr cache...'
    Invoke-WulfupCommand tldr @('--update')
}

function Update-LazyNvim {
    if ($WULFUP_OTHER_LAZY_NVIM -ne 'yes' -or -not (Test-CommandExists nvim)) { return }

    # Same lookup as nvim's stdpath('config') on Windows.
    $configDir = if ($env:XDG_CONFIG_HOME) { Join-Path $env:XDG_CONFIG_HOME 'nvim' } else { Join-Path $env:LOCALAPPDATA 'nvim' }
    if (-not (Test-Path -LiteralPath (Join-Path $configDir 'lazy-lock.json'))) { return }

    Write-Step 'Updating Neovim plugins via lazy.nvim...'
    Invoke-WulfupCommand nvim @('--headless', '+Lazy! sync', '+qa')
}

function Update-YaziPlugins {
    if ($WULFUP_OTHER_YAZI -ne 'yes' -or -not (Test-CommandExists ya)) { return }
    Write-Step 'Updating yazi plugins...'
    Invoke-WulfupCommand ya @('pkg', 'upgrade')
}

function Update-DoomEmacs {
    if ($WULFUP_OTHER_DOOM -ne 'yes' -or -not (Test-CommandExists doom)) { return }

    Write-Step 'Updating Doom Emacs...'
    # `doom up` fetches from upstream git and intermittently fails with
    # "Failed to fetch from upstream"; a short backoff clears most of them.
    foreach ($attempt in 1..3) {
        if (Invoke-WulfupCommand doom @('up')) { break }
        if ($attempt -eq 3) { return $false }
        Write-Warn "doom up failed (attempt $attempt/3), retrying in 5s..."
        Start-Sleep -Seconds 5
    }

    Write-Step 'Syncing Doom Emacs and updating packages...'
    Invoke-WulfupCommand doom @('sync', '-u')
}

#==============================================================================
# Main execution
#==============================================================================

function Invoke-Main {
    # Settings passed down from wulfup.ps1 override the config file.
    $parentContinue = $env:CONTINUE_ON_ERROR
    Import-WulfupConfig $CONFIG_KEYS
    if ($parentContinue) { $script:CONTINUE_ON_ERROR = $parentContinue }

    Write-Info 'Running additional package updates...'
    Write-Host ''

    Invoke-Updater 'rust' { Update-Rust }
    Invoke-Updater 'cargo' { Update-CargoPackages }
    Invoke-Updater 'npm' { Update-NpmGlobals }
    Invoke-Updater 'pipx' { Update-Pipx }
    Invoke-Updater 'uv' { Update-Uv }
    Invoke-Updater 'go' { Update-GoPackages }
    Invoke-Updater 'tldr' { Update-Tldr }
    Invoke-Updater 'lazy.nvim' { Update-LazyNvim }
    Invoke-Updater 'yazi' { Update-YaziPlugins }
    Invoke-Updater 'doom-emacs' { Update-DoomEmacs }

    Write-Host ''
    if (Show-WulfupFailures) {
        Write-Success 'Additional updates complete'
    } else {
        Stop-Wulfup $WULFUP_EXIT_ERROR 'Additional updates finished with errors'
    }
}

try {
    $_wulfupLog = Start-WulfupLog 'wulfup-other'
    Invoke-Main
    exit $WULFUP_EXIT_SUCCESS
} finally {
    Stop-WulfupLog $_wulfupLog
}
