<#
.SYNOPSIS
    Collects Intune, MDM and Autopilot diagnostics using Microsoft's TSS toolset plus built-in Windows tools.

.DESCRIPTION
    A wrapper around Microsoft's official TroubleShootingScript toolset (TSS), downloadable
    from https://aka.ms/getTSS, combined with the built-in MDM Diagnostics Tool
    (mdmdiagnosticstool.exe) and the Intune Management Extension logs.

    Each run writes everything to one timestamped folder:
        <OutputRoot>\<Scenario>_<COMPUTERNAME>_<yyyyMMdd-HHmmss>\
            TSS\             TSS output (-LogFolderPath)
            MDMDiag\         MDMDiagReport.zip from mdmdiagnosticstool.exe
            IME\             Copy of the Intune Management Extension logs (IntuneSync only)

    Scenario presets:
        Autopilot  : TSS setup report + MDM diagnostics for DeviceEnrollment, DeviceProvisioning and Autopilot.
        MDM        : TSS setup report + MDM diagnostics for DeviceEnrollment and DeviceProvisioning.
        IntuneSync : TSS setup report + MDM diagnostics for DeviceEnrollment + Intune Management Extension logs.

    The TSS command used by every preset is the documented '-CollectLog DND_SetupReport'.
    If a Microsoft engineer asks you for a different TSS command, pass it with -TssArguments.

    The EULA is accepted non-interactively with TSS's own -AcceptEula switch.

    Pre-flight checks follow Microsoft's TSS guidance:
      - not running in the PowerShell ISE;
      - PowerShell is in FullLanguage mode (constrained language mode blocks TSS);
      - no MachinePolicy/UserPolicy execution policy blocks scripts (reported, never changed);
      - execution policy set to RemoteSigned for this process only.
    If TSS fails, '.\TSS.ps1 -Stop -noBasiclog -noXray' is run to stop any traces left running.

    Reference: https://learn.microsoft.com/troubleshoot/windows-client/windows-tss/introduction-to-troubleshootingscript-toolset-tss

.PARAMETER Scenario
    Autopilot, MDM or IntuneSync.

.PARAMETER TssPath
    Folder that contains TSS.ps1. Default: C:\TSS

.PARAMETER OutputRoot
    Root folder for the timestamped output folder. Default: C:\MS_DATA\IntuneDiagnostics

.PARAMETER TssArguments
    Optional TSS arguments that replace the preset's TSS arguments, written as
    '-Name','value' pairs or '-Switch' entries, for example:
    -TssArguments '-CollectLog','DND_SetupReport','-Mini'
    They are converted to named parameters before TSS.ps1 is called.
    -AcceptEula and -LogFolderPath are always added by this script.

.PARAMETER SkipTss
    Collect only the built-in Windows diagnostics (useful when TSS is not yet available).

.PARAMETER ListScenarios
    Show the scenario traces supported by your TSS version (TSS.ps1 -ListSupportedScenarioTrace)
    and exit. Use this to find a scenario name to pass with -TssArguments.

.PARAMETER UpdateTss
    Update the TSS package first (TSS.ps1 -Update). TSS does not update itself automatically.

.PARAMETER UnblockTss
    Remove the 'downloaded from the internet' mark from the TSS scripts
    (Get-ChildItem <TssPath>\*.ps* -Recurse | Unblock-File). Use only for a TSS.zip you
    downloaded yourself from https://aka.ms/getTSS, if PowerShell shows a security warning.

.PARAMETER RemoteRun
    Pass TSS's -RemoteRun switch, for runs over PowerShell remoting or PsExec
    (suppresses PSR, video recording and opening Explorer).

.EXAMPLE
    .\Invoke-TssIntuneDiagnostics.ps1 -Scenario Autopilot

.EXAMPLE
    .\Invoke-TssIntuneDiagnostics.ps1 -Scenario IntuneSync -TssPath D:\Tools\TSS -OutputRoot D:\Logs

