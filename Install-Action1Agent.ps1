<#
.SYNOPSIS
  Silently installs the Action1 RMM agent on a Windows endpoint.
.DESCRIPTION
  Re-launches itself elevated (UAC prompt) if not run as Administrator.
  Checks for an existing agent FIRST and exits if one is present.
  Otherwise prompts for the installation token and MSI URL if not supplied
  (or if the placeholders are unchanged), installs silently, masks the token
  in logs, and verifies the service afterward.
  After a successful interactive install you can choose to save the URL and
  token into this script so they do not need to be typed again. Use -SetSaved
  to add or update the saved values without installing, and -ClearSaved to
  remove them. A saved copy contains credentials in plain text: use it only
  inside your organization, protect it, and delete it from machines where it
  is not needed.
.PARAMETER Token
  Action1 installation token.
.PARAMETER MsiUrl
  Agent MSI URL from the Action1 console (Agents > Install agent).
.PARAMETER Force
  Reinstall even if an agent is already present.
.PARAMETER SetSaved
  Add or update the URL/token saved in this script, then exit (no install).
  Leave a prompt blank to keep the current saved value.
.PARAMETER ClearSaved
  Remove any saved URL/token from this script and restore the placeholders.
.NOTES
  Version: 2026120103 (YYYYMMDDNN, like a DNS serial)
.EXAMPLE
  .\Install-Action1Agent.ps1
.EXAMPLE
  .\Install-Action1Agent.ps1 -MsiUrl 'https://app.<region>.action1.com/agent/<id>/msi' -Token 'xxxx'
.EXAMPLE
  .\Install-Action1Agent.ps1 -SetSaved
.EXAMPLE
  .\Install-Action1Agent.ps1 -ClearSaved
#>
# --- SAVED-CREDENTIALS-NOTICE: none ---
# --- END NOTICE ---
[CmdletBinding()]
param(
    [string]$Token   = 'PASTE_INSTALLATION_TOKEN_HERE',
    [string]$MsiUrl  = 'PASTE_MSI_URL_HERE',
    [string]$WorkDir = 'C:\ProgramData\Action1Install',
    [switch]$Force,
    [switch]$SetSaved,
    [switch]$ClearSaved,
    [switch]$Elevated
)

$ErrorActionPreference = 'Stop'
$ScriptVersion = '2026120103'
Write-Output "Install-Action1Agent.ps1 version $ScriptVersion"

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    if (-not $PSCommandPath) {
        Write-Error 'Not elevated. Save the script to a file and run it, or start PowerShell as Administrator.'
        exit 1
    }
    $fwd = foreach ($k in $PSBoundParameters.Keys) {
        $v = $PSBoundParameters[$k]
        if ($v -is [switch]) { if ($v.IsPresent) { "-$k" } }
        else { "-$k '" + ($v -replace "'", "''") + "'" }
    }
    $psExe = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"") + @($fwd) + '-Elevated'
    Write-Output 'Not running as Administrator. Requesting elevation...'
    try {
        $proc = Start-Process -FilePath $psExe -Verb RunAs -ArgumentList $argList -Wait -PassThru
        exit $proc.ExitCode
    }
    catch {
        Write-Error 'Elevation was cancelled or failed.'
        exit 1
    }
}

function ConvertTo-PlainText([securestring]$s) {
    $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
}

function Close-Prompt {
    if ($Elevated) { Read-Host 'Press Enter to close' | Out-Null }
}

function Set-ScriptDefault([string]$Text, [string]$Name, [string]$Value) {
    $esc = $Value -replace "'", "''"
    $pattern = "(\[string\]\`$$Name\s*=\s*)'(?:[^']|'')*'"
    [regex]::Replace($Text, $pattern, { param($m) $m.Groups[1].Value + "'" + $esc + "'" })
}

function Set-SavedNotice([string]$Text, [bool]$Active) {
    $d = '---'
    if ($Active) {
        $when = Get-Date -Format 'yyyy-MM-dd HH:mm'
        $notice = "# $d SAVED-CREDENTIALS-NOTICE: ACTIVE $d`n# WARNING: this copy contains an Action1 MSI URL and installation token (saved $when).`n# Use it only inside your organization and protect this file: restrict access,`n# never commit it to a repo or share it. Delete it from any machine where it is not needed.`n# Run with -ClearSaved to remove the saved values.`n# $d END NOTICE $d"
    }
    else {
        $notice = "# $d SAVED-CREDENTIALS-NOTICE: none $d`n# $d END NOTICE $d"
    }
    [regex]::Replace($Text, '(?s)# -{3} SAVED-CREDENTIALS-NOTICE:.*?# -{3} END NOTICE -{3}', { param($m) $notice })
}

