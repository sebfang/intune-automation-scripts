<#
.SYNOPSIS
    Template for an Intune Win32 app custom detection script.

.DESCRIPTION
    Copy this file, edit the CONFIGURATION section, and upload the copy as the app's custom
    detection script. It checks one of the following:
      File     - a file exists and its version is at least MinimumVersion
      Registry - an uninstall entry matches DisplayName and its DisplayVersion is at least
                 MinimumVersion (both the 64-bit and WOW6432Node locations are searched)

    How Intune reads the result:
      Detected      one line on STDOUT, exit 0
      Not detected  nothing on STDOUT,  exit 0   (missing, older, or version unreadable)
      Error         details on STDERR,  exit 1   (Intune treats this as not installed)

    IMPORTANT: do not add Write-Host, Write-Warning or Write-Verbose for troubleshooting.
    powershell.exe sends them to STDOUT, so a missing app could be reported as installed.
    Set $LogPath instead.

    The script only reads the device. It needs no administrator rights, because Intune runs
    it as SYSTEM or as the signed-in user, depending on the app's install behaviour.

.EXAMPLE
    .\Detect-ContosoApp.ps1
    Installed: Contoso App 2.5.0.0

    A configured copy of the template, run on a device where the app is installed.

.NOTES
    Run in 64-bit PowerShell: in Intune, set 'Run script as 32-bit process on 64-bit clients'
    to No. A 32-bit process cannot see 64-bit uninstall entries, so the script stops instead.
#>

[CmdletBinding()]
param ()

# ============================== CONFIGURATION - EDIT THIS SECTION ==============================

$AppName        = '<App name>'      # Shown in the detection message and the log
$DetectionType  = 'File'            # 'File' or 'Registry'
$MinimumVersion = '<1.0.0>'         # Oldest acceptable version, or '' to check presence only

# Used when $DetectionType is 'File'. Environment variables such as %ProgramFiles% are expanded.
$FilePath       = '%ProgramFiles%\<Vendor>\<App>\<app>.exe'
$VersionField   = 'FileVersion'     # 'FileVersion' or 'ProductVersion'

# Used when $DetectionType is 'Registry'. * and ? wildcards are allowed; keep the name specific.
$DisplayName    = '<Name shown in Installed apps>*'
$RegistryHive   = 'HKLM'            # 'HKLM' for apps installed for all users, 'HKCU' for one user

# Optional log file, for example '%ProgramData%\Win32Detection\App.log'. '' turns logging off.
$LogPath        = ''

# =================================== END OF CONFIGURATION ======================================

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-DetectionLog {
    # Writes to the log file only. A logging problem must never change the detection result.
    param ([string]$Message)
    if (-not $LogPath) { return }
    $path   = [Environment]::ExpandEnvironmentVariables($LogPath)
    $folder = Split-Path -Path $path -Parent
    if ($folder -and -not (Test-Path -LiteralPath $folder)) {
        New-Item -Path $folder -ItemType Directory -Force -ErrorAction SilentlyContinue | Out-Null
    }
    $line = '{0} {1}: {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $AppName, $Message
    Add-Content -LiteralPath $path -Value $line -ErrorAction SilentlyContinue
}

function ConvertTo-ComparableVersion {
    # Returns a four-part [version], or $null if the text does not start with a version number.
    # Padding matters: [version]'1.2' is lower than [version]'1.2.0'.
    param ([string]$Text)
    if ($Text -notmatch '^\s*v?(\d+(?:\s*[.,]\s*\d+){0,3})') { return $null }
    $parts = @($Matches[1] -split '\s*[.,]\s*')
    while ($parts.Count -lt 4) { $parts += '0' }
    $version = $null
    if ([version]::TryParse(($parts -join '.'), [ref]$version)) { return $version }
    return $null
}

function Test-MinimumVersion {
    # An empty MinimumVersion means that presence alone is enough
    param ($Version)
    return ($null -eq $minimum) -or ($null -ne $Version -and $Version -ge $minimum)
}

