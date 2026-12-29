<#
.SYNOPSIS
    Inspects and, when filtered, removes stale MDM enrolment GUID entries from the local registry.

.DESCRIPTION
    Windows records each MDM enrolment under HKLM:\SOFTWARE\Microsoft\Enrollments\{GUID}.
    Orphaned entries left by a failed or incomplete unenrolment can block re-enrolment
    into Intune (for example, a "device is already enrolled" error).

    Behaviour:
      - With no filter, the script ONLY lists enrolment entries. Nothing is changed.
      - With -ProviderId and/or -Upn, it removes only the matching entries.
        When both are supplied, an entry must match both.
      - Before deleting anything, each key is exported to a .reg backup. If the backup
        fails, that key is not deleted.
      - Supports -WhatIf and -Confirm. ConfirmImpact is High, so you are prompted by default.

    This is a local remediation step for test and support scenarios. Removing the
    enrolment that a healthy device currently uses will break its Intune management.
    Always review the listing first and delete the device record in Intune/Entra ID where
    appropriate before re-enrolling.

.PARAMETER ProviderId
    Exact ProviderID to match (case-insensitive). Intune enrolments normally use 'MS DM Server'.

.PARAMETER Upn
    Exact user principal name recorded against the enrolment (case-insensitive).

.PARAMETER IncludeRelatedKeys
    Also back up and remove the GUID's related subkeys under Enrollments\Status,
    EnterpriseResourceManager\Tracked, PolicyManager and Provisioning\OMADM.

.PARAMETER BackupPath
    Folder for .reg backups and the log file.
    Default: $env:ProgramData\IntuneEnrollmentBackup\<yyyyMMdd-HHmmss>

.EXAMPLE
    .\Reset-IntuneEnrollmentGuid.ps1
    Lists all enrolment GUIDs with their ProviderID, UPN, type and state. Changes nothing.

.EXAMPLE
    .\Reset-IntuneEnrollmentGuid.ps1 -ProviderId 'MS DM Server' -WhatIf
    Shows which Intune enrolment entries would be removed, without removing them.

.EXAMPLE
    .\Reset-IntuneEnrollmentGuid.ps1 -ProviderId 'MS DM Server' -Upn 'user@contoso.com' -IncludeRelatedKeys
    Backs up and removes matching entries and their related keys, prompting for each.
#>

#Requires -RunAsAdministrator

