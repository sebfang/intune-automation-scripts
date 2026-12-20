<#
.SYNOPSIS
    Detects the Configuration Manager (ConfigMgr) client and, only with -Uninstall, removes it.

.DESCRIPTION
    A migration helper for moving Windows devices from Configuration Manager (or co-management)
    to Intune-only management.

    Default (detection only, no changes):
      - CcmExec (SMS Agent Host) service: present, startup type and status
      - C:\Windows\ccmsetup\ccmsetup.exe: present or not
      - root\ccm WMI namespace: client version (SMS_Client) and assigned site code
        (SMS_Authority), where accessible
      - Intune MDM enrolment: whether an enrolment with ProviderID 'MS DM Server' exists

    Opt-in uninstall (-Uninstall):
      - refuses to continue if no Intune MDM enrolment is found, unless -SkipEnrollmentCheck
        is used, so a device is not left unmanaged;
      - runs 'ccmsetup.exe /uninstall', waits for it to finish and reports the exit code;
      - points to C:\Windows\ccmsetup\Logs\ccmsetup.log for troubleshooting.
      ConfirmImpact is High, so you are prompted unless -Confirm:$false is used. -WhatIf is supported.

    Before uninstalling, confirm in Intune that the device is enrolled and compliant, and that
    no co-management workloads still point to Configuration Manager.

.PARAMETER Uninstall
    Remove the Configuration Manager client. Without this switch the script changes nothing.

.PARAMETER SkipEnrollmentCheck
    Allow -Uninstall even if no Intune MDM enrolment is detected locally. Use with care.

.PARAMETER TimeoutMinutes
    Maximum time to wait for ccmsetup.exe /uninstall. Default: 30.

.EXAMPLE
    .\Remove-ConfigMgrClient.ps1
    Reports the ConfigMgr client and Intune enrolment status. Changes nothing.

.EXAMPLE
    .\Remove-ConfigMgrClient.ps1 -Uninstall -WhatIf
    Shows what would happen, without uninstalling.

.EXAMPLE
    .\Remove-ConfigMgrClient.ps1 -Uninstall
    Uninstalls the client after confirmation, if the device is enrolled in Intune.
#>

#Requires -RunAsAdministrator

