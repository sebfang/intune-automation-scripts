<#
.SYNOPSIS
    Opens a SYSTEM PowerShell session, or runs a script or command as SYSTEM, using Sysinternals PsExec.

.DESCRIPTION
    The Intune Management Extension runs Win32 app installs, detection scripts and remediations
    as NT AUTHORITY\SYSTEM. Something that works in an administrator session can still fail as
    SYSTEM (different profile, environment variables, mapped drives, proxy settings and user
    registry hive). This helper reproduces that context for troubleshooting on a TEST device.

    Modes:
      Interactive (default): runs 'PsExec.exe -accepteula -i -s powershell.exe' and opens a
                             SYSTEM PowerShell window for manual testing.
      Command:               with -ScriptPath or -Command, runs that script or command as SYSTEM
                             (non-interactively), shows its output, logs it and returns the exit code.

    PsExec is not included in this repository. Download it from Microsoft Sysinternals:
        https://learn.microsoft.com/sysinternals/downloads/psexec

    WARNING: a SYSTEM session has full control of the device. Confirm the identity with
    'whoami' (expected: nt authority\system), and close the SYSTEM window as soon as testing
    is finished. Use only on test devices you are authorised to administer.

.PARAMETER PsExecPath
    Full path to PsExec.exe (or PsExec64.exe). Default: C:\Tools\Sysinternals\PsExec.exe

.PARAMETER ScriptPath
    Local .ps1 file to run as SYSTEM, e.g. a detection script or a PSADT/installer test wrapper.

.PARAMETER Command
    PowerShell command to run as SYSTEM, e.g. 'whoami' or '..\troubleshooting\Test-IntuneNetworkEndpoints.ps1'.
    Passed as -EncodedCommand, so quotes and special characters are preserved.

.PARAMETER WorkingDirectory
    Working directory for the SYSTEM process. Default: the current folder.

.PARAMETER LogPath
    Log file for Command mode. Default: .\SystemContextTest_<yyyyMMdd-HHmmss>.log

.EXAMPLE
    .\Invoke-SystemContextTest.ps1
    Opens an interactive SYSTEM PowerShell window. Run 'whoami' first.

.EXAMPLE
    .\Invoke-SystemContextTest.ps1 -ScriptPath C:\Packages\Detect-7Zip.ps1
    Runs a detection script as SYSTEM and logs its output and exit code.

.EXAMPLE
    .\Invoke-SystemContextTest.ps1 -Command 'whoami; Test-NetConnection manage.microsoft.com -Port 443' -WhatIf
    Shows what would run as SYSTEM, without running it.
#>

#Requires -RunAsAdministrator

