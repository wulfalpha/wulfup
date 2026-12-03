# wulfup-lib.ps1 - Shared functions for the Windows (PowerShell) wulfup scripts
# Dot-source this file; it mirrors wulfup-lib.sh.

$script:WULFUP_LIB_LOADED = $true

# Exit codes (same as the Bash scripts)
$script:WULFUP_EXIT_SUCCESS = 0
$script:WULFUP_EXIT_ERROR = 1
$script:WULFUP_EXIT_PRECONDITION = 2
$script:WULFUP_EXIT_ABORTED = 3

# Behavior (overridden by config / CLI / parent wulfup)
$script:CONTINUE_ON_ERROR = if ($env:CONTINUE_ON_ERROR) { $env:CONTINUE_ON_ERROR } else { 'no' }
$script:DRY_RUN = if ($env:WULFUP_DRY_RUN) { $env:WULFUP_DRY_RUN } else { 'no' }
$script:FAILURES = [System.Collections.Generic.List[string]]::new()
$script:REBOOT_REQUESTED = $false

# Color definitions
if (-not [Console]::IsOutputRedirected -and -not $env:NO_COLOR) {
    $script:C = @{
        Red    = $PSStyle.Foreground.Red
        Green  = $PSStyle.Foreground.Green
        Yellow = $PSStyle.Foreground.Yellow
        Blue   = $PSStyle.Foreground.Blue
        Cyan   = $PSStyle.Foreground.Cyan
        Bold   = $PSStyle.Bold
        Reset  = $PSStyle.Reset
    }
} else {
    $script:C = @{ Red = ''; Green = ''; Yellow = ''; Blue = ''; Cyan = ''; Bold = ''; Reset = '' }
}

#==============================================================================
# Output functions
#==============================================================================

function Write-Info([string]$Message) {
    Write-Host "$($C.Blue)$($C.Bold)==>$($C.Reset) $($C.Bold)$Message$($C.Reset)"
}

function Write-Success([string]$Message) {
    Write-Host "$($C.Green)$($C.Bold)==>$($C.Reset) $($C.Green)$Message$($C.Reset)"
}

function Write-Warn([string]$Message) {
    Write-Host "$($C.Yellow)$($C.Bold)==> WARNING:$($C.Reset) $($C.Yellow)$Message$($C.Reset)"
}

function Write-Err([string]$Message) {
    Write-Host "$($C.Red)$($C.Bold)==> ERROR:$($C.Reset) $($C.Red)$Message$($C.Reset)"
}

function Write-Step([string]$Message) {
    Write-Host "$($C.Cyan)$($C.Bold)::$($C.Reset) $Message"
}

# die: print an error and exit the calling script (finally blocks still run).
function Stop-Wulfup([int]$Code = $WULFUP_EXIT_ERROR, [string]$Message) {
    Write-Err $Message
    exit $Code
}

#==============================================================================
# Paths, config, and logging
#==============================================================================

function Get-WulfupConfigHome {
    if ($env:XDG_CONFIG_HOME) { return $env:XDG_CONFIG_HOME }
    return (Join-Path $HOME '.config')
}

function Get-WulfupStateHome {
    if ($env:XDG_STATE_HOME) { return $env:XDG_STATE_HOME }
    return (Join-Path $HOME '.local\state')
}

# Load the first existing config file. Config is a PowerShell data file
# (.psd1), so it is parsed as data and never executed. Only keys listed in
# -Allowed are applied; others are reported and ignored.
function Import-WulfupConfig([string[]]$Allowed) {
    $candidates = @(
        (Join-Path (Get-WulfupConfigHome) 'wulfup\config.psd1')
        (Join-Path $env:ProgramData 'wulfup\config.psd1')
    )
    foreach ($file in $candidates) {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { continue }

        try {
            $data = Import-PowerShellDataFile -LiteralPath $file
        } catch {
            Stop-Wulfup $WULFUP_EXIT_ERROR "Invalid config file ${file}: $($_.Exception.Message)"
        }

        foreach ($key in $data.Keys) {
            if ($key -notin $Allowed) {
                Write-Warn "Ignoring unknown config key '$key' in $file"
                continue
            }
            $value = $data[$key]
            if ($value -is [bool]) { $value = if ($value) { 'yes' } else { 'no' } }
            Set-Variable -Scope Script -Name $key -Value ([string]$value)
        }
        Write-Info "Loaded config: $file"
        return
    }

    # No .psd1 found. A Bash-style `config` beside it is easy to mistake for
    # a working Windows config, so say why it is not used.
    foreach ($file in $candidates) {
        $bashConfig = [IO.Path]::ChangeExtension($file, $null).TrimEnd('.')
        if (Test-Path -LiteralPath $bashConfig -PathType Leaf) {
            Write-Warn "Found $bashConfig, but on Windows wulfup reads only config.psd1."
            Write-Warn "Create $file with your settings, e.g. @{ RUN_OTHER_UPDATES = 'yes' }"
            return
        }
    }
}

