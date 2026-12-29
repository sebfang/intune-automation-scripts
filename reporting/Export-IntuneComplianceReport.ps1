<#
.SYNOPSIS
    Summarises Intune device compliance state by operating system for audit evidence.

.DESCRIPTION
    Connects to Microsoft Graph with the least-privilege delegated scope
    DeviceManagementManagedDevices.Read.All, retrieves all Intune managed devices and
    produces:
      - a structured summary CSV (one row per operating system plus an 'All devices' row)
        with counts for Compliant, Noncompliant, InGracePeriod and Other states;
      - a concise console summary suitable for screenshots or audit notes;
      - optionally, a per-device detail CSV (which can be anonymised).

    The script is read-only and stores no tenant IDs, secrets or certificates.

.PARAMETER OutputFolder
    Folder for the CSV files. Default: current folder.

.PARAMETER TenantId
    Optional tenant ID or primary domain, supplied at run time.

.PARAMETER IncludeDeviceDetail
    Also export a per-device CSV (device, OS, compliance state, last sync).

.PARAMETER Anonymise
    Hashes device names, user principal names and device IDs in the detail CSV.

.EXAMPLE
    .\Export-IntuneComplianceReport.ps1

.EXAMPLE
    .\Export-IntuneComplianceReport.ps1 -OutputFolder .\reports -IncludeDeviceDetail -Anonymise

.NOTES
    Requires: Microsoft.Graph.Authentication and Microsoft.Graph.DeviceManagement modules.
    Permission: DeviceManagementManagedDevices.Read.All (delegated or application).
    Compliance states returned by Graph: compliant, noncompliant, inGracePeriod, conflict,
    error, unknown, configManager. The last four are grouped as 'Other'.
#>

#Requires -Modules Microsoft.Graph.Authentication, Microsoft.Graph.DeviceManagement

[CmdletBinding()]
param (
    [string]$OutputFolder = (Get-Location).Path,

    [string]$TenantId,

    [switch]$IncludeDeviceDetail,

    [switch]$Anonymise
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-ShortHash {
    param ([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return '' }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Value.ToLowerInvariant()))
    }
    finally {
        $sha.Dispose()
    }
    return ([System.BitConverter]::ToString($bytes) -replace '-', '').Substring(0, 12).ToLowerInvariant()
}

function Get-ComplianceRow {
    param (
        [string]$Label,
        [object[]]$Devices,
        [string]$GeneratedUtc
    )
    $total        = $Devices.Count
    $compliant    = @($Devices | Where-Object { "$($_.ComplianceState)" -eq 'compliant' }).Count
    $noncompliant = @($Devices | Where-Object { "$($_.ComplianceState)" -eq 'noncompliant' }).Count
    $grace        = @($Devices | Where-Object { "$($_.ComplianceState)" -eq 'inGracePeriod' }).Count
    $other        = $total - $compliant - $noncompliant - $grace

    [PSCustomObject]@{
        ReportGeneratedUtc = $GeneratedUtc
        OperatingSystem    = $Label
        TotalDevices       = $total
        Compliant          = $compliant
        Noncompliant       = $noncompliant
        InGracePeriod      = $grace
        Other              = $other
        CompliantPercent   = if ($total -gt 0) { [math]::Round(($compliant / $total) * 100, 1) } else { 0 }
    }
}

$connectedHere = $false

