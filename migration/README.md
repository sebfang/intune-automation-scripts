# ConfigMgr to Intune Migration

[← Back to the main README](../README.md)

## `Remove-ConfigMgrClient.ps1`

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
