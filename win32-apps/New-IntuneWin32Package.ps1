<#
.SYNOPSIS
    Packages an installer into an Intune Win32 app (.intunewin) using Microsoft's IntuneWinAppUtil.exe.

.DESCRIPTION
    A wrapper around the official Microsoft Win32 Content Prep Tool (IntuneWinAppUtil.exe).
    The tool itself is not included in this repository. Download it from:
        https://github.com/microsoft/Microsoft-Win32-Content-Prep-Tool

    The script:
      - checks that IntuneWinAppUtil.exe exists at -ToolPath and prints download steps if not;
      - validates the source folder, setup file, output folder and optional catalog folder;
      - refuses to overwrite an existing .intunewin file unless -Force is used;
      - runs the tool in quiet mode (-q), so it never waits for a prompt;
      - verifies the .intunewin file was created and reports its size.

    Works well with PSADT: set -SetupFile to Invoke-AppDeployToolkit.exe (PSADT v4) or
    Deploy-Application.exe (PSADT v3) and -SourceFolder to the toolkit folder.

.PARAMETER SourceFolder
    Folder containing the installer and all its files (for example, a PSADT toolkit folder).

.PARAMETER SetupFile
    Setup file name inside SourceFolder, e.g. 'setup.exe', 'app.msi' or 'Invoke-AppDeployToolkit.exe'.

.PARAMETER OutputFolder
    Folder for the generated .intunewin file. Created if it does not exist.

.PARAMETER CatalogFolder
    Optional catalog folder (passed as -a). Only needed for Windows 10 S mode apps.

.PARAMETER ToolPath
    Full path to IntuneWinAppUtil.exe. Default: C:\Tools\IntuneWinAppUtil\IntuneWinAppUtil.exe

.PARAMETER Force
    Overwrite an existing .intunewin file with the same name.

.EXAMPLE
    .\New-IntuneWin32Package.ps1 -SourceFolder C:\Packages\7-Zip -SetupFile 7z-x64.msi -OutputFolder C:\Packages\Output -WhatIf

.EXAMPLE
    .\New-IntuneWin32Package.ps1 -SourceFolder C:\Packages\PSADT-7Zip -SetupFile Invoke-AppDeployToolkit.exe `
        -OutputFolder C:\Packages\Output -ToolPath D:\Tools\IntuneWinAppUtil.exe -Force
#>

[CmdletBinding(SupportsShouldProcess)]
param (
    [Parameter(Mandatory)]
    [string]$SourceFolder,

    [Parameter(Mandatory)]
    [string]$SetupFile,

    [Parameter(Mandatory)]
    [string]$OutputFolder,

    [string]$CatalogFolder,

    [string]$ToolPath = 'C:\Tools\IntuneWinAppUtil\IntuneWinAppUtil.exe',

    [switch]$Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

try {
    # 1. Tool check
    if (-not (Test-Path -Path $ToolPath -PathType Leaf)) {
        Write-Host ''
        Write-Host "IntuneWinAppUtil.exe was not found at '$ToolPath'." -ForegroundColor Yellow
        Write-Host 'To install the official Microsoft Win32 Content Prep Tool:' -ForegroundColor Yellow
        Write-Host '  1. Go to https://github.com/microsoft/Microsoft-Win32-Content-Prep-Tool'
        Write-Host '  2. Download IntuneWinAppUtil.exe from the repository (or its latest release).'
        Write-Host "  3. Save it to $ToolPath, or pass its location with -ToolPath."
        Write-Host ''
        exit 1
    }

    # 2. Input validation
    if (-not (Test-Path -Path $SourceFolder -PathType Container)) {
        throw "Source folder not found: $SourceFolder"
    }
    $sourceFull = (Resolve-Path -Path $SourceFolder).Path
    $setupFull  = Join-Path -Path $sourceFull -ChildPath $SetupFile
    if (-not (Test-Path -Path $setupFull -PathType Leaf)) {
        throw "Setup file '$SetupFile' not found in $sourceFull. It must be inside the source folder."
    }
    if ($CatalogFolder -and -not (Test-Path -Path $CatalogFolder -PathType Container)) {
        throw "Catalog folder not found: $CatalogFolder"
    }

    $expectedName = [System.IO.Path]::GetFileNameWithoutExtension($SetupFile) + '.intunewin'
    $outputFull   = [System.IO.Path]::GetFullPath($OutputFolder)
    $expectedFile = Join-Path -Path $outputFull -ChildPath $expectedName

    if ((Test-Path -Path $expectedFile) -and -not $Force) {
        throw "Output file already exists: $expectedFile. Use -Force to overwrite it."
    }

    $sourceSizeMB = [math]::Round(((Get-ChildItem -Path $sourceFull -Recurse -File | Measure-Object -Property Length -Sum).Sum / 1MB), 2)

    Write-Host ''
    Write-Host '=== Intune Win32 packaging ===' -ForegroundColor Cyan
    Write-Host ("Source folder : {0} ({1} MB)" -f $sourceFull, $sourceSizeMB)
    Write-Host ("Setup file    : {0}" -f $SetupFile)
    Write-Host ("Output file   : {0}" -f $expectedFile)
    if ($CatalogFolder) { Write-Host ("Catalog folder: {0}" -f $CatalogFolder) }

    if (-not $PSCmdlet.ShouldProcess($expectedFile, "Create .intunewin package from $sourceFull")) {
        return
    }

    if (-not (Test-Path -Path $outputFull)) {
        New-Item -Path $outputFull -ItemType Directory -Force | Out-Null
    }

    # 3. Run IntuneWinAppUtil.exe (-q = quiet mode, never prompts)
    $toolArgs = @('-c', $sourceFull, '-s', $SetupFile, '-o', $outputFull)
    if ($CatalogFolder) { $toolArgs += @('-a', (Resolve-Path -Path $CatalogFolder).Path) }
    $toolArgs += '-q'

    Write-Host 'Running IntuneWinAppUtil.exe...' -ForegroundColor Cyan
    & $ToolPath @toolArgs | ForEach-Object { Write-Verbose $_ }
    $toolExitCode = $LASTEXITCODE

    # 4. Verify the output
    if (-not (Test-Path -Path $expectedFile -PathType Leaf)) {
        throw "IntuneWinAppUtil.exe finished (exit code $toolExitCode) but $expectedFile was not created. Re-run with -Verbose to see the tool output."
    }

    $package = Get-Item -Path $expectedFile
    Write-Host ''
    Write-Host '=== Package created ===' -ForegroundColor Green
    Write-Host ("File          : {0}" -f $package.FullName)
    Write-Host ("Size          : {0} MB" -f [math]::Round($package.Length / 1MB, 2))
    Write-Host ("Created       : {0:yyyy-MM-dd HH:mm:ss}" -f $package.LastWriteTime)
    Write-Host ("Tool exit code: {0}" -f $toolExitCode)
    Write-Host ''
    Write-Host 'Next: upload it in Intune (Apps > Windows > Add > Windows app (Win32)), set the install and' -ForegroundColor Gray
    Write-Host 'uninstall commands, return codes and a detection rule, then test on a pilot device.' -ForegroundColor Gray

    $package
}
catch {
    Write-Host "Packaging failed: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