.EXAMPLE
    .\Invoke-TssIntuneDiagnostics.ps1 -ListScenarios

.NOTES
    Run from an elevated Windows PowerShell console, not the PowerShell ISE (TSS does not support ISE).
    Output can contain device names, user names, IP addresses and tenant details.
    Review and anonymise it before sharing outside your organisation.
#>

#Requires -RunAsAdministrator

[CmdletBinding(DefaultParameterSetName = 'Collect')]
param (
    [Parameter(Mandatory, ParameterSetName = 'Collect')]
    [ValidateSet('Autopilot', 'MDM', 'IntuneSync')]
    [string]$Scenario,

    [Parameter(Mandatory, ParameterSetName = 'List')]
    [switch]$ListScenarios,

    [string]$TssPath = 'C:\TSS',

    [Parameter(ParameterSetName = 'Collect')]
    [string]$OutputRoot = 'C:\MS_DATA\IntuneDiagnostics',

    [Parameter(ParameterSetName = 'Collect')]
    [string[]]$TssArguments,

    [Parameter(ParameterSetName = 'Collect')]
    [switch]$SkipTss,

    [switch]$UpdateTss,

    [switch]$UnblockTss,

    [Parameter(ParameterSetName = 'Collect')]
    [switch]$RemoteRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$presets = @{
    Autopilot  = @{ TssArgs = @{ CollectLog = 'DND_SetupReport' }; MdmAreas = 'DeviceEnrollment;DeviceProvisioning;Autopilot'; CopyIme = $false }
    MDM        = @{ TssArgs = @{ CollectLog = 'DND_SetupReport' }; MdmAreas = 'DeviceEnrollment;DeviceProvisioning';           CopyIme = $false }
    IntuneSync = @{ TssArgs = @{ CollectLog = 'DND_SetupReport' }; MdmAreas = 'DeviceEnrollment';                              CopyIme = $true  }
}

function Write-Step {
    param ([string]$Message, [string]$Colour = 'Cyan')
    Write-Host ('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'), $Message) -ForegroundColor $Colour
}

function Show-TssMissingHelp {
    param ([string]$Folder)
    Write-Host ''
    Write-Host "TSS.ps1 was not found in '$Folder'." -ForegroundColor Yellow
    Write-Host 'To install the official Microsoft TSS toolset:' -ForegroundColor Yellow
    Write-Host '  1. Download TSS.zip from https://aka.ms/getTSS'
    Write-Host "  2. Extract it to $Folder (so that $Folder\TSS.ps1 exists)."
    Write-Host '  3. Re-run this script, or use -TssPath to point to another folder.'
    Write-Host '  Documentation: https://learn.microsoft.com/troubleshoot/windows-client/windows-tss/introduction-to-troubleshootingscript-toolset-tss'
    Write-Host ''
}

function Test-TssPrerequisite {
    # Returns $true if TSS can run in this session; reports problems without changing policy
    if ($Host.Name -eq 'Windows PowerShell ISE Host') {
        throw 'TSS is not supported in the PowerShell ISE. Run this script from an elevated PowerShell console.'
    }
    if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
        Write-Step "PowerShell is in $($ExecutionContext.SessionState.LanguageMode) mode. TSS needs FullLanguage; ask your administrator for a temporary exemption." 'Red'
        return $false
    }
    $blocking = Get-ExecutionPolicy -List | Where-Object {
        $_.Scope -in 'MachinePolicy', 'UserPolicy' -and "$($_.ExecutionPolicy)" -eq 'Restricted'
    }
    if ($blocking) {
        Write-Step ("Execution policy is set to Restricted by Group Policy ({0}). TSS cannot run until an administrator allows RemoteSigned. This script does not change Group Policy settings." -f (($blocking.Scope) -join ', ')) 'Red'
        return $false
    }
    # Process scope only: does not change the machine's execution policy
    Set-ExecutionPolicy -Scope Process -ExecutionPolicy RemoteSigned -Force
    return $true
}

