<#
.SYNOPSIS
    Collects this device's Windows Autopilot hardware hash into an Intune-ready CSV.

.DESCRIPTION
    Reads DeviceHardwareData from the MDM_DevDetail_Ext01 WMI class
    (namespace root/cimv2/mdm/dmmap), the BIOS serial number and the Windows Product ID,
    then writes a CSV that can be imported in the Intune admin centre under
    Windows Autopilot > Devices > Import.

    CSV header (exactly as Intune expects):
        Device Serial Number,Windows Product ID,Hardware Hash
    With -GroupTag:
        Device Serial Number,Windows Product ID,Hardware Hash,Group Tag

    The file is written as UTF-8 without a byte-order mark and without quotation marks,
    which avoids common import errors.

.PARAMETER OutputPath
    Path of the CSV file. Default: .\AutopilotHWID_<COMPUTERNAME>.csv

.PARAMETER GroupTag
    Optional Autopilot group tag (used by dynamic device groups), e.g. 'Finance-Laptops'.

.PARAMETER Append
    Add this device to an existing CSV (for collecting several devices into one file).
    The existing header must match.

.EXAMPLE
    .\Get-AutopilotHardwareHash.ps1

.EXAMPLE
    .\Get-AutopilotHardwareHash.ps1 -OutputPath D:\AutopilotHWID.csv -GroupTag 'Finance-Laptops'

.EXAMPLE
    .\Get-AutopilotHardwareHash.ps1 -OutputPath \\server\share\batch01.csv -GroupTag 'Kiosk' -Append

.NOTES
    The hardware hash identifies the device's hardware. Treat the CSV as sensitive and
    delete it once it has been imported.
#>

#Requires -RunAsAdministrator

[CmdletBinding()]
param (
    [string]$OutputPath = (Join-Path -Path (Get-Location) -ChildPath ("AutopilotHWID_{0}.csv" -f $env:COMPUTERNAME)),

    [ValidateLength(1, 256)]
    [string]$GroupTag,

    [switch]$Append
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

try {
    Write-Host 'Collecting Windows Autopilot device information...' -ForegroundColor Cyan

    # 1. Hardware hash from the MDM bridge WMI provider
    $devDetail = Get-CimInstance -Namespace 'root/cimv2/mdm/dmmap' -ClassName 'MDM_DevDetail_Ext01' `
        -Filter "InstanceID='Ext' AND ParentID='./DevDetail'"

    if (-not $devDetail -or [string]::IsNullOrWhiteSpace($devDetail.DeviceHardwareData)) {
        throw 'DeviceHardwareData is empty. Confirm the script is running elevated on a supported Windows 10/11 edition.'
    }
    $hardwareHash = $devDetail.DeviceHardwareData

    # 2. Serial number from the BIOS
    $serialNumber = (Get-CimInstance -ClassName 'Win32_BIOS').SerialNumber
    if ([string]::IsNullOrWhiteSpace($serialNumber)) {
        throw 'The BIOS serial number is empty. Intune requires a serial number for import.'
    }
    $serialNumber = $serialNumber.Trim()

    # 3. Windows Product ID (optional for Intune; left blank if unavailable)
    $productId = ''
    try {
        $productId = "$((Get-CimInstance -ClassName 'Win32_OperatingSystem').SerialNumber)".Trim()
    }
    catch {
        Write-Warning 'Windows Product ID could not be read; the column will be left blank (Intune accepts this).'
    }

    # 4. Build the CSV lines
    $header = 'Device Serial Number,Windows Product ID,Hardware Hash'
    $row    = '{0},{1},{2}' -f $serialNumber, $productId, $hardwareHash
    if ($PSBoundParameters.ContainsKey('GroupTag')) {
        if ($GroupTag -match ',') { throw 'GroupTag must not contain a comma.' }
        $header += ',Group Tag'
        $row    += ",$GroupTag"
    }

    $outputFolder = Split-Path -Path $OutputPath -Parent
    if ($outputFolder -and -not (Test-Path -Path $outputFolder)) {
        New-Item -Path $outputFolder -ItemType Directory -Force | Out-Null
    }

    $fullPath = [System.IO.Path]::GetFullPath($OutputPath)
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    if ($Append -and (Test-Path -Path $fullPath)) {
        $existingHeader = (Get-Content -Path $fullPath -TotalCount 1).Trim()
        if ($existingHeader -ne $header) {
            throw "The existing CSV header does not match ('$existingHeader'). Use the same -GroupTag setting or a new file."
        }
        $existingLines = @(Get-Content -Path $fullPath | Where-Object { $_.Trim() })
        if ($existingLines | Where-Object { $_ -like "$serialNumber,*" }) {
            Write-Warning "Serial number $serialNumber is already in this file. No row was added."
        }
        else {
            [System.IO.File]::AppendAllText($fullPath, $row + [Environment]::NewLine, $utf8NoBom)
        }
    }
    else {
        [System.IO.File]::WriteAllLines($fullPath, [string[]]@($header, $row), $utf8NoBom)
    }

    # 5. Console output
    Write-Host ''
    Write-Host '=== Autopilot hardware hash collected ===' -ForegroundColor Green
    Write-Host ("Serial number : {0}" -f $serialNumber)
    Write-Host ("Product ID    : {0}" -f $(if ($productId) { $productId } else { '(blank)' }))
    Write-Host ("Hash length   : {0} characters" -f $hardwareHash.Length)
    if ($GroupTag) { Write-Host ("Group tag     : {0}" -f $GroupTag) }
    Write-Host ("CSV exported  : {0}" -f $fullPath) -ForegroundColor Green
    Write-Host ''
    Write-Host 'Import in Intune: Windows Autopilot > Devices > Import.' -ForegroundColor Gray
    Write-Host 'The CSV identifies this device - delete it after import.' -ForegroundColor Yellow
}
catch {
    Write-Host "Failed to collect the hardware hash: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
