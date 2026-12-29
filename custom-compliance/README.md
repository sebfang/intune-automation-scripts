# Custom Compliance

[← Back to the main README](../README.md)

[Intune custom compliance](https://learn.microsoft.com/intune/device-security/compliance/custom-settings) checks device settings that the built-in compliance policies do not cover. Each policy has its own folder containing a read-only `discovery.ps1` (returns one line of compressed JSON), a `rules.json` (compliant values and Company Portal messages) and a `README.md` (check logic, upload steps and example output).

| Policy | Checks |
|---|---|
| [`defender-antivirus-health`](defender-antivirus-health/) | Microsoft Defender Antivirus service running, real-time protection on, and antivirus definitions no more than 3 days old. |
| [`bitlocker-encryption-health`](bitlocker-encryption-health/) | OS drive protection on and fully encrypted, with a TPM protector and a recovery password; no unprotected fixed data drives. Reads the current state, unlike the built-in *Require BitLocker* setting, which is measured at boot. |

`MoreInfoUrl` values are placeholders (`https://example.com/compliance-help`); replace them with your organisation's help page before deploying.
