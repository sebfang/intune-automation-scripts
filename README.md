# Intune Automation Scripts

PowerShell scripts for Microsoft Intune administration and Windows endpoint troubleshooting, in two groups:

1. **Cloud Reporting (Microsoft Graph):** read-only tenant reports for device hygiene and compliance evidence.
2. **Endpoint Troubleshooting & Autopilot (Local):** scripts run on a Windows device to diagnose enrolment problems and prepare Autopilot registration.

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

---

## 1. Cloud Reporting (Microsoft Graph)

### The problem these scripts address

- **Which devices have stopped checking in?** Stale devices distort compliance figures, keep licences assigned and may be lost or no longer receiving policy and security updates.
- **What is our compliance position right now?** Security and audit teams often need a dated, repeatable summary by platform rather than a screenshot of the admin centre.

| Script | Purpose |
|---|---|
| `Get-IntuneStaleDevices.ps1` | Lists managed devices that have not synchronised within a configurable number of days (default: 30), or have never synchronised. |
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

These scripts run **on the Windows device**, in an elevated PowerShell console (`#Requires -RunAsAdministrator`). They do not connect to Microsoft Graph and need no cloud permissions.

| Script | Problem it addresses |
|---|---|
| `Reset-IntuneEnrollmentGuid.ps1` | A device cannot re-enrol because an orphaned MDM enrolment entry is left in the registry. |
| `Invoke-TssIntuneDiagnostics.ps1` | Collecting a complete, consistent set of Intune, MDM and Autopilot logs takes time and is often done inconsistently. |
| `Get-AutopilotHardwareHash.ps1` | An existing device needs to be registered in Windows Autopilot manually, using a correctly formatted CSV. |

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

Microsoft's documentation does not publish a dedicated Intune scenario for TSS, so the presets use the documented `-CollectLog DND_SetupReport` and get their Intune-specific detail from `MdmDiagnosticsTool.exe`. To see what your TSS version supports, run `-ListScenarios`; if Microsoft Support asks for a specific TSS command, pass it with `-TssArguments`.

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

---

## Security and good practice

- Least-privilege, read-only Graph scope for reporting.
- No tenant IDs, credentials, serial numbers or user names in the code.
- Local changes are opt-in, filtered, backed up and support `-WhatIf`.
- Errors are caught and reported with a non-zero exit code, so scripts can be used in automation.
- `.gitignore` excludes generated CSV files, `.reg` backups and report folders.

## Licence

MIT
