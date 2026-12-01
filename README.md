# Action1-Agent-Deploy

PowerShell script that silently installs the [Action1](https://www.action1.com/) RMM agent on Windows endpoints. It checks for an existing agent first, logs the run, and verifies the service afterward.

## Requirements

- Windows 10 / Server 2016 or later, PowerShell 5.1+ (.NET 4.7.2+ if you use `-Protect`)
- Administrator rights (if not elevated, the script asks for elevation via UAC and re-launches itself)
- Outbound HTTPS access to your Action1 console
- An Action1 account, plus your **installation token** and **agent MSI URL** (Action1 console: Agents > Install agent)

## Usage

Download and run (the `?cb=` query string bypasses the raw.githubusercontent.com cache so you always get the latest version):

```powershell
Invoke-WebRequest -Uri "https://raw.githubusercontent.com/mjpcomp/Action1-Agent-Deploy/main/Install-Action1Agent.ps1?cb=$(Get-Date -Format yyyyMMddHHmmss)" -OutFile .\Install-Action1Agent.ps1
.\Install-Action1Agent.ps1
```

The script checks whether the agent is already installed before asking for anything. If it is, the script exits.

Interactive (prompts for the MSI URL and token; the token is hidden):

```powershell
.\Install-Action1Agent.ps1
```

Non-interactive:

```powershell
.\Install-Action1Agent.ps1 -MsiUrl 'https://app.<region>.action1.com/agent/<id>/msi' -Token '<token>'
```

If the token or URL still holds the `PASTE_*` placeholder, the script prompts for it.

If not elevated, a UAC prompt appears and the script continues in a new elevated window, which stays open until you press Enter. If the execution policy blocks the script:

```powershell
powershell.exe -ExecutionPolicy Bypass -File .\Install-Action1Agent.ps1
```

## Saving the URL and token (optional)

After a successful interactive install, the script asks whether to save the URL and token into the script file itself, so the next machine needs no typing. You can also manage the saved values directly, without installing anything:

```powershell
.\Install-Action1Agent.ps1 -SetSaved     # add or update, plain text (blank = keep current value)
.\Install-Action1Agent.ps1 -Protect      # encrypt the saved values with a passphrase
.\Install-Action1Agent.ps1 -Unprotect    # decrypt back to plain text
.\Install-Action1Agent.ps1 -ClearSaved   # remove everything and restore placeholders
```

Saved values are **plain text** until you run `-Protect`. In either state a warning banner is added near the top of your local copy.

### Organization / tenant name

`-SetSaved`, `-Protect`, and the post-install save prompt ask for an optional organization/tenant name. It is stored in plain text (it is not a secret, and stays readable even on a protected copy), and when set, a prominent banner appears right after the version line on every run:

```
============================================================
  THIS SCRIPT WILL INSTALL ACTION1 INTO THE FOLLOWING TENANT:

   >>>   A C M E   C O R P   <<<

============================================================
```

This helps tell several saved copies apart. The name also appears in the in-file warning banner and the run log. `-ClearSaved` removes it. To change it on a protected copy, run `-Unprotect`, then `-SetSaved`, then `-Protect`.

### Passphrase protection

`-Protect` encrypts the URL and token with a passphrase you choose (8+ characters, entered twice) using AES-256 with a key derived through PBKDF2 (SHA-256, 200,000 iterations, random salt) and an integrity check. The script then holds one encrypted blob in place of the plain values. When a protected copy needs to install, it asks for the passphrase (3 tries). A machine that already has the agent never asks.

- Share the passphrase separately from the script (for example by phone or a password manager).
- A weak passphrase can be guessed offline by anyone who has the file. Use a long one.
- `-Passphrase '<text>'` is available for unattended use, but it is visible in process arguments. Prefer the prompt.
- `-SetSaved` refuses to run on a protected copy; run `-Unprotect` first.

For any saved copy: use it only inside your organization, restrict access, never commit it to a repo or share it more widely than needed, and delete it from machines where it is not needed. The copy in this repository never contains credentials.

## Version

The script prints its version on every run, as `YYYYMMDDNN` (like a DNS serial; NN is the revision for that day). Current: `2026120105`.

## Parameters

| Parameter | Description |
|---|---|
| `-Token` | Installation token (prompted if missing) |
| `-MsiUrl` | Agent MSI URL (prompted if missing) |
| `-OrgName` | Organization/tenant name for the banner (saved by `-SetSaved` / `-Protect`) |
| `-WorkDir` | Log/work folder (default `C:\ProgramData\Action1Install`) |
| `-Force` | Reinstall even if an agent is present |
| `-SetSaved` | Add or update the URL/token/organization saved in the script (plain text), then exit |
| `-Protect` | Encrypt the saved URL/token with a passphrase, then exit |
| `-Unprotect` | Decrypt the protected URL/token back to plain text, then exit |
| `-Passphrase` | Passphrase for unattended use (visible in process arguments) |
| `-ClearSaved` | Remove any saved or protected URL/token and the organization name, then exit |
| `-Elevated` | Internal flag set when the script re-launches itself |

## Exit codes

`0` success, `1` failure, service missing, or elevation cancelled, `2` invalid input. MSI code `3010` (reboot pending) counts as success.

## Detection

An existing install is detected by the `A1Agent` service or any service with "Action1" in its display name.

## Logs

Written to `C:\ProgramData\Action1Install`: a run transcript and the MSI log, with the token masked.

## Security notes

- Never commit your token or tenant-specific MSI URL to a repo.
- Anyone holding the token can enroll machines into your tenant. Rotate it after large rollouts.
- Passing the token or passphrase as a parameter exposes it briefly to process listings. Prefer the prompts on shared machines.
- A script with saved values is a credential, even when protected. Treat it like a password.
- Review the script before running it in your environment.

## License

MIT