$scriptPath = $PSCommandPath
$scriptHasSaved = $false
if ($scriptPath -and (Test-Path $scriptPath)) {
    $scriptHasSaved = [bool]((Get-Content $scriptPath -Raw) -match '(?m)^# -{3} SAVED-CREDENTIALS-NOTICE: ACTIVE')
}

if ($ClearSaved) {
    if (-not $scriptPath) {
        Write-Output 'ERROR: -ClearSaved needs the script to be saved as a file.'
        Close-Prompt
        exit 1
    }
    $text = Get-Content $scriptPath -Raw
    $text = Set-ScriptDefault $text 'Token' 'PASTE_INSTALLATION_TOKEN_HERE'
    $text = Set-ScriptDefault $text 'MsiUrl' 'PASTE_MSI_URL_HERE'
    $text = Set-SavedNotice $text $false
    Set-Content -Path $scriptPath -Value $text -Encoding UTF8 -NoNewline
    Write-Output 'Saved URL/token removed from this script.'
    Close-Prompt
    exit 0
}

if ($SetSaved) {
    if (-not $scriptPath) {
        Write-Output 'ERROR: -SetSaved needs the script to be saved as a file.'
        Close-Prompt
        exit 1
    }
    $curUrl = $MsiUrl
    $curTok = $Token
    $haveUrl = $curUrl -notlike 'PASTE_*' -and -not [string]::IsNullOrWhiteSpace($curUrl)
    $haveTok = $curTok -notlike 'PASTE_*' -and -not [string]::IsNullOrWhiteSpace($curTok)
    $newUrl = $curUrl
    $newTok = $curTok
    if (-not $PSBoundParameters.ContainsKey('MsiUrl')) {
        $hint = if ($haveUrl) { ' (blank = keep current)' } else { '' }
        $in = Read-Host "Enter the Action1 agent MSI URL$hint"
        if (-not [string]::IsNullOrWhiteSpace($in)) { $newUrl = $in.Trim() }
    }
    if (-not $PSBoundParameters.ContainsKey('Token')) {
        $hint = if ($haveTok) { ' (blank = keep current)' } else { '' }
        $in = ConvertTo-PlainText (Read-Host "Enter the Action1 installation token$hint" -AsSecureString)
        if (-not [string]::IsNullOrWhiteSpace($in)) { $newTok = $in.Trim() }
    }
    if ($newUrl -like 'PASTE_*' -or [string]::IsNullOrWhiteSpace($newUrl) -or $newTok -like 'PASTE_*' -or [string]::IsNullOrWhiteSpace($newTok)) {
        Write-Output 'ERROR: both a URL and a token are required. Nothing was saved.'
        Close-Prompt
        exit 2
    }
    if ($newUrl -notmatch '^https://') {
        Write-Output 'ERROR: MSI URL must start with https://. Nothing was saved.'
        Close-Prompt
        exit 2
    }
    $text = Get-Content $scriptPath -Raw
    $text = Set-ScriptDefault $text 'Token' $newTok
    $text = Set-ScriptDefault $text 'MsiUrl' $newUrl
    $text = Set-SavedNotice $text $true
    Set-Content -Path $scriptPath -Value $text -Encoding UTF8 -NoNewline
    $newTok = $null
    Write-Output "Saved URL and token to $scriptPath"
    Write-Output 'REMINDER: this script now contains your Action1 MSI URL and installation token in plain text.'
    Write-Output 'Copy it to secure storage if you need it again, then delete it from this machine'
    Write-Output '(or run it with -ClearSaved). Do not share it or commit it to a repo.'
    Close-Prompt
    exit 0
}

New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
$stamp  = Get-Date -Format 'yyyyMMdd_HHmmss'
$Msi    = Join-Path $WorkDir 'action1_agent.msi'
$MsiLog = Join-Path $WorkDir "msi_$stamp.log"
$Tx     = Join-Path $WorkDir "run_$stamp.txt"
Start-Transcript -Path $Tx -Force | Out-Null