try {
    # 1. Connect with least privilege
    $requiredScope = 'DeviceManagementManagedDevices.Read.All'
    $context = Get-MgContext

    # Reconnect if there is no session, -TenantId was given (it may differ from the current one),
    # or the current session lacks the required scope
    if (-not $context -or $TenantId -or ($context.Scopes -and $context.Scopes -notcontains $requiredScope)) {
        $connectParams = @{ Scopes = $requiredScope; NoWelcome = $true }
        if ($TenantId) { $connectParams['TenantId'] = $TenantId }

        Write-Verbose "Connecting to Microsoft Graph with scope '$requiredScope'..."
        Connect-MgGraph @connectParams
        $connectedHere = $true
    }

    # 2. Retrieve devices (selected properties only)
    $properties = @('id', 'deviceName', 'userPrincipalName', 'operatingSystem', 'osVersion', 'complianceState', 'lastSyncDateTime')
    Write-Verbose 'Retrieving Intune managed devices...'
    $devices = @(Get-MgDeviceManagementManagedDevice -All -Property $properties)

    if ($devices.Count -eq 0) {
        Write-Warning 'No managed devices were returned. Check the account permissions and tenant.'
        return
    }

    $generatedUtc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    $timestamp    = Get-Date -Format 'yyyyMMdd-HHmm'

    if (-not (Test-Path -Path $OutputFolder)) {
        New-Item -Path $OutputFolder -ItemType Directory -Force | Out-Null
    }

    # 3. Build the summary: one row per OS, then a total row
    $summary = [System.Collections.Generic.List[object]]::new()

    $devices |
        Group-Object -Property { if ($_.OperatingSystem) { $_.OperatingSystem } else { 'Unknown' } } |
        Sort-Object -Property Count -Descending |
        ForEach-Object { $summary.Add((Get-ComplianceRow -Label $_.Name -Devices $_.Group -GeneratedUtc $generatedUtc)) }

    $totalRow = Get-ComplianceRow -Label 'All devices' -Devices $devices -GeneratedUtc $generatedUtc
    $summary.Add($totalRow)

    $summaryPath = Join-Path -Path $OutputFolder -ChildPath "IntuneComplianceSummary_$timestamp.csv"
    $summary | Export-Csv -Path $summaryPath -NoTypeInformation -Encoding UTF8

    # 4. Optional per-device detail
    $detailPath = $null
    if ($IncludeDeviceDetail) {
        $detailPath = Join-Path -Path $OutputFolder -ChildPath "IntuneComplianceDetail_$timestamp.csv"
        $devices | ForEach-Object {
            [PSCustomObject]@{
                DeviceId            = if ($Anonymise) { Get-ShortHash $_.Id }                else { $_.Id }
                DeviceName          = if ($Anonymise) { Get-ShortHash $_.DeviceName }        else { $_.DeviceName }
                UserPrincipalName   = if ($Anonymise) { Get-ShortHash $_.UserPrincipalName } else { $_.UserPrincipalName }
                OperatingSystem     = $_.OperatingSystem
                OSVersion           = $_.OsVersion
                ComplianceState     = "$($_.ComplianceState)"
                LastSyncDateTimeUtc = if ($_.LastSyncDateTime -and $_.LastSyncDateTime.Year -gt 1) { $_.LastSyncDateTime.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') } else { 'Never' }
            }
        } | Sort-Object -Property ComplianceState, OperatingSystem |
            Export-Csv -Path $detailPath -NoTypeInformation -Encoding UTF8
    }

    # 5. Console summary for audit notes
    Write-Host ''
    Write-Host '=== Intune device compliance summary ===' -ForegroundColor Cyan
    Write-Host ("Generated (UTC)  : {0}" -f $generatedUtc)
    Write-Host ("Total devices    : {0}" -f $totalRow.TotalDevices)
    Write-Host ("Compliant        : {0} ({1}%)" -f $totalRow.Compliant, $totalRow.CompliantPercent)
    Write-Host ("Noncompliant     : {0}" -f $totalRow.Noncompliant) -ForegroundColor $(if ($totalRow.Noncompliant -gt 0) { 'Yellow' } else { 'Gray' })
    Write-Host ("In grace period  : {0}" -f $totalRow.InGracePeriod)
    Write-Host ("Other states     : {0}  (unknown, error, conflict, configManager)" -f $totalRow.Other)
    Write-Host ''
    Write-Host 'By operating system:'
    $summary | Where-Object { $_.OperatingSystem -ne 'All devices' } |
        Format-Table -Property OperatingSystem, TotalDevices, Compliant, Noncompliant, InGracePeriod, Other, CompliantPercent -AutoSize

    Write-Host ("Summary CSV      : {0}" -f (Resolve-Path -Path $summaryPath))
    if ($detailPath) {
        Write-Host ("Detail CSV       : {0}  (anonymised: {1})" -f (Resolve-Path -Path $detailPath), [bool]$Anonymise)
    }
}
catch {
    # Write-Host, not Write-Error: with ErrorActionPreference Stop, Write-Error would throw again here
    Write-Host "Compliance report failed: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
finally {
    if ($connectedHere) {
        Disconnect-MgGraph | Out-Null
        Write-Verbose 'Disconnected from Microsoft Graph.'
    }
}
