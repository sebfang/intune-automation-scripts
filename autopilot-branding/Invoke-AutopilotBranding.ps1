<#
.SYNOPSIS
    Applies time zone, app removal, Start menu and wallpaper settings during Windows Autopilot.

.DESCRIPTION
    Designed to run as SYSTEM from an Intune Win32 app while a device is being provisioned.
    Every setting comes from a JSON configuration file, and every section is optional:

      TimeZone      - sets the system time zone
      RemoveApps    - removes named Appx packages, both provisioned and installed
      StartMenu     - copies a Windows 11 start2.bin layout into the default user profile
      Wallpaper     - copies an image locally and sets it as the desktop background
      LockScreen    - copies an image locally and sets it as the lock screen

    The whole configuration is validated before anything is changed. If one section then
    fails, the remaining sections still run, and the script finishes with a non-zero exit code.

    When every section succeeds, the script writes a registry tag for Intune detection:
      HKLM:\SOFTWARE\AutopilotBranding   Version (String) = ConfigVersion from the JSON file
    An existing tag is cleared before any section is applied, so a run that fails part-way is
    not detected as installed.

    Log: %ProgramData%\AutopilotBranding\Logs\

    Exit codes:
      0 - success (also returned by -WhatIf, which changes nothing)
      1 - one or more sections failed
      2 - invalid configuration or unsupported PowerShell host; nothing was changed

.PARAMETER ConfigPath
    Path of the JSON configuration file. Default: config.json next to this script.
    Relative image and layout paths in the file are resolved from the file's own folder.

.EXAMPLE
    .\Invoke-AutopilotBranding.ps1 -ConfigPath .\config.example.json -WhatIf
    Validates the sample configuration and shows what would change.

.EXAMPLE
    .\Invoke-AutopilotBranding.ps1
    Applies config.json from the script folder.

.NOTES
    Must run in 64-bit PowerShell. In 32-bit PowerShell, registry writes are redirected and
    the detection rule would not find the tag. See README.md for the Intune install command.
#>

#Requires -RunAsAdministrator

