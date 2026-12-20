<#
.SYNOPSIS
    Intune Remediations detection script: checks the Intune Management Extension service.

.DESCRIPTION
    Compliant when the 'IntuneManagementExtension' service exists, its startup type is
    Automatic (including Automatic (Delayed Start)) and it is Running.

    Remediation contract:
      exit 0 - compliant, no remediation needed
      exit 1 - issue found, Intune runs Remediate-ImeServiceHealth.ps1

    Writes one status line to STDOUT, which Intune shows in the device status report.
    Run as SYSTEM, in 64-bit PowerShell. Read-only: makes no changes.

.EXAMPLE
    .\Detect-ImeServiceHealth.ps1
#>

[CmdletBinding()]
param ()

$serviceName = 'IntuneManagementExtension'

try {
    $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue

    if (-not $service) {
        Write-Output "NON-COMPLIANT: $serviceName service not found (Intune Management Extension not installed)."
        exit 1
    }

    $startType = "$($service.StartType)"
    $status    = "$($service.Status)"

    if ($startType -eq 'Automatic' -and $status -eq 'Running') {
        Write-Output "COMPLIANT: $serviceName StartType=$startType, Status=$status."
        exit 0
    }

    Write-Output "NON-COMPLIANT: $serviceName StartType=$startType, Status=$status (expected Automatic/Running)."
    exit 1
}
catch {
    Write-Output "ERROR: detection failed - $($_.Exception.Message)"
    exit 1
}
