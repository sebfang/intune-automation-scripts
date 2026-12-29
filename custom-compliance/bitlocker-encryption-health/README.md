# Custom Compliance: BitLocker encryption health

An [Intune custom compliance](https://learn.microsoft.com/intune/device-security/compliance/custom-settings) policy that marks a Windows device as non-compliant when its BitLocker configuration is incomplete. The result can be used in Conditional Access, like any built-in compliance setting.

| File | Purpose |
|---|---|
| `discovery.ps1` | Runs on the device as `SYSTEM` and returns one line of compressed JSON. Read-only. |
| `rules.json` | Defines the compliant values and the messages shown in the Company Portal. |

## Why a custom policy?

Intune's built-in **Require BitLocker** setting uses Device Health Attestation. It reports what was measured at the last boot, so a change can take until the next restart to show. It also only answers "is BitLocker on?". This policy reads the current state with `Get-BitLockerVolume` and checks the details that matter for recovery and data drives. Use it alongside the built-in setting, not instead of it.

## Check logic

| Setting | Data type | Source on the device | Compliant when |
|---|---|---|---|
| `OsDriveProtectionOn` | Boolean | OS drive `ProtectionStatus` | `true` (`On`, so not suspended) |
| `OsDriveFullyEncrypted` | Boolean | OS drive `VolumeStatus` | `true` (`FullyEncrypted`) |
| `OsDriveTpmProtector` | Boolean | OS drive key protectors | `true` (`Tpm`, `TpmPin`, `TpmStartupKey` or `TpmPinStartupKey`) |
| `OsDriveRecoveryPassword` | Boolean | OS drive key protectors | `true` (`RecoveryPassword` present) |
| `UnprotectedFixedDataDrives` | Int64 | Data drives with a drive letter where `Get-Volume` reports `Fixed` | `0` |

Removable drives, such as USB sticks, are not counted. If BitLocker information cannot be read, for example when the script is not running elevated, it reports failing values (`false` or `9999`) rather than leaving settings out. Intune needs every setting in `rules.json` to be present with the correct data type; otherwise it reports an evaluation error (`65008` or `65010`) instead of a clear non-compliant result.

To relax a requirement, remove its rule from `rules.json`. The script does not need to change.

## Example output

A fully protected device:

```json
{"OsDriveProtectionOn":true,"OsDriveFullyEncrypted":true,"OsDriveTpmProtector":true,"OsDriveRecoveryPassword":true,"UnprotectedFixedDataDrives":0}
```

A device with BitLocker suspended (for example after a BIOS update) and one unencrypted internal data drive:

```json
{"OsDriveProtectionOn":false,"OsDriveFullyEncrypted":true,"OsDriveTpmProtector":true,"OsDriveRecoveryPassword":true,"UnprotectedFixedDataDrives":1}
```

Test it from an elevated PowerShell console, or as `SYSTEM` with [`Invoke-SystemContextTest.ps1`](../../win32-apps/Invoke-SystemContextTest.ps1):

```powershell
.\discovery.ps1
..\..\win32-apps\Invoke-SystemContextTest.ps1 -ScriptPath .\discovery.ps1
```

## Upload to Intune

1. **Add the discovery script.** In the Intune admin centre, go to **Endpoint security > Device compliance > Scripts > Add > Windows 10 and later**. Paste the contents of `discovery.ps1` and set:
   - **Run this script using the logged on credentials:** No (runs as `SYSTEM`; `Get-BitLockerVolume` needs administrator rights)
   - **Enforce script signature check:** No (or Yes, if you sign the script)
   - **Run script in 64 bit PowerShell Host:** Yes (the default is the 32-bit host)
2. **Create the compliance policy.** In **Device compliance**, create a policy for **Windows 10 and later**. Under **Custom Compliance**, set **Custom compliance** to **Require**, select the discovery script, and upload `rules.json`.
3. **Set actions and assign.** Consider a grace period of a day or more, so that devices still encrypting after enrolment are not blocked immediately. Assign to a **pilot group** first.
4. **Check the results** under the policy's **Device status**. Each setting is listed separately.

## Notes

- **`MoreInfoUrl`** is a placeholder (`https://example.com/compliance-help`). Replace it with your organisation's help page before deploying.
- **Recovery key backup:** this policy confirms that a recovery password *exists* on the device. It cannot confirm that the key was backed up to Microsoft Entra ID. Check that in the device's **Recovery keys** in the Intune or Entra admin centre.
- **Suspended protection:** BitLocker is often suspended temporarily during firmware or BIOS updates and resumes after a restart. The grace period in step 3 avoids false alarms.
- **Timing:** after a device is fixed, it can take up to eight hours for compliance to update. Users can speed this up with **Check status** in the Company Portal.

## References

- [Custom compliance settings](https://learn.microsoft.com/intune/device-security/compliance/custom-settings)
- [Custom compliance JSON files](https://learn.microsoft.com/intune/device-security/compliance/create-custom-json)
- [Get-BitLockerVolume](https://learn.microsoft.com/powershell/module/bitlocker/get-bitlockervolume)
