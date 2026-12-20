<#
.SYNOPSIS
    Intune Remediations remediation script: restores the Intune Management Extension service.

.DESCRIPTION
    Sets the 'IntuneManagementExtension' service startup type to Automatic and starts it.

    Exit codes:
      exit 0 - service is Automatic and Running after remediation
      exit 1 - remediation failed (service missing, or could not be configured or started)

    Writes one status line to STDOUT for the Intune device status report.
    Run as SYSTEM, in 64-bit PowerShell. After this script runs, Intune runs the detection
    script again to confirm the result.

.EXAMPLE
    .\Remediate-ImeServiceHealth.ps1
#>

[CmdletBinding(SupportsShouldProcess)]
param ()

$serviceName = 'IntuneManagementExtension'

try {
    $service = Get-Service -Name $serviceName -ErrorAction Stop

    if ("$($service.StartType)" -ne 'Automatic' -and $PSCmdlet.ShouldProcess($serviceName, 'Set startup type to Automatic')) {
        Set-Service -Name $serviceName -StartupType Automatic -ErrorAction Stop
    }

    if ("$($service.Status)" -ne 'Running' -and $PSCmdlet.ShouldProcess($serviceName, 'Start service')) {
        Start-Service -Name $serviceName -ErrorAction Stop
        (Get-Service -Name $serviceName).WaitForStatus('Running', [TimeSpan]::FromSeconds(30))
    }

    $service = Get-Service -Name $serviceName
    if ("$($service.StartType)" -eq 'Automatic' -and "$($service.Status)" -eq 'Running') {
        Write-Output "REMEDIATED: $serviceName StartType=Automatic, Status=Running."
        exit 0
    }

    Write-Output "FAILED: $serviceName StartType=$($service.StartType), Status=$($service.Status) after remediation."
    exit 1
}
catch {
    Write-Output "FAILED: remediation error - $($_.Exception.Message)"
    exit 1
}