[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Interactive')]
param (
    [string]$PsExecPath = 'C:\Tools\Sysinternals\PsExec.exe',

    [Parameter(Mandatory, ParameterSetName = 'Script')]
    [string]$ScriptPath,

    [Parameter(Mandatory, ParameterSetName = 'Command')]
    [string]$Command,

    [string]$WorkingDirectory = (Get-Location).Path,

    [Parameter(ParameterSetName = 'Script')]
    [Parameter(ParameterSetName = 'Command')]
    [string]$LogPath = (Join-Path -Path (Get-Location) -ChildPath ("SystemContextTest_{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss')))
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-SystemWarning {
    Write-Host ''
    Write-Host '!!! SYSTEM CONTEXT WARNING !!!' -ForegroundColor Red
    Write-Host ' - The SYSTEM account has full control of this device.' -ForegroundColor Yellow
    Write-Host ' - Verify the identity with:  whoami   (expected: nt authority\system)' -ForegroundColor Yellow
    Write-Host ' - Close the SYSTEM window immediately after testing. Use test devices only.' -ForegroundColor Yellow
    Write-Host ''
}

# Common Windows Installer / Intune Win32 return codes
$knownExitCodes = @{
    0    = 'Success'
    1641 = 'Success - hard reboot initiated'
    1618 = 'Another installation is in progress (Intune retries)'
    1707 = 'Success'
    3010 = 'Success - soft reboot required'
}

try {
    # 1. PsExec check
    if (-not (Test-Path -Path $PsExecPath -PathType Leaf)) {
        Write-Host ''
        Write-Host "PsExec was not found at '$PsExecPath'." -ForegroundColor Yellow
        Write-Host 'To install Microsoft Sysinternals PsExec:' -ForegroundColor Yellow
        Write-Host '  1. Go to https://learn.microsoft.com/sysinternals/downloads/psexec'
        Write-Host '  2. Download PSTools.zip and extract PsExec.exe (or PsExec64.exe).'
        Write-Host "  3. Save it to $PsExecPath, or pass its location with -PsExecPath."
        Write-Host ''
        exit 1
    }

    $powershellExe = Join-Path -Path $env:SystemRoot -ChildPath 'System32\WindowsPowerShell\v1.0\powershell.exe'

    # 2. Interactive mode
    if ($PSCmdlet.ParameterSetName -eq 'Interactive') {
        $psexecArgs = @('-accepteula', '-nobanner', '-i', '-s', '-w', $WorkingDirectory, $powershellExe, '-NoExit', '-Command', 'whoami')
        Write-SystemWarning
        if (-not $PSCmdlet.ShouldProcess('NT AUTHORITY\SYSTEM', 'Open an interactive PowerShell window')) { return }

        Write-Host 'Opening a SYSTEM PowerShell window. This console waits until you close it...' -ForegroundColor Cyan
        & $PsExecPath @psexecArgs
        Write-Host ("SYSTEM session ended (PsExec exit code {0})." -f $LASTEXITCODE) -ForegroundColor Cyan
        return
    }

    # 3. Command mode (-ScriptPath or -Command)
    if ($PSCmdlet.ParameterSetName -eq 'Script') {
        if (-not (Test-Path -Path $ScriptPath -PathType Leaf)) { throw "Script not found: $ScriptPath" }
        $scriptFull = (Resolve-Path -Path $ScriptPath).Path
        $target     = $scriptFull
        # ExecutionPolicy Bypass applies to this one SYSTEM process only
        $psArgs     = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $scriptFull)
    }
    else {
        $target  = $Command
        $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($Command))
        $psArgs  = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded)
    }

    $psexecArgs = @('-accepteula', '-nobanner', '-s', '-w', $WorkingDirectory, $powershellExe) + $psArgs

    Write-SystemWarning
    Write-Host ("Target        : {0}" -f $target)
    Write-Host ("Working folder: {0}" -f $WorkingDirectory)
    if (-not $PSCmdlet.ShouldProcess('NT AUTHORITY\SYSTEM', "Run: $target")) { return }

    $started = Get-Date
    Write-Host 'Running as SYSTEM...' -ForegroundColor Cyan
    # PsExec writes status lines to stderr; with 'Stop', Windows PowerShell 5.1 would treat them as errors
    $previousPreference    = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output   = @(& $PsExecPath @psexecArgs 2>&1 | ForEach-Object { "$_" })
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousPreference
    }
    $duration = [math]::Round(((Get-Date) - $started).TotalSeconds, 1)

    $output | ForEach-Object { Write-Host "  $_" }

    $meaning = if ($knownExitCodes.ContainsKey($exitCode)) { $knownExitCodes[$exitCode] } else { 'See the script or installer documentation' }

    # 4. Log
    $logLines = @(
        "Date (UTC)  : $($started.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))"
        "Computer    : $env:COMPUTERNAME"
        "Context     : NT AUTHORITY\SYSTEM (via PsExec -s)"
        "Target      : $target"
        "Exit code   : $exitCode ($meaning)"
        "Duration (s): $duration"
        '--- Output ---'
    ) + $output
    $logFolder = Split-Path -Path $LogPath -Parent
    if ($logFolder -and -not (Test-Path -Path $logFolder)) { New-Item -Path $logFolder -ItemType Directory -Force | Out-Null }
    $logLines | Set-Content -Path $LogPath -Encoding UTF8

    Write-Host ''
    Write-Host '=== SYSTEM context test result ===' -ForegroundColor Cyan
    Write-Host ("Exit code : {0} ({1})" -f $exitCode, $meaning) -ForegroundColor $(if ($exitCode -in 0, 1707, 3010, 1641) { 'Green' } else { 'Red' })
    Write-Host ("Duration  : {0} s" -f $duration)
    Write-Host ("Log file  : {0}" -f (Resolve-Path -Path $LogPath))
    Write-Host 'Note: PowerShell returns 0/1 unless the script uses "exit <code>"; PsExec returns the process exit code.' -ForegroundColor Gray

    exit $exitCode
}
catch {
    Write-Host "SYSTEM context test failed: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
