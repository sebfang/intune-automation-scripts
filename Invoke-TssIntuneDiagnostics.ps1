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

.PARAMETER Scenario
    Autopilot, MDM or IntuneSync.

.PARAMETER TssPath
    Folder that contains TSS.ps1. Default: C:\TSS

.PARAMETER OutputRoot
    Root folder for the timestamped output folder. Default: C:\MS_DATA\IntuneDiagnostics

.PARAMETER TssArguments
    Optional TSS arguments that replace the preset's TSS arguments, for example:
    -TssArguments '-CollectLog','DND_SetupReport','-Mini'
    -AcceptEula and -LogFolderPath are always added by this script.

.PARAMETER SkipTss
    Collect only the built-in Windows diagnostics (useful when TSS is not yet available).

.EXAMPLE
    .\Invoke-TssIntuneDiagnostics.ps1 -Scenario Autopilot

.EXAMPLE
    .\Invoke-TssIntuneDiagnostics.ps1 -Scenario IntuneSync -TssPath D:\Tools\TSS -OutputRoot D:\Logs

.NOTES
    Run from an elevated Windows PowerShell console, not the PowerShell ISE (TSS does not support ISE).
    Output can contain device names, user names, IP addresses and tenant details.
    Review and anonymise it before sharing outside your organisation.
#>

#Requires -RunAsAdministrator

[CmdletBinding()]
param (
    [Parameter(Mandatory)]
    [ValidateSet('Autopilot', 'MDM', 'IntuneSync')]
    [string]$Scenario,

    [string]$TssPath = 'C:\TSS',

    [string]$OutputRoot = 'C:\MS_DATA\IntuneDiagnostics',

    [string[]]$TssArguments,

    [switch]$SkipTss
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$presets = @{
    Autopilot  = @{ TssArgs = @('-CollectLog', 'DND_SetupReport'); MdmAreas = 'DeviceEnrollment;DeviceProvisioning;Autopilot'; CopyIme = $false }
    MDM        = @{ TssArgs = @('-CollectLog', 'DND_SetupReport'); MdmAreas = 'DeviceEnrollment;DeviceProvisioning';           CopyIme = $false }
    IntuneSync = @{ TssArgs = @('-CollectLog', 'DND_SetupReport'); MdmAreas = 'DeviceEnrollment';                              CopyIme = $true  }
}

function Write-Step {
    param ([string]$Message, [string]$Colour = 'Cyan')
    Write-Host ('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'), $Message) -ForegroundColor $Colour
}

$results = [ordered]@{ TSS = 'Not run'; MDMDiag = 'Not run'; IME = 'Not applicable' }

try {
    if ($Host.Name -eq 'Windows PowerShell ISE Host') {
        throw 'TSS is not supported in the PowerShell ISE. Run this script from an elevated PowerShell console.'
    }

    $preset    = $presets[$Scenario]
    $runFolder = Join-Path -Path $OutputRoot -ChildPath ("{0}_{1}_{2}" -f $Scenario, $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    New-Item -Path $runFolder -ItemType Directory -Force | Out-Null
    Write-Step "Scenario '$Scenario'. Output folder: $runFolder"

    # 1. TSS
    if ($SkipTss) {
        $results.TSS = 'Skipped (-SkipTss)'
    }
    else {
        $tssScript = Join-Path -Path $TssPath -ChildPath 'TSS.ps1'
        if (-not (Test-Path -Path $tssScript)) {
            Write-Host ''
            Write-Host "TSS.ps1 was not found in '$TssPath'." -ForegroundColor Yellow
            Write-Host 'To install the official Microsoft TSS toolset:' -ForegroundColor Yellow
            Write-Host '  1. Download TSS.zip from https://aka.ms/getTSS'
            Write-Host "  2. Extract it to $TssPath (so that $tssScript exists)."
            Write-Host '  3. Re-run this script, or use -TssPath to point to another folder.'
            Write-Host '  Documentation: https://learn.microsoft.com/troubleshoot/windows-client/windows-tss/introduction-to-troubleshootingscript-toolset-tss'
            Write-Host ''
            $results.TSS = 'Not run - TSS.ps1 not found'
        }
        else {
            $tssOut  = Join-Path -Path $runFolder -ChildPath 'TSS'
            New-Item -Path $tssOut -ItemType Directory -Force | Out-Null

            $tssArgs = if ($TssArguments) { $TssArguments } else { $preset.TssArgs }
            $tssArgs = @($tssArgs) + @('-AcceptEula', '-LogFolderPath', $tssOut)

            Write-Step ("Running TSS: .\TSS.ps1 {0}" -f ($tssArgs -join ' '))
            Write-Step 'This can take several minutes. Do not close the window.' 'Gray'

            # Process-scoped only: does not change the machine's execution policy
            Set-ExecutionPolicy -Scope Process -ExecutionPolicy RemoteSigned -Force

            Push-Location -Path $TssPath
            try {
                & $tssScript @tssArgs
                $results.TSS = "Completed - $tssOut"
            }
            catch {
                $results.TSS = "Failed - $($_.Exception.Message)"
                Write-Step "TSS reported an error: $($_.Exception.Message)" 'Red'
            }
            finally {
                Pop-Location
            }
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