function Find-AppFile {
    # Returns the version text when the file meets the requirement, otherwise $null
    $path = [Environment]::ExpandEnvironmentVariables($FilePath)
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        Write-DetectionLog "Not detected. File not found: $path"
        return $null
    }

    # Prefer the numeric fields: the text can contain extra words, such as a build label
    $info    = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($path)
    $prefix  = $VersionField -replace 'Version$', ''
    $numbers = foreach ($part in 'Major', 'Minor', 'Build', 'Private') { $info."$prefix${part}Part" }
    $version = [version]($numbers -join '.')
    if ($version -eq [version]'0.0.0.0') { $version = ConvertTo-ComparableVersion $info.$VersionField }

    $shown = if ($version) { "$version" } else { '(version not readable)' }
    if (Test-MinimumVersion $version) { return $shown }
    Write-DetectionLog "Not detected. $VersionField $shown does not meet minimum $minimum`: $path"
    return $null
}

function Find-AppRegistryEntry {
    # Returns the highest version that meets the requirement, otherwise $null
    $roots = @(
        "${RegistryHive}:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"
        "${RegistryHive}:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall"
    )
    $best  = $null
    $found = $false
    $text  = $null

    foreach ($root in $roots) {
        if (-not (Test-Path -Path $root)) { continue }
        foreach ($key in Get-ChildItem -Path $root -ErrorAction SilentlyContinue) {
            # GetValue reads one value at a time, so a damaged value elsewhere does no harm
            $name = "$($key.GetValue('DisplayName'))"
            if (-not $name -or $name -notlike $DisplayName) { continue }

            $rawVersion = "$($key.GetValue('DisplayVersion'))"
            $version    = ConvertTo-ComparableVersion $rawVersion
            if (-not (Test-MinimumVersion $version)) {
                Write-DetectionLog "'$name' version '$rawVersion' does not meet minimum $minimum"
                continue
            }
            if (-not $found -or ($version -and (-not $best -or $version -gt $best))) {
                $found = $true
                $best  = $version
                $text  = if ($rawVersion) { $rawVersion.Trim() } else { '(no version recorded)' }
            }
        }
    }
    if (-not $found) { Write-DetectionLog "Not detected. No suitable entry for '$DisplayName' in $RegistryHive" }
    return $text
}

try {
    # 1. Check the configuration, so that a mistake is an error and not a silent 'not detected'
    if ($DetectionType -notin 'File', 'Registry') { throw "DetectionType must be 'File' or 'Registry'." }
    $target = if ($DetectionType -eq 'File') { $FilePath } else { $DisplayName }
    foreach ($value in $AppName, $MinimumVersion, $target) {
        if ($value -match '[<>]') { throw "The template is not configured. Replace the placeholder: $value" }
    }
    if (-not $AppName -or -not $target) { throw 'AppName and the file path or display name must not be empty.' }
    if ($DetectionType -eq 'File' -and $VersionField -notin 'FileVersion', 'ProductVersion') {
        throw "VersionField must be 'FileVersion' or 'ProductVersion'."
    }
    if ($DetectionType -eq 'Registry') {
        if ($RegistryHive -notin 'HKLM', 'HKCU') { throw "RegistryHive must be 'HKLM' or 'HKCU'." }
        if ($DisplayName -notmatch '[^*?\s]') { throw 'DisplayName must contain more than wildcards.' }
    }

    $minimum = $null
    if ($MinimumVersion) {
        $minimum = ConvertTo-ComparableVersion $MinimumVersion
        if (-not $minimum) { throw "MinimumVersion '$MinimumVersion' is not a valid version." }
    }
    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
        throw "Run this script in 64-bit PowerShell. In Intune, set 'Run script as 32-bit process on 64-bit clients' to No."
    }

    # 2. Look for the app
    $detected = if ($DetectionType -eq 'File') { Find-AppFile } else { Find-AppRegistryEntry }

    # 3. Report: this is the only line that may write to STDOUT
    if ($detected) {
        Write-DetectionLog "Detected version $detected"
        Write-Output "Installed: $AppName $detected"
    }
    exit 0
}
catch {
    Write-DetectionLog "ERROR: $($_.Exception.Message)"
    [Console]::Error.WriteLine("Detection error for ${AppName}: $($_.Exception.Message)")
    exit 1
}
