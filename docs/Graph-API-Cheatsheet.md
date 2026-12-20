# Microsoft Graph API Quick Reference: Intune & Autopilot

A concise reference for the Microsoft Graph calls used most often in Intune administration and endpoint troubleshooting. All examples use the `v1.0` endpoint (`https://graph.microsoft.com/v1.0`). `{id}` and dates are placeholders; no real tenant IDs or tokens appear here.

> The Graph API for Intune requires an active Intune licence in the tenant. Permissions below are the **least-privileged** scopes listed in Microsoft's API reference.

---

## Core endpoints

| Method | Endpoint | Least-privilege scope | Purpose |
|---|---|---|---|
| `GET` | `/deviceManagement/managedDevices` | `DeviceManagementManagedDevices.Read.All` | List all Intune managed devices. |
| `GET` | `/deviceManagement/managedDevices?$filter=lastSyncDateTime lt 2026-11-20T00:00:00Z&$select=id,deviceName,operatingSystem,lastSyncDateTime` | `DeviceManagementManagedDevices.Read.All` | **Stale devices**: not synchronised since the given date (UTC). |
| `GET` | `/deviceManagement/managedDevices?$filter=complianceState eq 'noncompliant'&$select=id,deviceName,userPrincipalName,operatingSystem,complianceState` | `DeviceManagementManagedDevices.Read.All` | **Non-compliant devices**, returning only the fields needed. |
| `POST` | `/deviceManagement/managedDevices/{id}/syncDevice` | ⚠️ `DeviceManagementManagedDevices.PrivilegedOperations.All` | **Write / privileged action:** sends a sync request to one device. Returns `204 No Content`. |
| `GET` | `/deviceManagement/windowsAutopilotDeviceIdentities` | `DeviceManagementServiceConfig.Read.All` | List devices registered in Windows Autopilot (serial number, group tag, profile status). |
| `GET` | `/deviceManagement/deviceCompliancePolicies` | `DeviceManagementConfiguration.Read.All` | List compliance policies. |
| `GET` | `/devices?$select=id,displayName,deviceId,operatingSystem,trustType,approximateLastSignInDateTime` | `Device.Read.All` | Check Microsoft Entra ID device records (join type, last sign-in). |

### Filter notes

- `lastSyncDateTime` supports only `lt` and `gt` in `$filter`; `complianceState` supports `eq` and `or`.
- Dates must be in ISO 8601 UTC format, for example `2026-11-20T00:00:00Z`.
- Some `/devices` filters, such as `approximateLastSignInDateTime le ...`, are **advanced queries**. They need the header `ConsistencyLevel: eventual` and `$count=true`.
- To match an Intune device with its Entra ID record, compare `managedDevice.azureADDeviceId` with `device.deviceId` (not `device.id`).

### PowerShell SDK equivalents

```powershell
Connect-MgGraph -Scopes 'DeviceManagementManagedDevices.Read.All'

# Stale devices (30 days), selected properties only
$cutoff = (Get-Date).ToUniversalTime().AddDays(-30).ToString('yyyy-MM-ddTHH:mm:ssZ')
Get-MgDeviceManagementManagedDevice -All -Filter "lastSyncDateTime lt $cutoff" `
    -Property id, deviceName, operatingSystem, lastSyncDateTime

# Non-compliant devices
Get-MgDeviceManagementManagedDevice -All -Filter "complianceState eq 'noncompliant'"

# Privileged: sync one device (requires the PrivilegedOperations scope; supports -WhatIf)
Sync-MgDeviceManagementManagedDevice -ManagedDeviceId '<managed device id>' -WhatIf
```

---

## Best practices

- **Request less data.** Use `$select` to return only the properties you need and `$filter` to narrow results on the server. Smaller responses are faster and less likely to trigger throttling (**HTTP 429**). If throttled, wait for the period in the `Retry-After` header before retrying, and avoid tight loops of individual calls.
- **Always handle pagination.** Large collections are returned in pages. Keep following `@odata.nextLink` until it is absent. In the PowerShell SDK, `-All` does this for you; with `Invoke-MgGraphRequest` or REST, loop on `@odata.nextLink`.
- **Use least-privilege scopes.** Reporting needs only `.Read.All` scopes such as `DeviceManagementManagedDevices.Read.All`. Grant `DeviceManagementManagedDevices.PrivilegedOperations.All` (remote actions such as sync, wipe or retire) or `ReadWrite.All` scopes only to the specific scripts and identities that need them. Prefer certificates or managed identities over client secrets for unattended automation.
- **Test before you automate.** Try queries in [Microsoft Graph Explorer](https://developer.microsoft.com/graph/graph-explorer) first. Check the response shape, the filter syntax and the **Modify permissions** tab, ideally in a test tenant. Run `GET` requests before any `POST`, `PATCH` or `DELETE`, then move the working query into PowerShell with `-WhatIf` where it is supported.
- **Prefer `v1.0` for production.** `beta` endpoints expose more Intune data but can change without notice.

---

## References

- [Intune in Microsoft Graph: managedDevice resource type](https://learn.microsoft.com/graph/api/resources/intune-devices-manageddevice?view=graph-rest-1.0)
- [syncDevice action](https://learn.microsoft.com/graph/api/intune-devices-manageddevice-syncdevice?view=graph-rest-1.0)
- [List windowsAutopilotDeviceIdentities](https://learn.microsoft.com/graph/api/intune-enrollment-windowsautopilotdeviceidentity-list?view=graph-rest-1.0)
- [Microsoft Graph throttling guidance](https://learn.microsoft.com/graph/throttling)
- [Paging Microsoft Graph data](https://learn.microsoft.com/graph/paging)
- [Microsoft Graph permissions reference](https://learn.microsoft.com/graph/permissions-reference)
