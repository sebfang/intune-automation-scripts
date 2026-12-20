<#
.SYNOPSIS
    Intune Custom Compliance discovery script: reports Microsoft Defender Antivirus health.

.DESCRIPTION
    Discovers three settings that rules.json evaluates:
      DefenderServiceRunning     (Boolean) - the WinDefend service exists and is Running
      RealTimeProtectionEnabled  (Boolean) - Get-MpComputerStatus.RealTimeProtectionEnabled
      AntivirusSignatureAgeDays  (Int64)   - Get-MpComputerStatus.AntivirusSignatureAge

    Intune requirements met by this script:
      - every setting named in rules.json is always present in the output, with the correct
        data type, even when a check fails (otherwise Intune reports error 65008 or 65010);
      - the only output is one line of compressed JSON, returned as the last line.

    If a value cannot be read, the script reports a failing value (false, or 9999 days)
    so the device shows as non-compliant instead of producing an evaluation error.

    Read-only: makes no changes. Intune runs it as SYSTEM.

.EXAMPLE
    .\discovery.ps1
    {"DefenderServiceRunning":true,"RealTimeProtectionEnabled":true,"AntivirusSignatureAgeDays":0}
#>

[CmdletBinding()]
param ()

# Failing defaults: used whenever a value cannot be discovered
$hash = [ordered]@{
    DefenderServiceRunning    = $false
    RealTimeProtectionEnabled = $false
    AntivirusSignatureAgeDays = [int64]9999
}

try {
    $service = Get-Service -Name 'WinDefend' -ErrorAction Stop
    $hash.DefenderServiceRunning = ("$($service.Status)" -eq 'Running')
}
catch {
    # Service missing or inaccessible: keep the failing default
    Write-Verbose "WinDefend service check failed: $($_.Exception.Message)"
}

try {
    $status = Get-MpComputerStatus -ErrorAction Stop
    $hash.RealTimeProtectionEnabled = [bool]$status.RealTimeProtectionEnabled
    if ($null -ne $status.AntivirusSignatureAge) {
        $hash.AntivirusSignatureAgeDays = [int64]$status.AntivirusSignatureAge
    }
}
catch {
    # Defender module unavailable (e.g. third-party antivirus active): keep failing defaults
    Write-Verbose "Get-MpComputerStatus failed: $($_.Exception.Message)"
}

return $hash | ConvertTo-Json -Compress