function ConvertTo-TssParameter {
    # Converts '-Name','value' / '-Switch' tokens into a hashtable for named splatting.
    # (Splatting a plain array would pass '-Name' strings to TSS.ps1 as positional values.)
    param ([string[]]$Tokens)
    $parameters = [ordered]@{}
    $i = 0
    while ($i -lt $Tokens.Count) {
        if ($Tokens[$i] -notmatch '^-(\w+)$') {
            throw "Unexpected TSS argument '$($Tokens[$i])'. Use '-Name','value' pairs or '-Switch' entries."
        }
        $name = $Matches[1]
        if (($i + 1) -lt $Tokens.Count -and $Tokens[$i + 1] -notmatch '^-\w+$') {
            $parameters[$name] = $Tokens[$i + 1]
            $i += 2
        }
        else {
            $parameters[$name] = $true
            $i++
        }
    }
    return $parameters
}

function Format-TssCommand {
    param ([System.Collections.IDictionary]$Parameters)
    $parts = foreach ($key in $Parameters.Keys) {
        if ($Parameters[$key] -is [bool]) { "-$key" } else { "-$key '$($Parameters[$key])'" }
    }
    return '.\TSS.ps1 ' + ($parts -join ' ')
}

function Invoke-Tss {
    param ([string]$Folder, [System.Collections.IDictionary]$Parameters)
    Push-Location -Path $Folder
    try {
        & (Join-Path -Path $Folder -ChildPath 'TSS.ps1') @Parameters
    }
    finally {
        Pop-Location
    }
}

$results = [ordered]@{ TSS = 'Not run'; MDMDiag = 'Not run'; IME = 'Not applicable' }