[CmdletBinding(SupportsShouldProcess)]
param (
    [string]$ConfigPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Set here, not as a parameter default: Windows PowerShell 5.1 can leave $PSScriptRoot empty
# in the param block when a script is started with -File, as Intune does
if (-not $ConfigPath) { $ConfigPath = Join-Path -Path $PSScriptRoot -ChildPath 'config.json' }

$dataRoot  = Join-Path -Path $env:ProgramData -ChildPath 'AutopilotBranding'
$logFolder = Join-Path -Path $dataRoot -ChildPath 'Logs'
$tagKey    = 'HKLM:\SOFTWARE\AutopilotBranding'
$cspKey    = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP'

# Removing any of these can break app installation, sign-in or Windows Security
$protectedApps = @(
    'Microsoft.WindowsStore', 'Microsoft.StorePurchaseApp', 'Microsoft.DesktopAppInstaller',
    'Microsoft.CompanyPortal', 'Microsoft.SecHealthUI', 'Microsoft.AAD.BrokerPlugin',
    'Microsoft.Windows.ShellExperienceHost', 'Microsoft.Windows.StartMenuExperienceHost'
)

function Write-BrandingLog {
    # Console output is captured by the transcript
    param (
        [string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR', 'OK')]
        [string]$Level = 'INFO'
    )
    $colour = switch ($Level) { 'WARN' { 'Yellow' } 'ERROR' { 'Red' } 'OK' { 'Green' } default { 'Gray' } }
    Write-Host ('{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message) -ForegroundColor $colour
}

function Get-ConfigValue {
    # Returns $null when a property is missing, instead of failing under strict mode
    param ($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($property) { return $property.Value }
    return $null
}

function Test-SectionEnabled {
    param ($Config, [string]$Name)
    $section = Get-ConfigValue $Config $Name
    if ($null -eq $section) { return $false }
    $enabled = Get-ConfigValue $section 'Enabled'
    if ($enabled -isnot [bool]) { throw "$Name.Enabled must be true or false (without quotation marks)." }
    return $enabled
}

function Resolve-AssetPath {
    # Accepts local files only: SYSTEM has no user credentials for shares during provisioning
    param ([string]$Path, [string]$Setting, [string]$BaseFolder, [string[]]$Extension)
    if ([string]::IsNullOrWhiteSpace($Path)) { throw "$Setting is enabled but has no path." }
    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if ($expanded -match '^(\\\\|//|[A-Za-z][A-Za-z0-9+.-]+://)') {
        throw "$Setting must be a local file included in the package, not a URL or network path."
    }
    if (-not [System.IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path -Path $BaseFolder -ChildPath $expanded
    }
    if (-not (Test-Path -LiteralPath $expanded -PathType Leaf)) { throw "$Setting file not found: $expanded" }
    if ([System.IO.Path]::GetExtension($expanded) -notin $Extension) {
        throw "$Setting must be one of these file types: $($Extension -join ', ')"
    }
    return $expanded
}

function Read-BrandingConfig {
    # Reads and validates the whole file, and returns only the work to be done
    param ([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Configuration file not found: $Path" }
    $fullPath = (Resolve-Path -LiteralPath $Path).ProviderPath
    $folder   = Split-Path -Path $fullPath -Parent
    $config   = Get-Content -LiteralPath $fullPath -Raw -Encoding UTF8 | ConvertFrom-Json

    $knownNames = 'ConfigVersion', 'TimeZone', 'RemoveApps', 'StartMenu', 'Wallpaper', 'LockScreen'
    foreach ($name in $config.PSObject.Properties.Name) {
        if ($name -notin $knownNames) { throw "Unknown setting '$name'. Expected: $($knownNames -join ', ')" }
    }

    $plan = [ordered]@{ Version = Get-ConfigValue $config 'ConfigVersion' }
    if ($plan.Version -isnot [string] -or $plan.Version -notmatch '^\d+(\.\d+){1,3}$') {
        throw 'ConfigVersion must be a version in quotation marks, for example "1.0.0".'
    }

    if (Test-SectionEnabled $config 'TimeZone') {
        $id = "$(Get-ConfigValue $config.TimeZone 'Id')"
        try { $null = [System.TimeZoneInfo]::FindSystemTimeZoneById($id) }
        catch { throw "TimeZone.Id '$id' is not valid. Run 'Get-TimeZone -ListAvailable' to see the valid IDs." }
        $plan.TimeZone = $id
    }

    if (Test-SectionEnabled $config 'RemoveApps') {
        $names = @(Get-ConfigValue $config.RemoveApps 'Names' | Where-Object { $_ })
        if ($names.Count -eq 0) { throw 'RemoveApps is enabled but RemoveApps.Names is empty.' }
        foreach ($name in $names) {
            if ($name -notmatch '^[A-Za-z0-9.-]+$') { throw "RemoveApps: '$name' is not an exact package name. Wildcards are not allowed." }
            if ($name -in $protectedApps) { throw "RemoveApps: '$name' is protected because Windows or Intune depends on it." }
        }
        $plan.RemoveApps = $names
    }

    if (Test-SectionEnabled $config 'StartMenu') {
        $plan.StartMenu = Resolve-AssetPath (Get-ConfigValue $config.StartMenu 'LayoutPath') 'StartMenu.LayoutPath' $folder @('.bin')
    }
    foreach ($name in 'Wallpaper', 'LockScreen') {
        if (Test-SectionEnabled $config $name) {
            $plan[$name] = Resolve-AssetPath (Get-ConfigValue $config.$name 'ImagePath') "$name.ImagePath" $folder @('.jpg', '.jpeg', '.png')
        }
    }

    if ($plan.Count -eq 1) { throw 'No section is enabled, so there is nothing to apply.' }
    return $plan
}

function Set-BrandingRegistryValue {
    [CmdletBinding(SupportsShouldProcess)]
    param ([string]$Key, [string]$Name, $Value, [string]$Type = 'String')
    if ($PSCmdlet.ShouldProcess("$Key\$Name", "Set to '$Value'")) {
        if (-not (Test-Path -Path $Key)) { New-Item -Path $Key -Force -Confirm:$false | Out-Null }
        New-ItemProperty -Path $Key -Name $Name -Value $Value -PropertyType $Type -Force -Confirm:$false | Out-Null
    }
}

function Clear-BrandingTag {
    [CmdletBinding(SupportsShouldProcess)]
    param ()
    if ((Test-Path -Path $tagKey) -and $PSCmdlet.ShouldProcess($tagKey, 'Clear the detection tag from an earlier run')) {
        Remove-Item -Path $tagKey -Recurse -Force -Confirm:$false
    }
}

function Set-BrandingTimeZone {
    [CmdletBinding(SupportsShouldProcess)]
    param ([string]$Id)
    if ($PSCmdlet.ShouldProcess('System time zone', "Set to '$Id'")) {
        Set-TimeZone -Id $Id -Confirm:$false
        Write-BrandingLog "Time zone set to '$Id'." 'OK'
    }
}

function Remove-BrandingApp {
    # Provisioned copies go first, so that new user profiles do not receive the app again
    [CmdletBinding(SupportsShouldProcess)]
    param ([string[]]$Name)
    $failed      = @()
    $provisioned = @(Get-AppxProvisionedPackage -Online)

    foreach ($app in $Name) {
        try {
            $found = $false
            foreach ($package in @($provisioned | Where-Object { $_.DisplayName -eq $app })) {
                $found = $true
                if ($PSCmdlet.ShouldProcess($package.PackageName, 'Remove provisioned package')) {
                    Remove-AppxProvisionedPackage -Online -PackageName $package.PackageName -AllUsers | Out-Null
                    Write-BrandingLog "Removed provisioned package: $($package.PackageName)" 'OK'
                }
            }
            foreach ($package in @(Get-AppxPackage -AllUsers -Name $app)) {
                $found = $true
                if ($PSCmdlet.ShouldProcess($package.PackageFullName, 'Remove installed package for all users')) {
                    Remove-AppxPackage -Package $package.PackageFullName -AllUsers -Confirm:$false
                    Write-BrandingLog "Removed installed package: $($package.PackageFullName)" 'OK'
                }
            }
            if (-not $found) { Write-BrandingLog "Not present, nothing to remove: $app" }
        }
        catch {
            Write-BrandingLog "Could not remove ${app}: $($_.Exception.Message)" 'ERROR'
            $failed += $app
        }
    }
    if ($failed.Count -gt 0) { throw "$($failed.Count) app(s) could not be removed: $($failed -join ', ')" }
}

function Set-BrandingStartLayout {
    # Affects only profiles created after this point; existing profiles keep their layout
    [CmdletBinding(SupportsShouldProcess)]
    param ([string]$LayoutPath)
    $profileList    = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    $defaultProfile = [Environment]::ExpandEnvironmentVariables($profileList.Default)
    $target = Join-Path -Path $defaultProfile -ChildPath 'AppData\Local\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState'

    if ([Environment]::OSVersion.Version.Build -lt 22000) { throw 'A start2.bin layout requires Windows 11.' }
    if ($PSCmdlet.ShouldProcess($target, 'Copy Start menu layout as start2.bin')) {
        New-Item -Path $target -ItemType Directory -Force -Confirm:$false | Out-Null
        Copy-Item -LiteralPath $LayoutPath -Destination (Join-Path -Path $target -ChildPath 'start2.bin') -Force -Confirm:$false
        Write-BrandingLog 'Start menu layout copied to the default user profile.' 'OK'
    }
}

function Set-BrandingImage {
    # Copies the image locally, because the package's own folder is removed after installation
    [CmdletBinding(SupportsShouldProcess)]
    param (
        [ValidateSet('DesktopImage', 'LockScreenImage')]
        [string]$Kind,
        [string]$ImagePath
    )
    $folder      = Join-Path -Path $dataRoot -ChildPath 'Images'
    $destination = Join-Path -Path $folder -ChildPath ($Kind + [System.IO.Path]::GetExtension($ImagePath).ToLowerInvariant())

    if ($PSCmdlet.ShouldProcess($destination, "Copy image and set as $Kind")) {
        New-Item -Path $folder -ItemType Directory -Force -Confirm:$false | Out-Null
        Copy-Item -LiteralPath $ImagePath -Destination $destination -Force -Confirm:$false
        Set-BrandingRegistryValue -Key $cspKey -Name "${Kind}Path" -Value $destination -Confirm:$false
        Set-BrandingRegistryValue -Key $cspKey -Name "${Kind}Url" -Value $destination -Confirm:$false
        Set-BrandingRegistryValue -Key $cspKey -Name "${Kind}Status" -Value 1 -Type 'DWord' -Confirm:$false
        Write-BrandingLog "$Kind set to $destination" 'OK'
    }
}

$exitCode          = 0
$transcriptStarted = $false

try {
    # 1. Start the log (not for -WhatIf, which must leave the device untouched)
    if (-not $WhatIfPreference) {
        New-Item -Path $logFolder -ItemType Directory -Force -Confirm:$false | Out-Null
        $logFile = Join-Path -Path $logFolder -ChildPath ('AutopilotBranding_{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
        Start-Transcript -Path $logFile -Confirm:$false | Out-Null
        $transcriptStarted = $true
    }
    Write-BrandingLog "Autopilot branding started. Account: $([Environment]::UserName). Configuration: $ConfigPath"

    # 2. Validate everything before making any change
    try {
        if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
            throw 'This script needs 64-bit PowerShell. In Intune, start it with %SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe'
        }
        $plan = Read-BrandingConfig -Path $ConfigPath
        Write-BrandingLog "Configuration $($plan.Version) is valid."
    }
    catch {
        Write-BrandingLog "Nothing was changed. $($_.Exception.Message)" 'ERROR'
        $exitCode = 2
    }

    # 3. Apply each enabled section; one failure does not stop the others
    if ($exitCode -eq 0) {
        Clear-BrandingTag

        $steps = [ordered]@{
            TimeZone   = { Set-BrandingTimeZone -Id $plan.TimeZone }
            RemoveApps = { Remove-BrandingApp -Name $plan.RemoveApps }
            StartMenu  = { Set-BrandingStartLayout -LayoutPath $plan.StartMenu }
            Wallpaper  = { Set-BrandingImage -Kind 'DesktopImage' -ImagePath $plan.Wallpaper }
            LockScreen = { Set-BrandingImage -Kind 'LockScreenImage' -ImagePath $plan.LockScreen }
        }
        foreach ($name in $steps.Keys) {
            if (-not $plan.Contains($name)) {
                Write-BrandingLog "${name}: not enabled, skipped."
                continue
            }
            try { & $steps[$name] }
            catch {
                Write-BrandingLog "$name failed: $($_.Exception.Message)" 'ERROR'
                $exitCode = 1
            }
        }

        # 4. Write the detection tag only after complete success
        if ($exitCode -eq 0) {
            Set-BrandingRegistryValue -Key $tagKey -Name 'InstalledUtc' -Value ((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))
            Set-BrandingRegistryValue -Key $tagKey -Name 'Version' -Value $plan.Version
        }
    }
}
catch {
    Write-BrandingLog "Unexpected error: $($_.Exception.Message)" 'ERROR'
    $exitCode = 1
}
finally {
    $result = if ($WhatIfPreference) { 'Preview finished; no changes were made.' } else { 'Finished.' }
    Write-BrandingLog "$result Exit code: $exitCode" $(if ($exitCode -eq 0) { 'OK' } else { 'ERROR' })
    if ($transcriptStarted) { Stop-Transcript | Out-Null }
}

exit $exitCode
