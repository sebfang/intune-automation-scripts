# Intune Remediations

[← Back to the main README](../README.md)

A script pair for [Intune Remediations](https://learn.microsoft.com/intune/device-management/tools/deploy-remediations) (formerly Proactive Remediations) that keeps the Intune Management Extension (IME) service healthy.

| Script | What it does |
|---|---|
| `Detect-ImeServiceHealth.ps1` | Checks that the `IntuneManagementExtension` service exists, has startup type `Automatic` and is `Running`. Makes no changes. |
| `Remediate-ImeServiceHealth.ps1` | Sets the startup type to `Automatic`, starts the service, waits up to 30 seconds and confirms the result. |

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

> **Note:** the IME is also the component that runs Remediations, so the pair cannot recover a device where the IME is completely broken. Its practical value is catching **configuration drift**, such as the startup type being changed to `Manual` or `Disabled`, or the service stopped by another tool, before the device stops receiving scripts and Win32 apps. Test both scripts as `SYSTEM` first with [`Invoke-SystemContextTest.ps1 -ScriptPath`](../win32-apps/Invoke-SystemContextTest.ps1).
