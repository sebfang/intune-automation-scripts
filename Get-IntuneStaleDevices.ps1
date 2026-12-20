<#
.SYNOPSIS
    Reports Intune managed devices that have not synchronised for a given number of days.

.DESCRIPTION
    Connects to Microsoft Graph with the least-privilege delegated scope
    DeviceManagementManagedDevices.Read.All, retrieves all Intune managed devices,
    and exports those whose last check-in is older than the specified threshold
    (or that have never synchronised) to a CSV report.

    The script is read-only: it makes no changes to devices or policies.
    No tenant IDs, client secrets or certificates are stored in the script.

.PARAMETER DaysInactive
    Number of days without a sync after which a device is considered stale. Default: 30.

.PARAMETER OutputPath
    Path of the CSV report. Default: .\IntuneStaleDevices_<yyyyMMdd-HHmm>.csv

.PARAMETER TenantId
    Optional tenant ID or primary domain to sign in to. Supplied at run time, never hardcoded.

.PARAMETER Anonymise
    Replaces device names, user principal names, serial numbers and device IDs with
    short SHA-256 hashes, so the report can be shared as sample evidence.

.EXAMPLE
    .\Get-IntuneStaleDevices.ps1

.EXAMPLE
    .\Get-IntuneStaleDevices.ps1 -DaysInactive 60 -OutputPath .\reports\stale-60d.csv -Anonymise

.NOTES
    Requires: Microsoft.Graph.Authentication and Microsoft.Graph.DeviceManagement modules.
    Permission: DeviceManagementManagedDevices.Read.All (delegated or application).
#>

#Requires -Modules Microsoft.Graph.Authentication, Microsoft.Graph.DeviceManagement

[CmdletBinding()]
param (
    [ValidateRange(1, 3650)]
    [int]$DaysInactive = 30,

    [string]$OutputPath = (Join-Path -Path (Get-Location) -ChildPath ("IntuneStaleDevices_{0}.csv" -f (Get-Date -Format 'yyyyMMdd-HHmm'))),

    [string]$TenantId,

    [switch]$Anonymise
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-ShortHash {
    param ([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return '' }
    $sha   = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Value.ToLowerInvariant()))
    }
    finally {
        $sha.Dispose()
    }
    return ([System.BitConverter]::ToString($bytes) -replace '-', '').Substring(0, 12).ToLowerInvariant()
}

$connectedHere = $false

try {
    # 1. Connect with least privilege (only if there is no suitable existing session)
    $requiredScope = 'DeviceManagementManagedDevices.Read.All'
    $context = Get-MgContext

    if (-not $context -or ($context.Scopes -and $context.Scopes -notcontains $requiredScope)) {
        $connectParams = @{ Scopes = $requiredScope; NoWelcome = $true }
        if ($TenantId) { $connectParams['TenantId'] = $TenantId }

        Write-Verbose "Connecting to Microsoft Graph with scope '$requiredScope'..."
        Connect-MgGraph @connectParams
        $connectedHere = $true
    }

    # 2. Retrieve only the properties we need
    $properties = @(
        'id', 'deviceName', 'userPrincipalName', 'operatingSystem', 'osVersion',
        'lastSyncDateTime', 'enrolledDateTime', 'complianceState',
        'managementAgent', 'serialNumber'
    )

    Write-Verbose 'Retrieving Intune managed devices...'
    $devices = @(Get-MgDeviceManagementManagedDevice -All -Property $properties)

    if ($devices.Count -eq 0) {
        Write-Warning 'No managed devices were returned. Check the account permissions and tenant.'
        return
    }

    # 3. Filter for stale devices (client-side, for clarity and reliability)
    $nowUtc    = (Get-Date).ToUniversalTime()
    $cutoffUtc = $nowUtc.AddDays(-$DaysInactive)

    $staleDevices = foreach ($device in $devices) {
        $lastSync = $device.LastSyncDateTime
        $neverSynced = (-not $lastSync) -or ($lastSync.Year -le 1)

        if ($neverSynced -or $lastSync.ToUniversalTime() -lt $cutoffUtc) {
            $daysSince = if ($neverSynced) { $null } else { [int][math]::Floor(($nowUtc - $lastSync.ToUniversalTime()).TotalDays) }

            [PSCustomObject]@{
                DeviceId            = if ($Anonymise) { Get-ShortHash $device.Id }                else { $device.Id }
                DeviceName          = if ($Anonymise) { Get-ShortHash $device.DeviceName }        else { $device.DeviceName }
                UserPrincipalName   = if ($Anonymise) { Get-ShortHash $device.UserPrincipalName } else { $device.UserPrincipalName }
                SerialNumber        = if ($Anonymise) { Get-ShortHash $device.SerialNumber }      else { $device.SerialNumber }
                OperatingSystem     = $device.OperatingSystem
                OSVersion           = $device.OsVersion
                ComplianceState     = "$($device.ComplianceState)"
                ManagementAgent     = "$($device.ManagementAgent)"
                LastSyncDateTimeUtc = if ($neverSynced) { 'Never' } else { $lastSync.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
                DaysSinceLastSync   = $daysSince
                EnrolledDateTimeUtc = if ($device.EnrolledDateTime) { $device.EnrolledDateTime.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { '' }
            }
        }
    }
    $staleDevices = @($staleDevices | Sort-Object -Property DaysSinceLastSync -Descending)

    # 4. Export and summarise
    $outputFolder = Split-Path -Path $OutputPath -Parent
    if ($outputFolder -and -not (Test-Path -Path $outputFolder)) {
        New-Item -Path $outputFolder -ItemType Directory -Force | Out-Null
    }

    $staleDevices | Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8

    Write-Host ''
    Write-Host '=== Intune stale device report ===' -ForegroundColor Cyan
    Write-Host ("Threshold        : {0} days (last sync before {1:yyyy-MM-dd} UTC)" -f $DaysInactive, $cutoffUtc)
    Write-Host ("Devices checked  : {0}" -f $devices.Count)
    Write-Host ("Stale devices    : {0}" -f $staleDevices.Count)
    Write-Host ("Anonymised       : {0}" -f [bool]$Anonymise)
    Write-Host ("Report saved to  : {0}" -f (Resolve-Path -Path $OutputPath))

    if ($staleDevices.Count -gt 0) {
        Write-Host ''
        Write-Host 'Stale devices by operating system:'
        $staleDevices | Group-Object -Property OperatingSystem |
            Sort-Object -Property Count -Descending |
            Format-Table -Property @{ Label = 'OperatingSystem'; Expression = { $_.Name } }, Count -AutoSize
    }
}
catch {
    Write-Error "Stale device report failed: $($_.Exception.Message)"
    exit 1
}
finally {
    if ($connectedHere) {
        Disconnect-MgGraph | Out-Null
        Write-Verbose 'Disconnected from Microsoft Graph.'
    }
}
