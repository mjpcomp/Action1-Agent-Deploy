# Action1-Agent-Deploy

PowerShell script that silently installs the [Action1](https://www.action1.com/) RMM agent on Windows endpoints. It checks for an existing agent first, logs the run, and verifies the service afterward.

## Requirements

- Windows 10 / Server 2016 or later, PowerShell 5.1+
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
.\Install-Action1Agent.ps1 -SetSaved     # add or update (blank = keep current value)
.\Install-Action1Agent.ps1 -ClearSaved   # remove and restore placeholders
```

When values are saved:

- They are written in **plain text** into your local copy, and a warning banner is added near the top.
- Use that copy only inside your organization and protect it: restrict access, never commit it to a repo, never share it.
- At the end of each run, the script reminds you to copy it to secure storage and delete it from the machine.

The copy in this repository never contains credentials.

## Version

The script prints its version on every run, as `YYYYMMDDNN` (like a DNS serial; NN is the revision for that day). Current: `2026120103`.

## Parameters

| Parameter | Description |
|---|---|
| `-Token` | Installation token (prompted if missing) |
| `-MsiUrl` | Agent MSI URL (prompted if missing) |
| `-WorkDir` | Log/work folder (default `C:\ProgramData\Action1Install`) |
| `-Force` | Reinstall even if an agent is present |
| `-SetSaved` | Add or update the URL/token saved in the script, then exit (no install) |
| `-ClearSaved` | Remove any saved URL/token from the script and exit |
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
- Passing the token as a parameter exposes it briefly to process listings. Prefer the prompt on shared machines.
- A script with saved values is a credential. Treat it like a password.
- Review the script before running it in your environment.

## License

MIT
