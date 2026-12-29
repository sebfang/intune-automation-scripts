# Custom Compliance: Microsoft Defender Antivirus health

An [Intune custom compliance](https://learn.microsoft.com/intune/device-security/compliance/custom-settings) policy that marks a Windows device as non-compliant when Microsoft Defender Antivirus is not running, real-time protection is off, or antivirus definitions are out of date. The result can be used in Conditional Access, like any built-in compliance setting.

| File | Purpose |
|---|---|
| `discovery.ps1` | Runs on the device as `SYSTEM` and returns one line of compressed JSON. Read-only. |
| `rules.json` | Defines the compliant values and the messages shown in the Company Portal. |

## Check logic

| Setting | Data type | Source on the device | Compliant when |
|---|---|---|---|
| `DefenderServiceRunning` | Boolean | `WinDefend` service status | `true` (Running) |
| `RealTimeProtectionEnabled` | Boolean | `Get-MpComputerStatus` | `true` |
| `AntivirusSignatureAgeDays` | Int64 | `Get-MpComputerStatus.AntivirusSignatureAge` | `<= 3` days |

If a value cannot be read, for example because the Defender module is unavailable, the script reports a failing value (`false` or `9999`) rather than leaving the setting out. Intune needs every setting in `rules.json` to be present with the correct data type; otherwise it reports an evaluation error (`65008` or `65010`) instead of a clear non-compliant result.

To change the signature age threshold, edit `Operand` in `rules.json`. The script does not need to change.

## Example output

A healthy device:

```json
{"DefenderServiceRunning":true,"RealTimeProtectionEnabled":true,"AntivirusSignatureAgeDays":0}
```

A device with real-time protection off and five-day-old definitions:

```json
{"DefenderServiceRunning":true,"RealTimeProtectionEnabled":false,"AntivirusSignatureAgeDays":5}
```

Test locally from an elevated PowerShell console, or as `SYSTEM` with [`Invoke-SystemContextTest.ps1`](../../win32-apps/Invoke-SystemContextTest.ps1):

```powershell
.\discovery.ps1
..\..\win32-apps\Invoke-SystemContextTest.ps1 -ScriptPath .\discovery.ps1
```

## Upload to Intune

1. **Add the discovery script.** In the Intune admin centre, go to **Endpoint security > Device compliance > Scripts > Add > Windows 10 and later**. Paste the contents of `discovery.ps1` and set:
   - **Run this script using the logged on credentials:** No (runs as `SYSTEM`)
   - **Enforce script signature check:** No (or Yes, if you sign the script)
   - **Run script in 64 bit PowerShell Host:** Yes (the default is the 32-bit host)
2. **Create the compliance policy.** In **Device compliance**, create a policy for **Windows 10 and later**. Under **Custom Compliance**, set **Custom compliance** to **Require**, select the discovery script, and upload `rules.json`. Intune shows the three settings from the file for review.
3. **Set actions and assign.** Keep the default *mark device non-compliant* action, or add a grace period, then assign the policy to a **pilot group** first.
4. **Check the results** under the policy's **Device status**. Each setting is listed separately, alongside built-in settings.

## Notes

- **`MoreInfoUrl`** is a placeholder (`https://example.com/compliance-help`). Replace it with your organisation's help page before deploying.
- **Third-party antivirus:** when another antivirus product is active, Defender runs in passive or disabled mode, so devices will show as non-compliant. Assign this policy only to devices that use Microsoft Defender Antivirus.
- **Timing:** after a device is fixed, it can take up to eight hours for compliance to update. Users can speed this up with **Check status** in the Company Portal.
- Each discovery script can be used by only one compliance policy, and each policy has only one discovery script.

## References

- [Custom compliance settings](https://learn.microsoft.com/intune/device-security/compliance/custom-settings)
- [Custom compliance discovery scripts](https://learn.microsoft.com/intune/device-security/compliance/create-custom-script)
- [Custom compliance JSON files](https://learn.microsoft.com/intune/device-security/compliance/create-custom-json)
