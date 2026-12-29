# Cloud Reporting (Microsoft Graph)

[← Back to the main README](../README.md)

## The problem these scripts address

- **Which devices have stopped checking in?** Stale devices distort compliance figures, keep licences assigned and may be lost or no longer receiving policy and security updates.
- **What is our compliance position right now?** Security and audit teams often need a dated, repeatable summary by platform rather than a screenshot of the admin centre.

| Script | Purpose |
|---|---|
| `Get-IntuneStaleDevices.ps1` | Lists managed devices that have not synchronised within a configurable number of days (default: 30), or have never synchronised. Uses a server-side `$filter` on `lastSyncDateTime`, falling back to local filtering if the filter is rejected. |
| `Export-IntuneComplianceReport.ps1` | Summarises compliance state (Compliant / Noncompliant / In grace period / Other) by operating system, with an optional per-device detail file. |

## Prerequisites

- Windows PowerShell 5.1 or PowerShell 7.x
- Microsoft Graph PowerShell SDK modules:

```powershell
Install-Module Microsoft.Graph.Authentication -Scope CurrentUser
Install-Module Microsoft.Graph.DeviceManagement -Scope CurrentUser
```

- An account with permission to read Intune managed devices (for example, the **Intune Read Only Operator** role).

## Permissions (least privilege)

| Permission | Type | Why it is needed |
|---|---|---|
| `DeviceManagementManagedDevices.Read.All` | Delegated (interactive) or Application (unattended) | Read managed device properties such as last sync time, OS and compliance state. |

No write permissions are requested. The tenant is supplied at run time with `-TenantId`, or chosen at the sign-in prompt. For unattended use, authenticate with a certificate or managed identity, never a client secret stored in a script.

## Usage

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

## Output fields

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