[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param (
    [ValidateNotNullOrEmpty()]
    [string]$ProviderId,

    [ValidateNotNullOrEmpty()]
    [string]$Upn,

    [switch]$IncludeRelatedKeys,

    [string]$BackupPath = (Join-Path -Path $env:ProgramData -ChildPath ("IntuneEnrollmentBackup\{0}" -f (Get-Date -Format 'yyyyMMdd-HHmmss')))
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$enrollmentRoot = 'HKLM:\SOFTWARE\Microsoft\Enrollments'
$guidPattern    = '^\{?[0-9A-Fa-f]{8}-([0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}\}?$'
$logFile        = $null

# Parent keys that can hold a subkey named after the enrolment GUID
$relatedParents = @(
    'HKLM:\SOFTWARE\Microsoft\Enrollments\Status',
    'HKLM:\SOFTWARE\Microsoft\EnterpriseResourceManager\Tracked',
    'HKLM:\SOFTWARE\Microsoft\PolicyManager\AdmxInstalled',
    'HKLM:\SOFTWARE\Microsoft\PolicyManager\Providers',
    'HKLM:\SOFTWARE\Microsoft\Provisioning\OMADM\Accounts',
    'HKLM:\SOFTWARE\Microsoft\Provisioning\OMADM\Logger',
    'HKLM:\SOFTWARE\Microsoft\Provisioning\OMADM\Sessions'
)

function Write-EnrollmentLog {
    param (
        [string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR', 'OK')]
        [string]$Level = 'INFO'
    )
    $line   = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    $colour = switch ($Level) { 'WARN' { 'Yellow' } 'ERROR' { 'Red' } 'OK' { 'Green' } default { 'Gray' } }
    Write-Host $line -ForegroundColor $colour
    if ($logFile) { Add-Content -Path $logFile -Value $line }
}

function Get-PropValue {
    param ($Object, [string]$Name)
    $prop = $Object.PSObject.Properties[$Name]
    if ($prop) { return $prop.Value } else { return $null }
}

function Export-RegistryKey {
    # Returns $true only if reg.exe exported the key successfully
    param ([string]$PsPath, [string]$Destination)
    $nativePath = $PsPath -replace '^HKLM:\\', 'HKLM\'
    $null = & reg.exe export $nativePath $Destination /y 2>&1
    return ($LASTEXITCODE -eq 0 -and (Test-Path -Path $Destination))
}

try {
    if (-not (Test-Path -Path $enrollmentRoot)) {
        Write-EnrollmentLog "Enrolment root not found: $enrollmentRoot. Nothing to do." 'WARN'
        return
    }

    # 1. Inventory every GUID-named enrolment
    $entries = foreach ($key in Get-ChildItem -Path $enrollmentRoot) {
        if ($key.PSChildName -notmatch $guidPattern) { continue }
        $props = Get-ItemProperty -Path $key.PSPath
        [PSCustomObject]@{
            Guid            = $key.PSChildName
            ProviderID      = Get-PropValue $props 'ProviderID'
            UPN             = Get-PropValue $props 'UPN'
            EnrollmentType  = Get-PropValue $props 'EnrollmentType'
            EnrollmentState = Get-PropValue $props 'EnrollmentState'
            Path            = Join-Path -Path $enrollmentRoot -ChildPath $key.PSChildName
        }
    }
    $entries = @($entries)

    Write-Host ''
    Write-Host '=== MDM enrolment entries on this device ===' -ForegroundColor Cyan
    if ($entries.Count -eq 0) {
        Write-Host 'No GUID enrolment entries found.'
        return
    }
    $entries | Format-Table -Property Guid, ProviderID, UPN, EnrollmentType, EnrollmentState -AutoSize

    # 2. Inspection mode: no filter means no changes
    if (-not $PSBoundParameters.ContainsKey('ProviderId') -and -not $PSBoundParameters.ContainsKey('Upn')) {
        Write-Host 'Inspection only. To remove entries, re-run with -ProviderId and/or -Upn (try -WhatIf first).' -ForegroundColor Yellow
        return
    }

    # 3. Apply filters (AND when both supplied)
    $targets = @($entries | Where-Object {
        (-not $ProviderId -or ($_.ProviderID -and $_.ProviderID -ieq $ProviderId)) -and
        (-not $Upn        -or ($_.UPN        -and $_.UPN        -ieq $Upn))
    })

    if ($targets.Count -eq 0) {
        Write-Host 'No enrolment entries match the supplied filter. Nothing was changed.' -ForegroundColor Yellow
        return
    }

    Write-Host ("{0} matching entr{1} selected." -f $targets.Count, $(if ($targets.Count -eq 1) { 'y' } else { 'ies' })) -ForegroundColor Cyan

    $removed = 0
    $skipped = 0

    foreach ($target in $targets) {
        $keysForGuid = @($target.Path)
        if ($IncludeRelatedKeys) {
            foreach ($parent in $relatedParents) {
                $candidate = Join-Path -Path $parent -ChildPath $target.Guid
                if (Test-Path -Path $candidate) { $keysForGuid += $candidate }
            }
        }

        $description = "Enrolment {0} (ProviderID: {1}; UPN: {2}) - {3} key(s)" -f $target.Guid, $target.ProviderID, $target.UPN, $keysForGuid.Count

        if (-not $PSCmdlet.ShouldProcess($description, 'Back up and remove registry keys')) {
            continue
        }

        # Create the backup folder and log only when we are really making changes
        if (-not (Test-Path -Path $BackupPath)) {
            New-Item -Path $BackupPath -ItemType Directory -Force | Out-Null
        }
        if (-not $logFile) {
            $logFile = Join-Path -Path $BackupPath -ChildPath 'Reset-IntuneEnrollmentGuid.log'
            Write-EnrollmentLog "Backup and log folder: $BackupPath"
        }

        foreach ($keyPath in $keysForGuid) {
            try {
                $safeName   = ($keyPath -replace '^HKLM:\\SOFTWARE\\Microsoft\\', '' -replace '[\\{}]', '_').Trim('_')
                $backupFile = Join-Path -Path $BackupPath -ChildPath "$safeName.reg"

                if (-not (Export-RegistryKey -PsPath $keyPath -Destination $backupFile)) {
                    Write-EnrollmentLog "Backup FAILED for $keyPath - key NOT removed." 'ERROR'
                    $skipped++
                    continue
                }
                Write-EnrollmentLog "Backed up $keyPath -> $backupFile"

                Remove-Item -Path $keyPath -Recurse -Force
                Write-EnrollmentLog "Removed $keyPath" 'OK'
                $removed++
            }
            catch {
                Write-EnrollmentLog "Failed to process $keyPath : $($_.Exception.Message)" 'ERROR'
                $skipped++
            }
        }
    }

    Write-Host ''
    Write-Host '=== Summary ===' -ForegroundColor Cyan
    Write-Host ("Keys removed : {0}" -f $removed)
    Write-Host ("Keys skipped : {0}" -f $skipped)
    if ($logFile) {
        Write-Host ("Backups/log  : {0}" -f $BackupPath)
        Write-Host 'To restore a key: reg.exe import "<backup file>.reg"' -ForegroundColor Gray
    }
}
catch {
    Write-EnrollmentLog "Script failed: $($_.Exception.Message)" 'ERROR'
    exit 1
}
