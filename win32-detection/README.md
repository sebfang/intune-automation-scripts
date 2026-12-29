# Win32 App Detection Script Template

`Detect-Win32AppTemplate.ps1` is a starting point for an Intune Win32 app **custom detection script**. It checks a file and its version, or an uninstall entry in the registry.

> **Status:** checked with static tests and simulated data only. It has not yet been run on a Windows device or through Intune.

Intune's built-in MSI, file and registry rules are simpler, so use those when they are enough. Use a script when the uninstall key name changes between versions, the app can be 32-bit or 64-bit, or the version text needs tidying before it can be compared.

## Intune's detection contract

Intune reads three things: the exit code, STDOUT and STDERR.

| Exit code | STDOUT | STDERR | Intune's result | This template uses it for |
|---|---|---|---|---|
| `0` | Any text | Empty | **Installed** | App found, version is new enough |
| `0` | Empty | Empty | **Not installed** | App missing, too old, or version unreadable |
| `0` | Any text | Any text | **Not installed** | Never |
| Not `0` | Ignored | Ignored | **Not installed** | An error (`1`), with details on STDERR |

- **Exit code `0` alone does not mean "installed".** It must come with text on STDOUT.
- **Do not add `Write-Host`, `Write-Warning` or `Write-Verbose`.** `powershell.exe` sends them to STDOUT, so a missing app could look installed. Set `$LogPath` instead.
- **This is different from Remediations**, where `exit 1` means "issue found, run the fix".

## Adapt it for a real app

1. Install the app on a test device and find its real values:

   ```powershell
   # File details
   (Get-Item 'C:\Program Files\7-Zip\7z.exe').VersionInfo | Format-List FileVersion, ProductVersion

   # Uninstall entries (64-bit, then 32-bit)
   Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
       'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
       Where-Object DisplayName -like '7-Zip*' | Format-List DisplayName, DisplayVersion
   ```

2. Copy the template, for example to `Detect-7Zip.ps1`, and edit the **CONFIGURATION** section. Values in `<angle brackets>` are placeholders. The script stops with an error if one that it needs is left in place.

   | Variable | File example | Registry example |
   |---|---|---|
   | `$AppName` | `'7-Zip'` | `'7-Zip'` |
   | `$DetectionType` | `'File'` | `'Registry'` |
   | `$MinimumVersion` | `'24.08'` | `'24.08'` |
   | `$FilePath` | `'%ProgramFiles%\7-Zip\7z.exe'` | Not used |
   | `$VersionField` | `'FileVersion'` | Not used |
   | `$DisplayName` | Not used | `'7-Zip*'` |
   | `$RegistryHive` | Not used | `'HKLM'` |

   These are examples only. Check the values on your own test device.

3. Keep the file encoded as **UTF-8 with BOM**, as Microsoft recommends.

**How versions are compared:** missing parts count as zero, so `24.8` equals `24.8.0.0`. Text after the number is ignored, and only the first four parts are used. Set `$MinimumVersion` to `''` to check presence only.

**Per-user apps:** set `$RegistryHive` to `'HKCU'`, or use a path such as `%LocalAppData%`, only when the app's install behaviour is **User**. As `SYSTEM`, both point to the system account's profile.

## Test it locally

Test **before** installing the app, **after** installing it, and with `$MinimumVersion` set higher than the installed version. Only the second test should print anything.

**1. Check the streams separately**, from a normal PowerShell console:

```powershell
$out = powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Detect-7Zip.ps1
"STDOUT: [$out]  Exit code: $LASTEXITCODE"
```

**2. Test as `SYSTEM`** with [`Invoke-SystemContextTest.ps1`](../Invoke-SystemContextTest.ps1), from an elevated console in the repository root:

```powershell
.\Invoke-SystemContextTest.ps1 -ScriptPath .\win32-detection\Detect-7Zip.ps1
```

That helper describes exit code `0` as "Success" whether or not the app was found. Look for the `Installed:` line in the output.

## Add it to the app in Intune

On the app's **Detection rules** page, choose **Use a custom detection script**, upload your copy, and set:

| Setting | Value |
|---|---|
| Run script as 32-bit process on 64-bit clients | **No** (the template refuses to run in 32-bit) |
| Enforce script signature check | No, or Yes if you sign the script |

The script is uploaded separately, so it does not need to be inside the package made by [`New-IntuneWin32Package.ps1`](../New-IntuneWin32Package.ps1).

If an app installs but Intune reports that it was not detected, check `AppWorkload.log` in `C:\ProgramData\Microsoft\IntuneManagementExtension\Logs\`, and set `$LogPath` to record why.

## References

- [Win32 app detection rules](https://learn.microsoft.com/intune/app-management/deployment/add-win32#step-4-detection-rules)
- [Troubleshoot Win32 apps](https://learn.microsoft.com/intune/app-management/deployment/troubleshoot-win32)