[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param (
    [switch]$Uninstall,

    [switch]$SkipEnrollmentCheck,

    [ValidateRange(1, 240)]
    [int]$TimeoutMinutes = 30
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ccmSetupPath = Join-Path -Path $env:SystemRoot -ChildPath 'ccmsetup\ccmsetup.exe'
$ccmSetupLog  = Join-Path -Path $env:SystemRoot -ChildPath 'ccmsetup\Logs\ccmsetup.log'

function Get-ConfigMgrClientStatus {
    $status = [ordered]@{
        ServicePresent       = $false
        ServiceStartType     = 'N/A'
        ServiceStatus        = 'N/A'
        CcmSetupPresent      = Test-Path -Path $ccmSetupPath -PathType Leaf
        ClientVersion        = 'Not available'
        SiteCode             = 'Not available'
        IntuneMdmEnrolled    = $false
    }

    $service = Get-Service -Name 'CcmExec' -ErrorAction SilentlyContinue
    if ($service) {
        $status.ServicePresent   = $true
        $status.ServiceStartType = "$($service.StartType)"
        $status.ServiceStatus    = "$($service.Status)"
    }

    try {
        $client = Get-CimInstance -Namespace 'root\ccm' -ClassName 'SMS_Client' -ErrorAction Stop
        if ($client -and $client.PSObject.Properties['ClientVersion'] -and $client.ClientVersion) { $status.ClientVersion = $client.ClientVersion }
    }
    catch { Write-Verbose "root\ccm SMS_Client not accessible: $($_.Exception.Message)" }

    try {
        $authority = Get-CimInstance -Namespace 'root\ccm' -ClassName 'SMS_Authority' -ErrorAction Stop | Select-Object -First 1
        if ($authority -and "$($authority.Name)" -match '^SMS:(.+)$') { $status.SiteCode = $Matches[1] }
    }
    catch { Write-Verbose "root\ccm SMS_Authority not accessible: $($_.Exception.Message)" }

    # Intune MDM enrolment (read-only registry check)
    $enrollmentRoot = 'HKLM:\SOFTWARE\Microsoft\Enrollments'
    if (Test-Path -Path $enrollmentRoot) {
        foreach ($key in Get-ChildItem -Path $enrollmentRoot -ErrorAction SilentlyContinue) {
            $props = Get-ItemProperty -Path $key.PSPath -ErrorAction SilentlyContinue
            if ($props -and $props.PSObject.Properties['ProviderID'] -and $props.ProviderID -eq 'MS DM Server') {
                $status.IntuneMdmEnrolled = $true
                break
            }
        }
    }

    [PSCustomObject]$status
}

try {
    # 1. Detection (always runs, read-only)
    $status    = Get-ConfigMgrClientStatus
    $installed = $status.ServicePresent -or $status.CcmSetupPresent -or ($status.ClientVersion -ne 'Not available')

    Write-Host ''
    Write-Host '=== Configuration Manager client status ===' -ForegroundColor Cyan
    Write-Host ("CcmExec service     : {0}" -f $(if ($status.ServicePresent) { "Present ($($status.ServiceStartType), $($status.ServiceStatus))" } else { 'Not found' }))
    Write-Host ("ccmsetup.exe        : {0}" -f $(if ($status.CcmSetupPresent) { $ccmSetupPath } else { 'Not found' }))
    Write-Host ("Client version      : {0}" -f $status.ClientVersion)
    Write-Host ("Assigned site code  : {0}" -f $status.SiteCode)
    Write-Host ("Intune MDM enrolment: {0}" -f $(if ($status.IntuneMdmEnrolled) { 'Found' } else { 'Not found' })) -ForegroundColor $(if ($status.IntuneMdmEnrolled) { 'Green' } else { 'Yellow' })
    Write-Host ("Summary             : {0}" -f $(if ($installed) { 'ConfigMgr client detected' } else { 'No ConfigMgr client detected' }))

    if (-not $Uninstall) {
        Write-Host ''
        Write-Host 'Detection only - no changes made. To remove the client, re-run with -Uninstall (try -WhatIf first).' -ForegroundColor Gray
        $status
        return
    }

    # 2. Opt-in uninstall
    if (-not $installed) {
        Write-Host 'Nothing to uninstall.' -ForegroundColor Green
        return
    }
    if (-not $status.CcmSetupPresent) {
        throw "ccmsetup.exe not found at $ccmSetupPath. Copy ccmsetup.exe from the site server's Client folder to that path, or remove the client with your normal ConfigMgr process."
    }
    if (-not $status.IntuneMdmEnrolled -and -not $SkipEnrollmentCheck) {
        throw 'No Intune MDM enrolment was found. Removing the ConfigMgr client could leave this device unmanaged. Enrol the device first, or use -SkipEnrollmentCheck if you are certain.'
    }

    Write-Host ''
    Write-Host 'Before continuing, confirm in Intune that this device is enrolled and that no co-management workloads still point to Configuration Manager.' -ForegroundColor Yellow

    if (-not $PSCmdlet.ShouldProcess($env:COMPUTERNAME, 'Uninstall the Configuration Manager client (ccmsetup.exe /uninstall)')) {
        return
    }

    Write-Host 'Running ccmsetup.exe /uninstall. This can take several minutes...' -ForegroundColor Cyan
    $process = Start-Process -FilePath $ccmSetupPath -ArgumentList '/uninstall' -PassThru -WindowStyle Hidden
    if (-not $process.WaitForExit($TimeoutMinutes * 60 * 1000)) {
        throw "ccmsetup.exe did not finish within $TimeoutMinutes minutes. Check $ccmSetupLog."
    }
    $exitCode = $process.ExitCode

    # ccmsetup.exe can hand work to a second instance; wait for any remaining one to finish
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    while ((Get-Process -Name 'ccmsetup' -ErrorAction SilentlyContinue) -and (Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 10
    }

    $after = Get-ConfigMgrClientStatus

    Write-Host ''
    Write-Host '=== Uninstall result ===' -ForegroundColor Cyan
    Write-Host ("ccmsetup exit code  : {0}" -f $exitCode) -ForegroundColor $(if ($exitCode -eq 0) { 'Green' } else { 'Red' })
    Write-Host ("CcmExec service     : {0}" -f $(if ($after.ServicePresent) { 'Still present' } else { 'Removed' }))
    Write-Host ("Log file            : {0}" -f $ccmSetupLog)
    if ($exitCode -ne 0 -or $after.ServicePresent) {
        Write-Host 'The uninstall may not have completed. Review ccmsetup.log (search for "CcmSetup is exiting with return code").' -ForegroundColor Yellow
    }

    exit $exitCode
}
catch {
    Write-Host "ConfigMgr client script failed: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Troubleshooting log: $ccmSetupLog" -ForegroundColor Gray
    exit 1
}