# Record this run with Start-Transcript, unless a parent wulfup already is.
# Returns $true when this call started the transcript (caller must stop it).
function Start-WulfupLog([string]$Name) {
    if ($env:WULFUP_LOGGED) { return $false }

    $logDir = Join-Path (Get-WulfupStateHome) 'wulfup'
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
    $logFile = Join-Path $logDir ('{0}-{1:yyyyMMdd-HHmmss}.log' -f $Name, (Get-Date))
    Start-Transcript -LiteralPath $logFile -UseMinimalHeader | Out-Null
    $env:WULFUP_LOGGED = '1'
    return $true
}

function Stop-WulfupLog([bool]$Started) {
    if (-not $Started) { return }
    Remove-Item Env:\WULFUP_LOGGED -ErrorAction Ignore
    try { Stop-Transcript | Out-Null } catch { }
}

#==============================================================================
# Elevation
#==============================================================================

function Test-IsAdmin {
    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Returns: missing, disabled, newWindow, disableInput, or normal
function Get-SudoMode {
    if (-not (Get-Command sudo.exe -CommandType Application -ErrorAction Ignore)) { return 'missing' }
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Sudo'
    $enabled = (Get-ItemProperty -LiteralPath $key -Name Enabled -ErrorAction Ignore).Enabled
    switch ($enabled) {
        1 { return 'newWindow' }
        2 { return 'disableInput' }
        3 { return 'normal' }
        default { return 'disabled' }
    }
}

#==============================================================================
# Command execution - shows command before running
#==============================================================================

# Run a command, echoing it first. Pass arguments as an array, e.g.
#   Invoke-WulfupCommand scoop @("update", "*")
# so GNU-style flags are not parsed as PowerShell parameters. Output is routed
# through the host so the transcript captures it. Returns $true when the exit
# code is in -SuccessCodes.
# With -Elevate the command runs through Windows sudo.
function Invoke-WulfupCommand {
    param(
        [Parameter(Mandatory, Position = 0)][string]$Command,
        [Parameter(Position = 1)][string[]]$Arguments = @(),
        [int[]]$SuccessCodes = @(0),
        [switch]$Elevate
    )

    $display = (@($Command) + $Arguments) -join ' '
    if ($Elevate) {
        Write-Host "$($C.Green)$($C.Bold)`$ sudo$($C.Reset) $display"
    } else {
        Write-Host "$($C.Green)$($C.Bold)`$$($C.Reset) $display"
    }

    if ($DRY_RUN -eq 'yes') {
        Write-Host '   (dry run: not executed)'
        return $true
    }

    $global:LASTEXITCODE = 0
    try {
        if ($Elevate) {
            & sudo.exe $Command @Arguments 2>&1 | ForEach-Object { "$_" } | Out-Host
        } else {
            & $Command @Arguments 2>&1 | ForEach-Object { "$_" } | Out-Host
        }
    } catch {
        Write-Err $_.Exception.Message
        return $false
    }

    $code = $global:LASTEXITCODE
    if ($code -in 1641, 3010) { $script:REBOOT_REQUESTED = $true }
    return ($code -in $SuccessCodes)
}

# Run a read-only query and return its output lines (also in dry-run mode).
# Pass arguments as an array, as with Invoke-WulfupCommand.
function Get-CommandOutput {
    param(
        [Parameter(Mandatory, Position = 0)][string]$Command,
        [Parameter(Position = 1)][string[]]$Arguments = @()
    )
    try {
        return @(& $Command @Arguments 2>&1 | ForEach-Object { "$_" })
    } catch {
        return @()
    }
}

#==============================================================================
# Failure handling
#==============================================================================

function Add-WulfupFailure([string]$Context) {
    $FAILURES.Add($Context)
}

function Invoke-WulfupFailure([string]$Context, [int]$Code = $WULFUP_EXIT_ERROR) {
    if ($CONTINUE_ON_ERROR -eq 'yes') {
        Write-Warn "$Context (continuing due to --continue-on-error)"
        Add-WulfupFailure $Context
        return
    }
    Stop-Wulfup $Code $Context
}

# Returns $true when no failures were recorded.
function Show-WulfupFailures {
    if ($FAILURES.Count -eq 0) { return $true }

    Write-Host ''
    Write-Err 'The following steps failed:'
    foreach ($failure in $FAILURES) {
        Write-Host "  - $failure"
    }
    return $false
}

function Test-CommandExists([string]$Name) {
    return [bool](Get-Command $Name -ErrorAction Ignore)
}
