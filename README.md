# Intune Automation Scripts

Read-only PowerShell scripts that use the Microsoft Graph PowerShell SDK to produce Microsoft Intune reports for device hygiene and compliance evidence.

> **Scope note:** These are personal learning and portfolio scripts, built and run in a test tenant. They are not taken from any employer's environment, and no customer data is included in this repository.

---

## The problem these scripts address

In most Intune estates, two routine questions take longer to answer than they should:

1. **Which devices have stopped checking in?** Stale devices distort compliance figures, keep licences assigned and may be lost, retired or no longer receiving policy and security updates.
2. **What is our compliance position right now?** Security and audit teams often need a dated, repeatable summary of compliant and non-compliant devices by platform, rather than a screenshot of the admin centre.

These scripts answer both questions in a few seconds, in a consistent CSV format that can be attached to a ticket, a change record or an audit request.

| Script | Purpose |
|---|---|
| `Get-IntuneStaleDevices.ps1` | Lists managed devices that have not synchronised within a configurable number of days (default: 30), or have never synchronised. |
| `Export-IntuneComplianceReport.ps1` | Summarises compliance state (Compliant / Noncompliant / In grace period / Other) by operating system, with an optional per-device detail file. |

Both scripts are **read-only**. They do not retire, wipe, delete or modify any device or policy.

---

## Prerequisites

- Windows PowerShell 5.1 or PowerShell 7.x
- Microsoft Graph PowerShell SDK modules:

```powershell
Install-Module Microsoft.Graph.Authentication -Scope CurrentUser
Install-Module Microsoft.Graph.DeviceManagement -Scope CurrentUser
```

- An account with permission to read Intune managed devices (for example, the **Intune Read Only Operator** or **Intune Administrator** role).

---

## Permissions (least privilege)

| Permission | Type | Why it is needed |
|---|---|---|
| `DeviceManagementManagedDevices.Read.All` | Delegated (interactive) or Application (unattended) | Read Intune managed device properties such as last sync time, OS and compliance state. |

No write permissions are requested. Scopes such as `DeviceManagementManagedDevices.ReadWrite.All` or `Directory.Read.All` are deliberately **not** used.

**No tenant IDs, client IDs, secrets or certificates are stored in this repository.** The tenant is supplied at run time with `-TenantId`, or chosen at the interactive sign-in prompt.

For unattended use (for example, a scheduled Azure Automation runbook), register an app with the *application* permission above and authenticate with a certificate or managed identity — never a client secret stored in the script.

---

## Usage

### Stale devices

```powershell
# Default: devices with no sync for 30+ days, CSV saved to the current folder
.\Get-IntuneStaleDevices.ps1

# 60-day threshold, specific tenant, custom path, anonymised output
.\Get-IntuneStaleDevices.ps1 -DaysInactive 60 -TenantId "contoso.onmicrosoft.com" `
    -OutputPath .\reports\stale-60d.csv -Anonymise -Verbose
```

### Compliance summary

```powershell
# Summary CSV plus console summary
.\Export-IntuneComplianceReport.ps1

# Summary plus anonymised per-device detail, saved to .\reports
.\Export-IntuneComplianceReport.ps1 -OutputFolder .\reports -IncludeDeviceDetail -Anonymise
```

If you are already connected with `Connect-MgGraph` and the required scope, the scripts reuse that session and leave it open. Otherwise they connect, run and disconnect.

---

## Output fields

### `IntuneStaleDevices_<timestamp>.csv`

| Field | Description |
|---|---|
| `DeviceId` | Intune managed device ID (hashed when `-Anonymise` is used). |
| `DeviceName` | Device name (hashed when `-Anonymise` is used). |
| `UserPrincipalName` | Primary user (hashed when `-Anonymise` is used). |
| `SerialNumber` | Hardware serial number (hashed when `-Anonymise` is used). |
| `OperatingSystem` | Platform, e.g. Windows, iOS, Android, macOS. |
| `OSVersion` | Operating system version. |
| `ComplianceState` | Last reported compliance state. |
| `ManagementAgent` | Management channel, e.g. `mdm`, `configurationManagerClientMdm`. |
| `LastSyncDateTimeUtc` | Last successful check-in (ISO 8601, UTC), or `Never`. |
| `DaysSinceLastSync` | Whole days since last check-in (blank if never synchronised). |
| `EnrolledDateTimeUtc` | Enrolment date (ISO 8601, UTC). |

### `IntuneComplianceSummary_<timestamp>.csv`

| Field | Description |
|---|---|
| `ReportGeneratedUtc` | When the report was produced (UTC) — useful as audit evidence. |
| `OperatingSystem` | Platform, or `All devices` for the total row. |
| `TotalDevices` | Number of managed devices on that platform. |
| `Compliant` | Devices in the `compliant` state. |
| `Noncompliant` | Devices in the `noncompliant` state. |
| `InGracePeriod` | Devices non-compliant but still within the policy's grace period. |
| `Other` | `unknown`, `error`, `conflict` or `configManager` states. |
| `CompliantPercent` | Compliant devices as a percentage of the total, to one decimal place. |

The optional `IntuneComplianceDetail_<timestamp>.csv` contains `DeviceId`, `DeviceName`, `UserPrincipalName`, `OperatingSystem`, `OSVersion`, `ComplianceState` and `LastSyncDateTimeUtc`.

### About anonymisation

`-Anonymise` replaces identifying values with the first 12 characters of a SHA-256 hash. The same input always produces the same hash, so rows can still be correlated between reports without revealing names. Strictly speaking, this is **pseudonymisation** rather than full anonymisation: treat the output as internal data and do not commit real reports to a public repository.

---

## Security and good practice

- Read-only, least-privilege scope only.
- No credentials or tenant identifiers in code.
- Errors are caught and reported with a non-zero exit code, so the scripts can be used in automation.
- Add `*.csv` to your `.gitignore` so that generated reports are never committed.

## Possible extensions

- Send the summary to a Teams channel or email via Graph.
- Run on a schedule in Azure Automation with a managed identity.
- Add a `-WhatIf`-protected companion script to retire stale devices after approval.

## Licence

MIT
