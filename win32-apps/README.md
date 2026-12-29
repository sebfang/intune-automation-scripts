# Win32 Packaging, Detection & SYSTEM Context Testing

[← Back to the main README](../README.md)

Neither third-party tool is included in this repository. Each script checks for the tool and prints the official download location if it is missing. `.gitignore` excludes `*.exe` and `*.intunewin`.

## `New-IntuneWin32Package.ps1`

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

## `Invoke-SystemContextTest.ps1`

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

## `detection/Detect-Win32AppTemplate.ps1`

A reusable template for a Win32 app's custom detection script. Edit the configuration section at the top to check either a **file and its version** or an **uninstall entry in the registry** (64-bit and `WOW6432Node`).

| Result | STDOUT | Exit code |
|---|---|---|
| Installed, version new enough | `Installed: <AppName> <Version>` | `0` |
| Missing or older version | Nothing | `0` |
| Error | Nothing (details go to STDERR) | `1` |

The three tools work together: package the app with `New-IntuneWin32Package.ps1`, detect it with a copy of this template, and test that copy with `Invoke-SystemContextTest.ps1`. The [template README](detection/README.md) explains Intune's detection contract, how to adapt the placeholders and how to test.
