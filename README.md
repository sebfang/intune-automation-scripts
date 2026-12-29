# Intune Automation Scripts

[![PowerShell checks](https://github.com/sebfang/intune-automation-scripts/actions/workflows/ci.yml/badge.svg)](https://github.com/sebfang/intune-automation-scripts/actions/workflows/ci.yml) [![Licence: MIT](https://img.shields.io/badge/licence-MIT-blue.svg)](LICENSE)

PowerShell scripts for Microsoft Intune administration, Windows Autopilot and Windows endpoint troubleshooting.

> **Scope note:** These are personal learning and portfolio scripts, built for use in a test tenant and on test devices. They are not taken from any employer's environment, and the repository contains no customer data, tenant IDs, serial numbers or user names.

## Contents

Each folder has its own README with usage, examples and limitations.

| Folder | Script | What it does | Changes anything? |
|---|---|---|---|
| [`reporting/`](reporting/) | [`Get-IntuneStaleDevices.ps1`](reporting/Get-IntuneStaleDevices.ps1) | Lists devices that have stopped checking in (Microsoft Graph) | No |
| | [`Export-IntuneComplianceReport.ps1`](reporting/Export-IntuneComplianceReport.ps1) | Summarises compliance by operating system (Microsoft Graph) | No |
| [`troubleshooting/`](troubleshooting/) | [`Reset-IntuneEnrollmentGuid.ps1`](troubleshooting/Reset-IntuneEnrollmentGuid.ps1) | Finds and removes stale MDM enrolment entries | **Yes**, only with a filter and after a backup |
| | [`Invoke-TssIntuneDiagnostics.ps1`](troubleshooting/Invoke-TssIntuneDiagnostics.ps1) | Collects Intune, MDM and Autopilot logs with Microsoft's TSS | No (writes logs) |
| | [`Get-AutopilotHardwareHash.ps1`](troubleshooting/Get-AutopilotHardwareHash.ps1) | Exports the Autopilot hardware hash to an Intune-ready CSV | No (writes a CSV) |
| | [`Test-IntuneNetworkEndpoints.ps1`](troubleshooting/Test-IntuneNetworkEndpoints.ps1) | Tests DNS, TCP, UDP and TLS to key Intune endpoints | No |
| [`win32-apps/`](win32-apps/) | [`New-IntuneWin32Package.ps1`](win32-apps/New-IntuneWin32Package.ps1) | Packages an installer as `.intunewin` | Creates a package file |
| | [`Invoke-SystemContextTest.ps1`](win32-apps/Invoke-SystemContextTest.ps1) | Runs a script or command as `SYSTEM`, as Intune does | Runs what you specify |
| | [`Detect-Win32AppTemplate.ps1`](win32-apps/detection/Detect-Win32AppTemplate.ps1) | Template for a custom detection script | No |
| [`autopilot-branding/`](autopilot-branding/) | [`Invoke-AutopilotBranding.ps1`](autopilot-branding/Invoke-AutopilotBranding.ps1) | Applies time zone, app removal, Start menu and wallpaper settings during provisioning | **Yes**, the sections enabled in its JSON file |
| [`remediations/`](remediations/) | [`Detect-ImeServiceHealth.ps1`](remediations/Detect-ImeServiceHealth.ps1) | Checks the Intune Management Extension service | No |
| | [`Remediate-ImeServiceHealth.ps1`](remediations/Remediate-ImeServiceHealth.ps1) | Repairs that service's startup type and state | **Yes** |
| [`custom-compliance/`](custom-compliance/) | [`defender-antivirus-health/`](custom-compliance/defender-antivirus-health/) | Compliance policy for Microsoft Defender Antivirus | No |
| | [`bitlocker-encryption-health/`](custom-compliance/bitlocker-encryption-health/) | Compliance policy for BitLocker | No |
| [`migration/`](migration/) | [`Remove-ConfigMgrClient.ps1`](migration/Remove-ConfigMgrClient.ps1) | Detects and optionally removes the Configuration Manager client | Only with `-Uninstall` |

📘 **Reference:** [Microsoft Graph API quick reference for Intune & Autopilot](docs/Graph-API-Cheatsheet.md)

## Quick start

```powershell
git clone https://github.com/sebfang/intune-automation-scripts.git
cd intune-automation-scripts

# Read-only network check; no administrator rights needed
.\troubleshooting\Test-IntuneNetworkEndpoints.ps1

# Full help for any script
Get-Help .\win32-apps\New-IntuneWin32Package.ps1 -Full
```

Scripts that change a device support `-WhatIf`, so you can preview the result first.

## Quality checks

Every push to `main` and every pull request runs a [GitHub Actions workflow](.github/workflows/ci.yml):

- **PSScriptAnalyzer** with the repository's [settings](PSScriptAnalyzerSettings.psd1). Any error or warning fails the build. `PSAvoidUsingWriteHost` is excluded because these are interactive admin tools with coloured console output.
- **Pester** [static tests](tests/Repository.Tests.ps1). They read the scripts without running them, and check syntax, help, hardcoded GUIDs and secrets, `-WhatIf` support, Graph scopes, output formats and documentation links.

Run them locally:

```powershell
Install-Module PSScriptAnalyzer -Scope CurrentUser
Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser -Force -SkipPublisherCheck   # newer than the built-in Pester 3.4
Invoke-ScriptAnalyzer -Path . -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
Invoke-Pester -Path .\tests -Output Detailed
```

Static checks confirm structure and safety, not behaviour. Test each script in a test tenant and on test devices before using it elsewhere.

## Security and good practice

- Least-privilege, read-only Graph scope for reporting.
- No tenant IDs, credentials, serial numbers or user names in the code.
- The enrolment clean-up and ConfigMgr removal are opt-in, and the enrolment clean-up backs up each registry key first.
- Third-party tools (`IntuneWinAppUtil.exe`, `PsExec.exe`, TSS) are never redistributed; download them from Microsoft.
- Errors are caught and reported with a non-zero exit code, so scripts can be used in automation.
- `.gitignore` excludes generated CSV, `.reg` and `.log` files, `.exe` and `.intunewin` files, report folders, and the private Autopilot Branding configuration and images.

## Licence

[MIT](LICENSE)
