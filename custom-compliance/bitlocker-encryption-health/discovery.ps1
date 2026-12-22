<#
.SYNOPSIS
    Intune Custom Compliance discovery script: reports BitLocker encryption health.

.DESCRIPTION
    Discovers five settings that rules.json evaluates:
      OsDriveProtectionOn        (Boolean) - OS drive ProtectionStatus is On
      OsDriveFullyEncrypted      (Boolean) - OS drive VolumeStatus is FullyEncrypted
      OsDriveTpmProtector        (Boolean) - OS drive has a TPM-based key protector
                                             (Tpm, TpmPin, TpmStartupKey or TpmPinStartupKey)
      OsDriveRecoveryPassword    (Boolean) - OS drive has a recovery password protector
      UnprotectedFixedDataDrives (Int64)   - number of fixed (non-removable) data drives with
                                             a drive letter whose protection is not On

    Intune requirements met by this script:
      - every setting named in rules.json is always present in the output, with the correct
        data type, even when a check fails (otherwise Intune reports error 65008 or 65010);
      - the only output is one line of compressed JSON, returned as the last line.

    If BitLocker information cannot be read, the script reports failing values (false, or
    9999 unprotected drives) so the device shows as non-compliant instead of producing an
    evaluation error.

    Read-only: makes no changes. Intune runs it as SYSTEM, which Get-BitLockerVolume requires.

.EXAMPLE
    .\discovery.ps1
    {"OsDriveProtectionOn":true,"OsDriveFullyEncrypted":true,"OsDriveTpmProtector":true,"OsDriveRecoveryPassword":true,"UnprotectedFixedDataDrives":0}
#>

[CmdletBinding()]
param ()

# Failing defaults: used whenever a value cannot be discovered
$hash = [ordered]@{
    OsDriveProtectionOn        = $false
    OsDriveFullyEncrypted      = $false
    OsDriveTpmProtector        = $false
    OsDriveRecoveryPassword    = $false
    UnprotectedFixedDataDrives = [int64]9999
}

try {
    $volumes = @(Get-BitLockerVolume -ErrorAction Stop)

    # OS drive: prefer VolumeType, fall back to the system drive letter
    $osVolume = $volumes | Where-Object { "$($_.VolumeType)" -eq 'OperatingSystem' } | Select-Object -First 1
    if (-not $osVolume) {
        $osVolume = $volumes | Where-Object { $_.MountPoint -eq $env:SystemDrive } | Select-Object -First 1
    }

    if ($osVolume) {
        $protectorTypes = @($osVolume.KeyProtector | ForEach-Object { "$($_.KeyProtectorType)" })

        $hash.OsDriveProtectionOn     = ("$($osVolume.ProtectionStatus)" -eq 'On')
        $hash.OsDriveFullyEncrypted   = ("$($osVolume.VolumeStatus)" -eq 'FullyEncrypted')
        $hash.OsDriveTpmProtector     = [bool]($protectorTypes | Where-Object { $_ -like 'Tpm*' })
        $hash.OsDriveRecoveryPassword = ($protectorTypes -contains 'RecoveryPassword')
    }

    # Fixed data drives with a drive letter (removable drives are excluded)
    $unprotected = 0
    foreach ($volume in $volumes | Where-Object { "$($_.VolumeType)" -ne 'OperatingSystem' -and $_.MountPoint -match '^[A-Za-z]:$' }) {
        $driveType = (Get-Volume -DriveLetter $volume.MountPoint.Substring(0, 1) -ErrorAction SilentlyContinue).DriveType
        if ("$driveType" -eq 'Fixed' -and "$($volume.ProtectionStatus)" -ne 'On') {
            $unprotected++
        }
    }
    $hash.UnprotectedFixedDataDrives = [int64]$unprotected
}
catch {
    # BitLocker module unavailable, or not running elevated: keep failing defaults
    Write-Verbose "Get-BitLockerVolume failed: $($_.Exception.Message)"
}

return $hash | ConvertTo-Json -Compress
