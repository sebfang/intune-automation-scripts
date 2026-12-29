# Autopilot Branding

Customises a Windows device while Windows Autopilot provisions it. The script runs as `SYSTEM` from an Intune Win32 app and reads its settings from a JSON file.

> **Status:** checked with static tests and simulated Windows commands only. It has not yet been run on a Windows device or through Autopilot. Test it on a virtual machine first.

| File | Purpose |
|---|---|
| `Invoke-AutopilotBranding.ps1` | Validates the configuration, applies each enabled section, writes a log and sets the detection tag. |
| `config.example.json` | Sample settings with placeholder values. Copy it to `config.json` and edit the copy. |

`config.json` and the `assets` folder are excluded by `.gitignore`, so your organisation's settings and images are not committed by accident.

## Settings

Each section has an `Enabled` value (`true` or `false`). Relative paths start from the folder that contains the JSON file.

| Section | Setting | What it does |
|---|---|---|
| `ConfigVersion` | – | Version used by the detection rule. Increase it whenever you change the package. |
| `TimeZone` | `Id` | Sets the system time zone. List valid IDs with `Get-TimeZone -ListAvailable`. |
| `RemoveApps` | `Names` | Removes the exact package names listed: first the provisioned copy, then installed copies for all users. |
| `StartMenu` | `LayoutPath` | Copies a Windows 11 `start2.bin` file into the default user profile. |
| `Wallpaper` | `ImagePath` | Copies a `.jpg`, `.jpeg` or `.png` file locally and sets it as the desktop background. |
| `LockScreen` | `ImagePath` | The same, for the lock screen. |

## How it works

1. **Validate first.** A missing file, an unknown setting, an invalid time zone or a wildcard app name stops the script before anything changes (exit code `2`).
2. **Apply.** If one section fails, the others still run. An app that is not present is not an error.
3. **Tag.** Only when every section succeeds, the script writes `ConfigVersion` to `HKLM\SOFTWARE\AutopilotBranding`.

| Exit code | Meaning |
|---|---|
| `0` | Success |
| `1` | One or more sections failed |
| `2` | Invalid configuration, or 32-bit PowerShell; nothing was changed |

Logs are written to `%ProgramData%\AutopilotBranding\Logs\`.

## Test

Preview from an elevated PowerShell console. This changes nothing:

```powershell
.\autopilot-branding\Invoke-AutopilotBranding.ps1 -ConfigPath .\autopilot-branding\config.example.json -WhatIf
```

Then create `config.json` and run the script as `SYSTEM` on a test device, from the repository root, with [`Invoke-SystemContextTest.ps1`](../win32-apps/Invoke-SystemContextTest.ps1):

```powershell
.\win32-apps\Invoke-SystemContextTest.ps1 -Command '& .\autopilot-branding\Invoke-AutopilotBranding.ps1 -WhatIf; exit $LASTEXITCODE'   # preview
.\win32-apps\Invoke-SystemContextTest.ps1 -ScriptPath .\autopilot-branding\Invoke-AutopilotBranding.ps1                               # apply config.json
```

The second command makes real changes. Use a virtual machine with a checkpoint.

## Package and deploy

1. Copy `Invoke-AutopilotBranding.ps1`, `config.json` and `assets` into a clean folder, so that nothing else is packaged.
2. From the repository root, create the package with [`New-IntuneWin32Package.ps1`](../win32-apps/New-IntuneWin32Package.ps1):

   ```powershell
   .\win32-apps\New-IntuneWin32Package.ps1 -SourceFolder C:\Packages\AutopilotBranding -SetupFile Invoke-AutopilotBranding.ps1 -OutputFolder C:\Packages\Output
   ```

3. Add it in Intune as a **Windows app (Win32)**:

   | Setting | Value |
   |---|---|
   | Install command | `%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File Invoke-AutopilotBranding.ps1` |
   | Uninstall command | `reg.exe delete HKLM\SOFTWARE\AutopilotBranding /f /reg:64` |
   | Install behaviour | System |
   | Device restart behaviour | No specific action |

   `Sysnative` matters: Intune starts plain `powershell.exe` as a 32-bit process, which this script refuses to run in. The uninstall command removes only the detection tag. It does not undo the branding.

4. Add the **detection rule**:

   | Setting | Value |
   |---|---|
   | Rule type | Registry |
   | Key path | `HKEY_LOCAL_MACHINE\SOFTWARE\AutopilotBranding` |
   | Value name | `Version` |
   | Detection method | String comparison, **Equals**, the same value as `ConfigVersion` |
   | Associated with a 32-bit app on 64-bit clients | No |

5. Assign it as **Required** to an Autopilot **device** group, so that it runs in the device setup phase, before the user's profile is created. Make it a blocking app on the Enrolment Status Page only after testing, because a failure would then stop provisioning.

## Limitations

- **Start menu:** copying `start2.bin` is a common community method, but Microsoft does not document it and a Windows update could break it. It also affects new user profiles only. The supported method is the [Configure Start Pins](https://learn.microsoft.com/windows/configuration/start/layout) policy.
- **Wallpaper and lock screen:** the script writes the registry values used by the [Personalization CSP](https://learn.microsoft.com/windows/client-management/mdm/personalization-csp) directly. Microsoft documents the CSP, not these values. Users cannot change the images afterwards. Microsoft's pages disagree about support on Windows Pro, so test your edition. Do not combine this with an Intune personalisation policy.
- **Time zone:** if Windows is set to choose the time zone automatically, it can override this setting.
- **App removal:** the script refuses to remove a short list of packages that Windows or Intune depends on, such as the Microsoft Store and Company Portal. The list is not exhaustive, so test every name you add.

## References

- [Add a Win32 app to Intune](https://learn.microsoft.com/intune/app-management/deployment/add-win32)
- [Remove-AppxProvisionedPackage](https://learn.microsoft.com/powershell/module/dism/remove-appxprovisionedpackage)