$exit = 0
$prompted = $false
$saved = $false
try {
    $svc = Get-Service | Where-Object { $_.Name -like 'A1Agent*' -or $_.DisplayName -like '*Action1*' }
    if ($svc -and -not $Force) {
        Write-Output "Action1 agent already installed: $($svc.Name) ($($svc.Status)). Use -Force to reinstall."
    }
    else {
        if ($scriptHasSaved -and ($MsiUrl -notlike 'PASTE_*') -and ($Token -notlike 'PASTE_*')) {
            Write-Output 'Using the URL and token saved in this script.'
        }
        if ([string]::IsNullOrWhiteSpace($MsiUrl) -or $MsiUrl -like 'PASTE_*') {
            $MsiUrl = Read-Host 'Enter the Action1 agent MSI URL'
            $prompted = $true
        }
        if ([string]::IsNullOrWhiteSpace($Token) -or $Token -like 'PASTE_*') {
            $Token = ConvertTo-PlainText (Read-Host 'Enter the Action1 installation token' -AsSecureString)
            $prompted = $true
        }
        if ([string]::IsNullOrWhiteSpace($Token) -or [string]::IsNullOrWhiteSpace($MsiUrl)) {
            $exit = 2
            throw 'Token and MSI URL are required.'
        }
        if ($MsiUrl -notmatch '^https://') {
            $exit = 2
            throw 'MSI URL must start with https://'
        }

        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Write-Output 'Downloading agent MSI...'
        Invoke-WebRequest -Uri $MsiUrl -OutFile $Msi -UseBasicParsing

        Write-Output 'Installing agent...'
        $msiArgs = "/i `"$Msi`" /quiet /qn /norestart INSTALLATION_TOKEN=$Token /l*v `"$MsiLog`""
        $p = Start-Process -FilePath msiexec.exe -ArgumentList $msiArgs -Wait -PassThru
        $exit = $p.ExitCode
        Write-Output "msiexec exit code: $exit"

        if (Test-Path $MsiLog) {
            (Get-Content $MsiLog -Raw) -replace [regex]::Escape($Token), '***TOKEN***' | Set-Content $MsiLog
        }

        if ($exit -notin 0, 3010) { throw "msiexec failed with exit code $exit" }

        Start-Sleep -Seconds 15
        $svc = Get-Service | Where-Object { $_.Name -like 'A1Agent*' -or $_.DisplayName -like '*Action1*' }
        if ($svc) { Write-Output "Service: $($svc.Name) - $($svc.Status)" }
        else { Write-Warning 'Install finished but no Action1 service was found.'; $exit = 1 }

        if ($exit -in 0, 3010 -and $prompted -and -not $scriptHasSaved -and $scriptPath -and [Environment]::UserInteractive) {
            $ans = Read-Host 'Save the URL and token into this script so you do not have to retype them? (y/N)'
            if ($ans -match '^(y|yes)$') {
                try {
                    $text = Get-Content $scriptPath -Raw
                    $text = Set-ScriptDefault $text 'Token' $Token
                    $text = Set-ScriptDefault $text 'MsiUrl' $MsiUrl
                    $text = Set-SavedNotice $text $true
                    Set-Content -Path $scriptPath -Value $text -Encoding UTF8 -NoNewline
                    $saved = $true
                    Write-Output "Saved to $scriptPath"
                }
                catch {
                    Write-Warning "Could not save to the script: $($_.Exception.Message)"
                }
            }
        }
    }
}
catch {
    Write-Output "ERROR: $($_.Exception.Message)"
    if ($exit -eq 0) { $exit = 1 }
}
finally {
    Remove-Item $Msi -Force -ErrorAction SilentlyContinue
    Stop-Transcript | Out-Null
    $Token = $null
}

if ($scriptHasSaved -or $saved) {
    Write-Output ''
    Write-Output 'REMINDER: this script contains your Action1 MSI URL and installation token in plain text.'
    Write-Output 'Copy it to secure storage if you need it again, then delete it from this machine'
    Write-Output '(or run it with -ClearSaved). Do not share it or commit it to a repo.'
}
Close-Prompt
exit $exit
