# Intune Automation Scripts

[![PowerShell checks](https://github.com/sebfang/intune-automation-scripts/actions/workflows/ci.yml/badge.svg)](https://github.com/sebfang/intune-automation-scripts/actions/workflows/ci.yml) [![Licence: MIT](https://img.shields.io/badge/licence-MIT-blue.svg)](LICENSE)

PowerShell scripts for Microsoft Intune administration and Windows endpoint troubleshooting, in seven groups:

1. **Cloud Reporting (Microsoft Graph):** read-only tenant reports for device hygiene and compliance evidence.
2. **Endpoint Troubleshooting & Autopilot (Local):** scripts run on a Windows device to diagnose enrolment problems and prepare Autopilot registration.
3. **Win32 Packaging & SYSTEM Context Testing:** helpers for packaging Win32 apps, detecting them (template in [`win32-detection/`](win32-detection/)) and reproducing the Intune Management Extension's `SYSTEM` context.
4. **Intune Remediations:** a detection and remediation script pair in [`remediations/`](remediations/).
5. **ConfigMgr to Intune Migration:** a helper to detect and, optionally, remove the Configuration Manager client.
6. **Custom Compliance:** Intune custom compliance policies (discovery script and rules file) in [`custom-compliance/`](custom-compliance/).
7. **Autopilot Branding:** time zone, app removal, Start menu and wallpaper settings applied during provisioning, in [`autopilot-branding/`](autopilot-branding/).

> **Scope note:** These are personal learning and portfolio scripts, built for use in a test tenant and on test devices. They are not taken from any employer's environment, and the repository contains no customer data, tenant IDs, serial numbers or user names.

---

## Contents

| Section | Script | Runs against | Changes anything? |
|---|---|---|---|
| Cloud Reporting | `Get-IntuneStaleDevices.ps1` | Microsoft Graph | No (read-only) |
| Cloud Reporting | `Export-IntuneComplianceReport.ps1` | Microsoft Graph | No (read-only) |
| Endpoint & Autopilot | `Reset-IntuneEnrollmentGuid.ps1` | Local registry | **Yes**, only with a filter and after a backup (`-WhatIf` supported) |
| Endpoint & Autopilot | `Invoke-TssIntuneDiagnostics.ps1` | Local device | No (collects logs) |
| Endpoint & Autopilot | `Get-AutopilotHardwareHash.ps1` | Local device | No (writes a CSV) |
| Endpoint & Autopilot | `Test-IntuneNetworkEndpoints.ps1` | Local device → Microsoft endpoints | No (read-only network tests) |
| Packaging & SYSTEM | `New-IntuneWin32Package.ps1` | Local files | Creates a `.intunewin` file (`-WhatIf` supported) |
| Packaging & SYSTEM | `Invoke-SystemContextTest.ps1` | Local device as `SYSTEM` | Runs what you specify as `SYSTEM` (`-WhatIf` supported) |
| Packaging & SYSTEM | `win32-detection/Detect-Win32AppTemplate.ps1` | Intune Win32 app detection | No (read-only; optional log file) |
| Remediations | `remediations/Detect-ImeServiceHealth.ps1` | Intune Remediations | No (detection only) |
| Remediations | `remediations/Remediate-ImeServiceHealth.ps1` | Intune Remediations | Yes: sets the IME service to Automatic and starts it |
| Migration | `Remove-ConfigMgrClient.ps1` | Local device | Only with `-Uninstall` (`-WhatIf` supported) |
| Custom Compliance | `custom-compliance/defender-antivirus-health/` | Intune compliance policy | No (discovery is read-only) |
| Custom Compliance | `custom-compliance/bitlocker-encryption-health/` | Intune compliance policy | No (discovery is read-only) |
| Autopilot Branding | `autopilot-branding/Invoke-AutopilotBranding.ps1` | Local device as `SYSTEM` | **Yes**: applies the sections enabled in its JSON file (`-WhatIf` supported) |

📘 **Reference:** [Microsoft Graph API quick reference for Intune & Autopilot](docs/Graph-API-Cheatsheet.md): common endpoints, least-privilege scopes, filtering, pagination and throttling.

---

## 1. Cloud Reporting (Microsoft Graph)

### The problem these scripts address

- **Which devices have stopped checking in?** Stale devices distort compliance figures, keep licences assigned and may be lost or no longer receiving policy and security updates.
- **What is our compliance position right now?** Security and audit teams often need a dated, repeatable summary by platform rather than a screenshot of the admin centre.

| Script | Purpose |
|---|---|
| `Get-IntuneStaleDevices.ps1` | Lists managed devices that have not synchronised within a configurable number of days (default: 30), or have never synchronised. Uses a server-side `$filter` on `lastSyncDateTime`, falling back to local filtering if the filter is rejected. |
| `Export-IntuneComplianceReport.ps1` | Summarises compliance state (Compliant / Noncompliant / In grace period / Other) by operating system, with an optional per-device detail file. |

### Prerequisites

- Windows PowerShell 5.1 or PowerShell 7.x
- Microsoft Graph PowerShell SDK modules:

```powershell
Install-Module Microsoft.Graph.Authentication -Scope CurrentUser
Install-Module Microsoft.Graph.DeviceManagement -Scope CurrentUser
```

- An account with permission to read Intune managed devices (for example, the **Intune Read Only Operator** role).

### Permissions (least privilege)

| Permission | Type | Why it is needed |
|---|---|---|
| `DeviceManagementManagedDevices.Read.All` | Delegated (interactive) or Application (unattended) | Read managed device properties such as last sync time, OS and compliance state. |

No write permissions are requested. The tenant is supplied at run time with `-TenantId`, or chosen at the sign-in prompt. For unattended use, authenticate with a certificate or managed identity, never a client secret stored in a script.

### Usage

```powershell
# Devices with no sync for 30+ days
.\Get-IntuneStaleDevices.ps1

# 60-day threshold, chosen tenant, anonymised output
.\Get-IntuneStaleDevices.ps1 -DaysInactive 60 -TenantId "contoso.onmicrosoft.com" `
    -OutputPath .\reports\stale-60d.csv -Anonymise

# Compliance summary plus anonymised per-device detail
.\Export-IntuneComplianceReport.ps1 -OutputFolder .\reports -IncludeDeviceDetail -Anonymise
```

If you are already connected with `Connect-MgGraph` and the required scope, the scripts reuse that session. Otherwise they connect, run and disconnect.

### Output fields

**`IntuneStaleDevices_<timestamp>.csv`**

| Field | Description |
|---|---|
| `DeviceId` | Intune managed device ID (hashed with `-Anonymise`). |
| `DeviceName` | Device name (hashed with `-Anonymise`). |
| `UserPrincipalName` | Primary user (hashed with `-Anonymise`). |
| `SerialNumber` | Hardware serial number (hashed with `-Anonymise`). |
| `OperatingSystem` / `OSVersion` | Platform and version. |
| `ComplianceState` | Last reported compliance state. |
| `ManagementAgent` | Management channel, e.g. `mdm`. |
| `LastSyncDateTimeUtc` | Last check-in (ISO 8601, UTC), or `Never`. |
| `DaysSinceLastSync` | Whole days since last check-in. |
| `EnrolledDateTimeUtc` | Enrolment date (ISO 8601, UTC). |

**`IntuneComplianceSummary_<timestamp>.csv`**

| Field | Description |
|---|---|
| `ReportGeneratedUtc` | When the report was produced (UTC), useful as audit evidence. |
| `OperatingSystem` | Platform, or `All devices` for the total row. |
| `TotalDevices` | Managed devices on that platform. |
| `Compliant` / `Noncompliant` / `InGracePeriod` | Devices in each state. |
| `Other` | `unknown`, `error`, `conflict` or `configManager`. |
| `CompliantPercent` | Compliant devices as a percentage of the total. |

`-Anonymise` replaces identifying values with the first 12 characters of a SHA-256 hash. The same input always produces the same hash, so rows can be correlated without revealing names. Strictly, this is **pseudonymisation**: treat the output as internal data.

---

## 2. Endpoint Troubleshooting & Autopilot (Local)

These scripts run **on the Windows device**. They do not connect to Microsoft Graph and need no cloud permissions. All except `Test-IntuneNetworkEndpoints.ps1` require an elevated console (`#Requires -RunAsAdministrator`).

| Script | Problem it addresses |
|---|---|
| `Reset-IntuneEnrollmentGuid.ps1` | A device cannot re-enrol because an orphaned MDM enrolment entry is left in the registry. |
| `Invoke-TssIntuneDiagnostics.ps1` | Collecting a complete, consistent set of Intune, MDM and Autopilot logs takes time and is often done inconsistently. |
| `Get-AutopilotHardwareHash.ps1` | An existing device needs to be registered in Windows Autopilot manually, using a correctly formatted CSV. |
| `Test-IntuneNetworkEndpoints.ps1` | Enrolment, sync or Autopilot fails and you need a quick answer to "is the network blocking Intune?" |

### `Reset-IntuneEnrollmentGuid.ps1`

Inspects `HKLM:\SOFTWARE\Microsoft\Enrollments\{GUID}` entries and, only when filtered, removes stale ones.

Safety design:

- **Inspection by default:** with no filter, it only lists each GUID with its `ProviderID`, `UPN`, `EnrollmentType` and `EnrollmentState`.
- **Filtered removal:** removes only entries matching `-ProviderId` and/or `-Upn` (both must match if both are given). It never deletes every GUID.
- **Backup first:** each key is exported with `reg.exe export` to a `.reg` file before deletion. If the backup fails, that key is not deleted.
- **`-WhatIf` and `-Confirm`:** `ConfirmImpact` is `High`, so you are prompted for each entry by default.
- **Optional related keys:** `-IncludeRelatedKeys` also handles the GUID's subkeys under `Enrollments\Status`, `EnterpriseResourceManager\Tracked`, `PolicyManager` and `Provisioning\OMADM`.
- It does **not** remove enrolment certificates or `EnterpriseMgmt` scheduled tasks; review those separately if required.

```powershell
# 1. List entries (no changes)
.\Reset-IntuneEnrollmentGuid.ps1

# 2. Preview what would be removed
.\Reset-IntuneEnrollmentGuid.ps1 -ProviderId 'MS DM Server' -WhatIf

# 3. Back up and remove matching entries and related keys
.\Reset-IntuneEnrollmentGuid.ps1 -ProviderId 'MS DM Server' -Upn '<user UPN>' -IncludeRelatedKeys
```

Backups and a log are written to `%ProgramData%\IntuneEnrollmentBackup\<timestamp>\`. To restore a key: `reg.exe import "<backup file>.reg"`.

> ⚠️ Removing the enrolment a healthy device is currently using breaks its Intune management. Use this only for stale or orphaned entries, and remove the old device record from Intune and Microsoft Entra ID where appropriate before re-enrolling.

### `Invoke-TssIntuneDiagnostics.ps1`

Wraps Microsoft's official [TroubleShootingScript toolset (TSS)](https://learn.microsoft.com/troubleshoot/windows-client/windows-tss/introduction-to-troubleshootingscript-toolset-tss) and the built-in `MdmDiagnosticsTool.exe`.

**Setup:** download `TSS.zip` from **https://aka.ms/getTSS** and extract it to `C:\TSS` (or pass `-TssPath`). If `TSS.ps1` is missing, the script prints these instructions instead of failing silently, and still collects the built-in MDM diagnostics.

| `-Scenario` | TSS | MDM Diagnostics Tool areas | Extra |
|---|---|---|---|
| `Autopilot` | `-CollectLog DND_SetupReport` | `DeviceEnrollment;DeviceProvisioning;Autopilot` | — |
| `MDM` | `-CollectLog DND_SetupReport` | `DeviceEnrollment;DeviceProvisioning` | — |
| `IntuneSync` | `-CollectLog DND_SetupReport` | `DeviceEnrollment` | Copies Intune Management Extension logs |

Microsoft's TSS documentation does not list a dedicated Intune scenario, so the presets use the documented `-CollectLog DND_SetupReport` and get their Intune-specific detail from `MdmDiagnosticsTool.exe`. To see what your TSS version supports, run `-ListScenarios`; if Microsoft Support asks for a specific TSS command, pass it with `-TssArguments` (for example `-TssArguments '-CollectLog','DND_SetupReport','-Mini'`). The wrapper converts these into named parameters before calling `TSS.ps1`.

The wrapper follows the [TSS prerequisites and troubleshooting guidance](https://learn.microsoft.com/troubleshoot/windows-client/windows-tss/introduction-to-troubleshootingscript-toolset-tss):

| Guidance | How the script applies it |
|---|---|
| Run elevated, not in the PowerShell ISE | `#Requires -RunAsAdministrator`; stops with a clear message if run in the ISE. |
| Accept the EULA | TSS's own `-AcceptEula` switch, so no interactive prompt. |
| Execution policy `RemoteSigned` at process level | `Set-ExecutionPolicy -Scope Process RemoteSigned -Force`; the machine policy is not changed. |
| Scripts blocked by Group Policy or constrained language mode | Detected and reported. The script **never** changes Group Policy settings; ask your administrator for an exemption. |
| Security warning for downloaded scripts | Optional `-UnblockTss` runs `Unblock-File` on the TSS folder. Use only for a package you downloaded yourself from https://aka.ms/getTSS. |
| Clean-up after an unexpected error | Runs `.\TSS.ps1 -Stop -noBasiclog -noXray` automatically. |
| TSS does not update itself | Optional `-UpdateTss` runs `.\TSS.ps1 -Update` first. |
| Remote execution (PsExec, PowerShell remoting) | Optional `-RemoteRun` passes TSS's `-RemoteRun` switch. |
| Default output in `C:\MS_DATA` | Output goes to a timestamped folder under `C:\MS_DATA\IntuneDiagnostics` via `-LogFolderPath`. |

```powershell
.\Invoke-TssIntuneDiagnostics.ps1 -Scenario Autopilot
.\Invoke-TssIntuneDiagnostics.ps1 -Scenario IntuneSync -TssPath D:\Tools\TSS -OutputRoot D:\Logs -UpdateTss
.\Invoke-TssIntuneDiagnostics.ps1 -Scenario MDM -SkipTss   # built-in tools only
.\Invoke-TssIntuneDiagnostics.ps1 -ListScenarios           # scenario traces your TSS version supports
```

TSS is licensed by Microsoft for internal troubleshooting use, so this repository does **not** include or redistribute it. Download it directly from Microsoft.

Output: `C:\MS_DATA\IntuneDiagnostics\<Scenario>_<ComputerName>_<timestamp>\` with `TSS\`, `MDMDiag\` and (for `IntuneSync`) `IME\` subfolders.

> 🔒 **Review and anonymise logs before sharing.** They can contain device names, user names, email addresses, IP addresses, tenant IDs and certificate details. Share them only through an approved channel, such as a Microsoft support secure workspace.

### `Get-AutopilotHardwareHash.ps1`

Reads `DeviceHardwareData` from `MDM_DevDetail_Ext01` (namespace `root/cimv2/mdm/dmmap`), plus the BIOS serial number and Windows Product ID, and writes an Intune-ready CSV.

```powershell
.\Get-AutopilotHardwareHash.ps1
.\Get-AutopilotHardwareHash.ps1 -OutputPath D:\AutopilotHWID.csv -GroupTag 'Finance-Laptops'
.\Get-AutopilotHardwareHash.ps1 -OutputPath \\server\share\batch01.csv -GroupTag 'Kiosk' -Append
```

| CSV column | Source |
|---|---|
| `Device Serial Number` | `Win32_BIOS.SerialNumber` |
| `Windows Product ID` | `Win32_OperatingSystem.SerialNumber` (optional; left blank if unavailable) |
| `Hardware Hash` | `MDM_DevDetail_Ext01.DeviceHardwareData` |
| `Group Tag` | Only with `-GroupTag`; used by dynamic Autopilot device groups |

The file is written as UTF-8 without a byte-order mark or quotation marks, to avoid common import errors. `-Append` adds devices to one file and skips duplicate serial numbers. Import the CSV in the Intune admin centre under **Windows Autopilot > Devices > Import**, then delete it, because it identifies the hardware.

### `Test-IntuneNetworkEndpoints.ps1`

A lightweight, read-only connectivity check based on Microsoft's [Network endpoints for Microsoft Intune](https://learn.microsoft.com/intune/fundamentals/endpoints). It does not need administrator rights and changes no system, proxy or firewall settings.

| Check | What it does |
|---|---|
| DNS | Resolves each hostname. |
| TCP | Opens an outbound connection on each documented port (443, and 80 where listed). |
| UDP 123 | Sends one SNTP request to `time.windows.com` (Autopilot time sync) and waits for a reply. |
| TLS | For endpoints where SSL inspection is unsupported, completes a TLS handshake and reports the certificate issuer. An unexpected issuer is marked **Review** (possible SSL inspection). |
| Proxy | Displays `netsh winhttp show proxy`. |

Endpoints tested (the reference column in the output gives the row ID from Microsoft's article):

| Category | Endpoints |
|---|---|
| Intune core | `manage.microsoft.com`, `EnterpriseEnrollment.manage.microsoft.com`, `graph.microsoft.com`, `go.microsoft.com` |
| Entra ID | `login.microsoftonline.com`, `device.login.microsoftonline.com`, `login.live.com` |
| Device registration | `enterpriseregistration.windows.net`, `certauth.enterpriseregistration.windows.net` |
| WNS | `sin.notify.windows.com`, `sinwns1011421.wns.windows.com` |
| Delivery Optimisation | `dl.delivery.mp.microsoft.com`, `tsfe.trafficshaping.dsp.mp.microsoft.com` |
| Autopilot | `time.windows.com` (UDP 123), `adl.windows.com`, `clientconfig.passport.net`, TPM vendor endpoints (`ekop.intel.com`, `ekcert.spserv.microsoft.com`, `ftpm.amd.com`) |
| `-Region` only | IME endpoints for scripts and Win32 apps (`imeswda/b/c-afd-primary/secondary/hotfix.manage.microsoft.com`) and the region's Microsoft Azure Attestation (MAA) endpoints |

Find your region in the Intune admin centre under **Tenant administration > Tenant details > Tenant location**.

```powershell
.\Test-IntuneNetworkEndpoints.ps1
.\Test-IntuneNetworkEndpoints.ps1 -Region Europe -ExportCsv .\IntuneNetworkTest.csv
```

Results are **Pass**, **Fail**, **Review** or **Skipped** (when DNS fails). The script exits with code `2` if any test fails, so it can be used in automation.

> ⚠️ **SSL inspection:** Microsoft does not support SSL traffic inspection for `*.manage.microsoft.com`, `*.dm.microsoft.com`, or the Microsoft Azure Attestation (MAA) and Device Health Attestation (DHA) endpoints. Inspection there can break enrolment, check-in and compliance (for example, Windows 11 devices with device health compliance settings can become non-compliant).

**Limitations:** wildcard entries such as `*.manage.microsoft.com` cannot be tested directly; TCP tests connect directly, so they can fail on networks where all traffic must use a proxy; and results in a user session can differ from SYSTEM context, which enrolment and the Intune Management Extension use.

#### When to use Microsoft's official tools instead

| Tool | Use it when |
|---|---|
| [`Test-IntuneAFDConnectivity.ps1`](https://learn.microsoft.com/intune/fundamentals/endpoints#azure-front-door-connectivity-diagnostics-tool) (Microsoft) | You need to validate connectivity to the **Azure Front Door IP ranges** that Intune uses, for example when the firewall is IP-based. It also supports government clouds. |
| [`TestDeviceRegConnectivity`](https://learn.microsoft.com/samples/azure-samples/testdeviceregconnectivity/testdeviceregconnectivity/) (Microsoft sample) | **Microsoft Entra hybrid join** or device registration is failing and you need to test `login.microsoftonline.com`, `device.login.microsoftonline.com` and `enterpriseregistration.windows.net` in **SYSTEM context**, without PsExec. |
| This script | You want a quick, broad first check across Intune, Entra ID, WNS, Delivery Optimisation, Autopilot and your region's IME/MAA endpoints, with proxy and SSL inspection hints, in one table. |

---

## 3. Win32 Packaging & SYSTEM Context Testing

Neither third-party tool is included in this repository. Each script checks for the tool and prints the official download location if it is missing. `.gitignore` excludes `*.exe` and `*.intunewin`.

### `New-IntuneWin32Package.ps1`

A wrapper around Microsoft's [Win32 Content Prep Tool](https://github.com/microsoft/Microsoft-Win32-Content-Prep-Tool) (`IntuneWinAppUtil.exe`).

- Validates `-SourceFolder`, `-SetupFile` (which must be inside the source folder), `-OutputFolder` and optional `-CatalogFolder`.
- Runs the tool in quiet mode (`-q`) and will not overwrite an existing package unless `-Force` is used.
- Confirms the `.intunewin` file was created and reports its size.
- Supports `-WhatIf` and `-Confirm`. The default tool path is `C:\Tools\IntuneWinAppUtil\IntuneWinAppUtil.exe`; change it with `-ToolPath`.

```powershell
.\New-IntuneWin32Package.ps1 -SourceFolder C:\Packages\7-Zip -SetupFile 7z-x64.msi -OutputFolder C:\Packages\Output -WhatIf
.\New-IntuneWin32Package.ps1 -SourceFolder C:\Packages\PSADT-7Zip -SetupFile Invoke-AppDeployToolkit.exe -OutputFolder C:\Packages\Output
```

**Using it with PSADT:** point `-SourceFolder` at the PSApp Deployment Toolkit folder and set `-SetupFile` to `Invoke-AppDeployToolkit.exe` (v4) or `Deploy-Application.exe` (v3). In Intune, a typical install command is `Invoke-AppDeployToolkit.exe -DeploymentType Install -DeployMode Silent`.

**Intune return codes to configure:**

| Code | Meaning | Intune behaviour |
|---|---|---|
| `0` | Success | Installed; the detection rule then confirms it. |
| `3010` | Soft reboot required | Success; reboot handled by the app's restart setting. |
| `1618` | Another installation is in progress | **Retry**: Intune tries again later. |

Always use a proper detection rule rather than relying on the exit code alone. To troubleshoot on the device, check `C:\ProgramData\Microsoft\IntuneManagementExtension\Logs\IntuneManagementExtension.log`; on current agents, most Win32 app download, install and detection detail is in `AppWorkload.log` in the same folder.

### `Invoke-SystemContextTest.ps1`

Win32 app installs, detection scripts and remediations run as `NT AUTHORITY\SYSTEM`, not as the signed-in user. Something that works in an administrator session can fail as `SYSTEM` because of a different profile, environment variables, drive mappings or proxy settings. This helper reproduces that context using Microsoft Sysinternals [PsExec](https://learn.microsoft.com/sysinternals/downloads/psexec). It requires an elevated console.

| Mode | How | What happens |
|---|---|---|
| Interactive (default) | `.\Invoke-SystemContextTest.ps1` | Runs `PsExec.exe -accepteula -i -s powershell.exe` and opens a `SYSTEM` PowerShell window, which runs `whoami` first. |
| Script | `-ScriptPath <file.ps1>` | Runs the script as `SYSTEM`, shows its output and logs the exit code. |
| Command | `-Command '<command>'` | Runs the command as `SYSTEM` (passed as `-EncodedCommand`, so quoting is preserved) and logs the exit code. |

```powershell
.\Invoke-SystemContextTest.ps1                                            # interactive SYSTEM window
.\Invoke-SystemContextTest.ps1 -ScriptPath C:\Packages\Detect-7Zip.ps1     # test a detection script
.\Invoke-SystemContextTest.ps1 -Command 'whoami; Test-NetConnection manage.microsoft.com -Port 443' -WhatIf
```

Command mode writes a log (`SystemContextTest_<timestamp>.log`) with the target, exit code with its meaning (for example `3010` = soft reboot), duration and output. The script exits with the same code, so it can be chained in testing.

> ⚠️ **SYSTEM context warning:** a `SYSTEM` session has full control of the device. Confirm the identity with `whoami` (expected: `nt authority\system`), **close the `SYSTEM` window immediately after testing**, and use this only on test devices you are authorised to administer. `-ExecutionPolicy Bypass` is applied only to the single `SYSTEM` PowerShell process that is started.

### `win32-detection/Detect-Win32AppTemplate.ps1`

A reusable template for a Win32 app's custom detection script. Edit the configuration section at the top to check either a **file and its version** or an **uninstall entry in the registry** (64-bit and `WOW6432Node`).

| Result | STDOUT | Exit code |
|---|---|---|
| Installed, version new enough | `Installed: <AppName> <Version>` | `0` |
| Missing or older version | Nothing | `0` |
| Error | Nothing (details go to STDERR) | `1` |

The three tools work together: package the app with `New-IntuneWin32Package.ps1`, detect it with a copy of this template, and test that copy with `Invoke-SystemContextTest.ps1`. The [template README](win32-detection/README.md) explains Intune's detection contract, how to adapt the placeholders and how to test.

---

## 4. Intune Remediations

A script pair for [Intune Remediations](https://learn.microsoft.com/intune/device-management/tools/deploy-remediations) (formerly Proactive Remediations) that keeps the Intune Management Extension (IME) service healthy.

| Script | What it does |
|---|---|
| `remediations/Detect-ImeServiceHealth.ps1` | Checks that the `IntuneManagementExtension` service exists, has startup type `Automatic` and is `Running`. Makes no changes. |
| `remediations/Remediate-ImeServiceHealth.ps1` | Sets the startup type to `Automatic`, starts the service, waits up to 30 seconds and confirms the result. |

**How the remediation contract works:**

- The **detection** script runs on schedule. `exit 0` means compliant, so nothing else happens. `exit 1` means an issue was found, so Intune runs the remediation script.
- The **remediation** script returns `exit 0` on success and `exit 1` on failure. Intune then runs detection again to confirm the fix.
- Each script writes **one line** with `Write-Output`, for example `NON-COMPLIANT: IntuneManagementExtension StartType=Manual, Status=Stopped`. Intune shows this line in the device status report, so keep it short and specific.

**Recommended settings** (Intune admin centre > Devices > Scripts and remediations > Remediations > Create):

| Setting | Value | Why |
|---|---|---|
| Run this script using the logged-on credentials | **No** | Runs as `SYSTEM`, which is needed to change a service. |
| Enforce script signature check | No (or Yes, if you sign your scripts) | Unsigned scripts fail when this is set to Yes. |
| Run script in 64-bit PowerShell | **Yes** | Avoids 32-bit redirection of registry and system paths. |

> **Note:** the IME is also the component that runs Remediations, so the pair cannot recover a device where the IME is completely broken. Its practical value is catching **configuration drift**, such as the startup type being changed to `Manual` or `Disabled`, or the service stopped by another tool, before the device stops receiving scripts and Win32 apps. Test both scripts as `SYSTEM` first with `Invoke-SystemContextTest.ps1 -ScriptPath`.

---

## 5. ConfigMgr to Intune Migration

### `Remove-ConfigMgrClient.ps1`

A helper for the final step of moving a device from Configuration Manager (or co-management) to Intune-only management. It requires an elevated console.

| Mode | What it does |
|---|---|
| Default (detection only) | Reports the `CcmExec` service (startup type and status), whether `C:\Windows\ccmsetup\ccmsetup.exe` exists, the client version and assigned site code from `root\ccm` (where accessible), and whether the device has an Intune MDM enrolment. **Makes no changes.** |
| `-Uninstall` | Runs `ccmsetup.exe /uninstall`, waits for it to finish (default limit 30 minutes), reports the exit code and checks that `CcmExec` has gone. Supports `-WhatIf` and prompts for confirmation (`ConfirmImpact = High`). |

```powershell
.\Remove-ConfigMgrClient.ps1                     # status only
.\Remove-ConfigMgrClient.ps1 -Uninstall -WhatIf  # preview
.\Remove-ConfigMgrClient.ps1 -Uninstall          # remove, after confirmation
```

As a safeguard, `-Uninstall` stops if no Intune MDM enrolment (`ProviderID = MS DM Server`) is found, so the device is not left unmanaged. Override this with `-SkipEnrollmentCheck` only if you are certain. Site codes and server names are read from the device at run time; none are stored in the script. To troubleshoot, check `C:\Windows\ccmsetup\Logs\ccmsetup.log` and search for `CcmSetup is exiting with return code`.

> **Migration prerequisite:** before removing the client, confirm in the Intune admin centre that the device is **enrolled and compliant**, and that it **no longer depends on co-management workloads**. Every workload (for example compliance policies, Windows Update policies, Endpoint Protection, device configuration and client apps) should be moved to Intune, and any apps, updates or scripts still delivered by Configuration Manager should have an Intune replacement. Removing the client from a device that still relies on a ConfigMgr workload leaves that area unmanaged.

---

## 6. Custom Compliance

[Intune custom compliance](https://learn.microsoft.com/intune/device-security/compliance/custom-settings) checks device settings that the built-in compliance policies do not cover. Each policy has its own folder containing a read-only `discovery.ps1` (returns one line of compressed JSON), a `rules.json` (compliant values and Company Portal messages) and a `README.md` (check logic, upload steps and example output).

| Policy | Checks |
|---|---|
| [`defender-antivirus-health`](custom-compliance/defender-antivirus-health/) | Microsoft Defender Antivirus service running, real-time protection on, and antivirus definitions no more than 3 days old. |
| [`bitlocker-encryption-health`](custom-compliance/bitlocker-encryption-health/) | OS drive protection on and fully encrypted, with a TPM protector and a recovery password; no unprotected fixed data drives. Reads the current state, unlike the built-in *Require BitLocker* setting, which is measured at boot. |

`MoreInfoUrl` values are placeholders (`https://example.com/compliance-help`); replace them with your organisation's help page before deploying.

---

## 7. Autopilot Branding

[`Invoke-AutopilotBranding.ps1`](autopilot-branding/Invoke-AutopilotBranding.ps1) customises a device while Windows Autopilot provisions it. It is deployed as a Win32 app, runs as `SYSTEM` and is driven by a JSON file ([`config.example.json`](autopilot-branding/config.example.json)).

- **Optional sections:** time zone, removal of named built-in apps (provisioned and installed), Windows 11 Start menu layout, desktop wallpaper and lock screen.
- **Safe by design:** the whole configuration is validated before anything changes, wildcard app names are rejected, and `-WhatIf` previews every action.
- **Detection:** a registry tag containing the configuration version is written only when every section succeeds.

The [module README](autopilot-branding/README.md) covers testing, packaging, the Intune install command, the detection rule and known limitations.

---

## Quality checks

Every push runs a [GitHub Actions workflow](.github/workflows/ci.yml) on a Linux runner:

- **PSScriptAnalyzer** with the repository's [settings](PSScriptAnalyzerSettings.psd1). The build fails on any error or warning. `PSAvoidUsingWriteHost` is excluded because these are interactive admin tools with coloured console output.
- **Pester** [static tests](tests/Repository.Tests.ps1). These parse every script without running it, so they never touch Microsoft Graph, the registry or the network. They check:
  - syntax and comment-based help;
  - no hardcoded GUIDs or secrets;
  - read-only Graph scopes for the reporting scripts;
  - administrator requirements for the local scripts;
  - `-WhatIf` support and backup-before-delete in the enrolment clean-up script;
  - the exact Intune CSV header;
  - the network test making no changes;
  - `-WhatIf` support in the packaging and `SYSTEM` helpers;
  - no third-party executables or packages committed;
  - the `exit 0` / `exit 1` contract and read-only detection in the Remediations pair;
  - in the ConfigMgr helper, the uninstall only runs behind `-Uninstall` and confirmation, after an Intune enrolment check;
  - in each custom compliance policy, compressed JSON output, valid rules with supported operators and data types, and every rule setting discovered by the script;
  - in Autopilot Branding, valid sample configuration, validation before any change, and a detection tag written only after success;
  - in the Win32 detection template, a single STDOUT line written only when the app is detected, errors sent to STDERR with `exit 1`, and no administrator requirement.

Run them locally:

```powershell
Install-Module PSScriptAnalyzer -Scope CurrentUser
Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser -Force -SkipPublisherCheck   # newer than the built-in Pester 3.4
Invoke-ScriptAnalyzer -Path . -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
Invoke-Pester -Path .\tests -Output Detailed
```

Static checks confirm structure and safety, not behaviour. Test each script in a test tenant and on test devices before using it elsewhere.

---

## Security and good practice

- Least-privilege, read-only Graph scope for reporting.
- No tenant IDs, credentials, serial numbers or user names in the code.
- Every script that changes something supports `-WhatIf`; the enrolment clean-up and ConfigMgr removal are also opt-in, and the enrolment clean-up backs up each registry key first. The network test and the detection scripts are read-only.
- Third-party tools (`IntuneWinAppUtil.exe`, `PsExec.exe`, TSS) are never redistributed; download them from Microsoft.
- Errors are caught and reported with a non-zero exit code, so scripts can be used in automation.
- `.gitignore` excludes generated CSV, `.reg` and `.log` files, `.exe` and `.intunewin` files, report folders, and the private Autopilot Branding configuration and images.

## Licence

[MIT](LICENSE)