try {
    $tssScript = Join-Path -Path $TssPath -ChildPath 'TSS.ps1'
    $tssReady  = $false

    if (-not $SkipTss) {
        if (-not (Test-Path -Path $tssScript)) {
            Show-TssMissingHelp -Folder $TssPath
            $results.TSS = 'Not run - TSS.ps1 not found'
        }
        else {
            if ($UnblockTss) {
                Write-Step "Unblocking TSS scripts in $TssPath"
                Get-ChildItem -Path (Join-Path -Path $TssPath -ChildPath '*.ps*') -Recurse | Unblock-File -Confirm:$false
            }
            $tssReady = Test-TssPrerequisite
            if (-not $tssReady) { $results.TSS = 'Not run - prerequisites not met (see messages above)' }
            elseif ($UpdateTss) {
                Write-Step 'Updating the TSS package (TSS.ps1 -Update)...'
                try { Invoke-Tss -Folder $TssPath -Parameters @{ Update = $true } }
                catch { Write-Step "TSS update failed; continuing with the installed version: $($_.Exception.Message)" 'Yellow' }
            }
        }
    }

    # List mode: show supported scenario traces and exit
    if ($ListScenarios) {
        if ($tssReady) {
            Write-Step 'Scenario traces supported by this TSS version:'
            Invoke-Tss -Folder $TssPath -Parameters @{ ListSupportedScenarioTrace = $true }
            Write-Host ''
            Write-Host "For component traces run: .\TSS.ps1 -ListSupportedTrace   |   For keyword help: .\TSS.ps1 -Help <keyword>" -ForegroundColor Gray
        }
        return
    }

    $preset    = $presets[$Scenario]
    $runFolder = Join-Path -Path $OutputRoot -ChildPath ("{0}_{1}_{2}" -f $Scenario, $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    New-Item -Path $runFolder -ItemType Directory -Force | Out-Null
    Write-Step "Scenario '$Scenario'. Output folder: $runFolder"

    # 1. TSS
    if ($SkipTss) {
        $results.TSS = 'Skipped (-SkipTss)'
    }
    elseif ($tssReady) {
        $tssOut  = Join-Path -Path $runFolder -ChildPath 'TSS'
        New-Item -Path $tssOut -ItemType Directory -Force | Out-Null

        $tssParams = [ordered]@{}
        $source = if ($TssArguments) { ConvertTo-TssParameter -Tokens $TssArguments } else { $preset.TssArgs }
        foreach ($key in $source.Keys) { $tssParams[$key] = $source[$key] }
        $tssParams['AcceptEula']    = $true
        $tssParams['LogFolderPath'] = $tssOut
        if ($RemoteRun) { $tssParams['RemoteRun'] = $true }

        Write-Step ("Running TSS: {0}" -f (Format-TssCommand -Parameters $tssParams))
        Write-Step 'This can take several minutes. Do not close the window.' 'Gray'

        try {
            Invoke-Tss -Folder $TssPath -Parameters $tssParams
            $results.TSS = "Completed - $tssOut"
        }
        catch {
            $results.TSS = "Failed - $($_.Exception.Message)"
            Write-Step "TSS reported an error: $($_.Exception.Message)" 'Red'
            # Microsoft's documented clean-up after an unexpected TSS error
            Write-Step 'Stopping any traces left running (TSS.ps1 -Stop -noBasiclog -noXray)...' 'Yellow'
            try { Invoke-Tss -Folder $TssPath -Parameters @{ Stop = $true; noBasiclog = $true; noXray = $true } }
            catch { Write-Step "Clean-up also failed: $($_.Exception.Message). Close this window and open a new elevated PowerShell window." 'Red' }
        }
    }

    # 2. Built-in MDM Diagnostics Tool
    try {
        $mdmTool = Join-Path -Path $env:SystemRoot -ChildPath 'System32\MdmDiagnosticsTool.exe'
        if (-not (Test-Path -Path $mdmTool)) { throw 'MdmDiagnosticsTool.exe was not found on this device.' }

        $mdmOut = Join-Path -Path $runFolder -ChildPath 'MDMDiag'
        New-Item -Path $mdmOut -ItemType Directory -Force | Out-Null
        $mdmZip = Join-Path -Path $mdmOut -ChildPath 'MDMDiagReport.zip'

        Write-Step "Running MdmDiagnosticsTool for areas: $($preset.MdmAreas)"
        & $mdmTool -area $preset.MdmAreas -zip $mdmZip | Out-Null

        if (Test-Path -Path $mdmZip) { $results.MDMDiag = "Completed - $mdmZip" }
        else { $results.MDMDiag = "Failed - no output (exit code $LASTEXITCODE)" }
    }
    catch {
        $results.MDMDiag = "Failed - $($_.Exception.Message)"
        Write-Step $results.MDMDiag 'Red'
    }

    # 3. Intune Management Extension logs (IntuneSync)
    if ($preset.CopyIme) {
        try {
            $imeLogs = Join-Path -Path $env:ProgramData -ChildPath 'Microsoft\IntuneManagementExtension\Logs'
            if (Test-Path -Path $imeLogs) {
                $imeOut = Join-Path -Path $runFolder -ChildPath 'IME'
                Copy-Item -Path $imeLogs -Destination $imeOut -Recurse -Force
                $results.IME = "Copied - $imeOut"
            }
            else {
                $results.IME = 'Not found - Intune Management Extension may not be installed'
            }
        }
        catch {
            $results.IME = "Failed - $($_.Exception.Message)"
        }
    }

    # 4. Summary and privacy reminder
    Write-Host ''
    Write-Host '=== Diagnostics summary ===' -ForegroundColor Cyan
    $results.GetEnumerator() | ForEach-Object { Write-Host ('{0,-8}: {1}' -f $_.Key, $_.Value) }
    Write-Host ("Output  : {0}" -f $runFolder)
    Write-Host ''
    Write-Host 'PRIVACY: these logs can contain device names, user names, email addresses, IP addresses,' -ForegroundColor Yellow
    Write-Host 'tenant IDs and certificate details. Review and anonymise them before sharing, and upload' -ForegroundColor Yellow
    Write-Host 'only through an approved channel such as a Microsoft support secure workspace.' -ForegroundColor Yellow
}
catch {
    Write-Host "Diagnostics collection failed: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
