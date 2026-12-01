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
  remove them. Saved values are plain text unless you run -Protect, which
  encrypts them with a passphrase (AES-256, PBKDF2). A protected copy asks for
  the passphrase when it needs the values; -Unprotect restores plain text.
  You can also save an organization/tenant name (always plain text, not a
  secret); when set, a prominent banner showing it appears at the top of every
  run so you know which tenant the script belongs to.
  Use any saved copy only inside your organization, protect the file, and
  delete it from machines where it is not needed.
.PARAMETER Token
  Action1 installation token.
.PARAMETER MsiUrl
  Agent MSI URL from the Action1 console (Agents > Install agent).
.PARAMETER OrgName
  Organization/tenant name shown in the banner. Saved by -SetSaved / -Protect.
.PARAMETER Force
  Reinstall even if an agent is already present.
.PARAMETER SetSaved
  Add or update the URL/token/organization saved in this script (plain text),
  then exit. Leave a prompt blank to keep the current saved value.
.PARAMETER ClearSaved
  Remove any saved or protected URL/token and the organization name.
.PARAMETER Protect
  Encrypt the saved URL/token with a passphrase, then exit. If nothing is saved
  yet, prompts for the URL and token first.
.PARAMETER Unprotect
  Decrypt the protected URL/token back to plain text in this script, then exit.
.PARAMETER Passphrase
  Passphrase for unattended use. Visible in process arguments; prefer the prompt.
.NOTES
  Version: 2026120105 (YYYYMMDDNN, like a DNS serial)
.EXAMPLE
  .\Install-Action1Agent.ps1
.EXAMPLE
  .\Install-Action1Agent.ps1 -MsiUrl 'https://app.<region>.action1.com/agent/<id>/msi' -Token 'xxxx'
.EXAMPLE
  .\Install-Action1Agent.ps1 -SetSaved
.EXAMPLE
  .\Install-Action1Agent.ps1 -Protect
.EXAMPLE
  .\Install-Action1Agent.ps1 -Unprotect
.EXAMPLE
  .\Install-Action1Agent.ps1 -ClearSaved
#>
# --- SAVED-CREDENTIALS-NOTICE: none ---
# --- END NOTICE ---
[CmdletBinding()]
param(
    [string]$Token   = 'PASTE_INSTALLATION_TOKEN_HERE',
    [string]$MsiUrl  = 'PASTE_MSI_URL_HERE',
    [string]$ProtectedData = '',
    [string]$OrgName = '',
    [string]$WorkDir = 'C:\ProgramData\Action1Install',
    [string]$Passphrase,
    [switch]$Force,
    [switch]$SetSaved,
    [switch]$ClearSaved,
    [switch]$Protect,
    [switch]$Unprotect,
    [switch]$Elevated
)

$ErrorActionPreference = 'Stop'
$ScriptVersion = '2026120105'
$KdfIterations = 200000
Write-Output "Install-Action1Agent.ps1 version $ScriptVersion"

function Show-TenantBanner([string]$Org) {
    if ([string]::IsNullOrWhiteSpace($Org)) { return }
    $n = ($Org -replace '[\r\n]', ' ').Trim().ToUpper()
    $spaced = (($n -split ' +') | ForEach-Object { ($_.ToCharArray() -join ' ') }) -join '   '
    $title = '  THIS SCRIPT WILL INSTALL ACTION1 INTO THE FOLLOWING TENANT:'
    $name = "   >>>   $spaced   <<<"
    $width = [Math]::Max(64, [Math]::Max($title.Length, $name.Length) + 4)
    $rule = '=' * $width
    Write-Host ''
    Write-Host $rule -ForegroundColor Yellow
    Write-Host $title -ForegroundColor Yellow
    Write-Host ''
    Write-Host (' ' * $width) -ForegroundColor Black -BackgroundColor Yellow
    Write-Host $name.PadRight($width) -ForegroundColor Black -BackgroundColor Yellow
    Write-Host (' ' * $width) -ForegroundColor Black -BackgroundColor Yellow
    Write-Host ''
    Write-Host $rule -ForegroundColor Yellow
    Write-Host ''
}
Show-TenantBanner $OrgName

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

function Set-SavedNotice([string]$Text, [string]$State, [string]$Org) {
    $d = '---'
    $when = Get-Date -Format 'yyyy-MM-dd HH:mm'
    $orgLine = ''
    if (-not [string]::IsNullOrWhiteSpace($Org)) { $orgLine = '# Organization/tenant: ' + ($Org -replace '[\r\n]', ' ').Trim() + "`n" }
    if ($State -eq 'ACTIVE') {
        $notice = "# $d SAVED-CREDENTIALS-NOTICE: ACTIVE $d`n$orgLine# WARNING: this copy contains an Action1 MSI URL and installation token in PLAIN TEXT (saved $when).`n# Use it only inside your organization and protect this file: restrict access,`n# never commit it to a repo or share it. Delete it from any machine where it is not needed.`n# Run with -Protect to encrypt the values, or -ClearSaved to remove them.`n# $d END NOTICE $d"
    }
    elseif ($State -eq 'PROTECTED') {
        $notice = "# $d SAVED-CREDENTIALS-NOTICE: PROTECTED $d`n$orgLine# NOTICE: this copy contains an ENCRYPTED Action1 MSI URL and installation token (protected $when).`n# A passphrase is required to use it. Keep the passphrase separate from this file and share it only inside your organization.`n# Never commit this file to a repo. Run with -Unprotect to restore plain text, or -ClearSaved to remove the values.`n# $d END NOTICE $d"
    }
    else {
        $notice = "# $d SAVED-CREDENTIALS-NOTICE: none $d`n# $d END NOTICE $d"
    }
    [regex]::Replace($Text, '(?s)# -{3} SAVED-CREDENTIALS-NOTICE:.*?# -{3} END NOTICE -{3}', { param($m) $notice })
}

function Get-Slice([byte[]]$a, [int]$start, [int]$len) {
    $r = New-Object byte[] $len
    [Array]::Copy($a, $start, $r, 0, $len)
    , $r
}

function Get-KeyMaterial([string]$Pass, [byte[]]$salt) {
    $pw = [Text.Encoding]::UTF8.GetBytes($Pass)
    $kdf = [Security.Cryptography.Rfc2898DeriveBytes]::new($pw, $salt, $KdfIterations, [Security.Cryptography.HashAlgorithmName]::SHA256)
    try { , $kdf.GetBytes(64) }
    finally { $kdf.Dispose() }
}

function Protect-Text([string]$Plain, [string]$Pass) {
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    $salt = New-Object byte[] 16
    $iv = New-Object byte[] 16
    $rng.GetBytes($salt)
    $rng.GetBytes($iv)
    $km = Get-KeyMaterial $Pass $salt
    $encKey = Get-Slice $km 0 32
    $macKey = Get-Slice $km 32 32
    $aes = [Security.Cryptography.Aes]::Create()
    $aes.Key = $encKey
    $aes.IV = $iv
    $pt = [Text.Encoding]::UTF8.GetBytes($Plain)
    $ct = $aes.CreateEncryptor().TransformFinalBlock($pt, 0, $pt.Length)
    $ms = New-Object IO.MemoryStream
    $ms.WriteByte(1)
    $ms.Write($salt, 0, 16)
    $ms.Write($iv, 0, 16)
    $ms.Write($ct, 0, $ct.Length)
    $body = $ms.ToArray()
    $mac = [Security.Cryptography.HMACSHA256]::new($macKey).ComputeHash($body)
    $out = New-Object byte[] ($body.Length + 32)
    [Array]::Copy($body, 0, $out, 0, $body.Length)
    [Array]::Copy($mac, 0, $out, $body.Length, 32)
    [Convert]::ToBase64String($out)
}

function Unprotect-Text([string]$Blob, [string]$Pass) {
    $all = [Convert]::FromBase64String($Blob)
    if ($all.Length -lt 81 -or $all[0] -ne 1) { throw 'Protected data is invalid or from a different version.' }
    $n = $all.Length
    $body = Get-Slice $all 0 ($n - 32)
    $mac = Get-Slice $all ($n - 32) 32
    $salt = Get-Slice $all 1 16
    $iv = Get-Slice $all 17 16
    $ct = Get-Slice $all 33 ($n - 65)
    $km = Get-KeyMaterial $Pass $salt
    $encKey = Get-Slice $km 0 32
    $macKey = Get-Slice $km 32 32
    $calc = [Security.Cryptography.HMACSHA256]::new($macKey).ComputeHash($body)
    $diff = 0
    for ($i = 0; $i -lt 32; $i++) { $diff = $diff -bor ($calc[$i] -bxor $mac[$i]) }
    if ($diff -ne 0) { throw 'Wrong passphrase, or the protected data was altered.' }
    $aes = [Security.Cryptography.Aes]::Create()
    $aes.Key = $encKey
    $aes.IV = $iv
    $pt = $aes.CreateDecryptor().TransformFinalBlock($ct, 0, $ct.Length)
    [Text.Encoding]::UTF8.GetString($pt)
}

function Get-Passphrase([bool]$Confirm) {
    if (-not [string]::IsNullOrEmpty($Passphrase)) { return $Passphrase }
    $p = ConvertTo-PlainText (Read-Host 'Enter passphrase' -AsSecureString)
    if ($Confirm) {
        if ($p.Length -lt 8) { throw 'Passphrase must be at least 8 characters.' }
        $p2 = ConvertTo-PlainText (Read-Host 'Re-enter passphrase' -AsSecureString)
        if ($p -cne $p2) { throw 'Passphrases do not match.' }
    }
    $p
}

$scriptPath = $PSCommandPath
$hasBlob = -not [string]::IsNullOrWhiteSpace($ProtectedData)
$scriptHasSaved = $false
if ($scriptPath -and (Test-Path $scriptPath)) {
    $scriptHasSaved = [bool]((Get-Content $scriptPath -Raw) -match '(?m)^# -{3} SAVED-CREDENTIALS-NOTICE: (ACTIVE|PROTECTED)')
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
    $text = Set-ScriptDefault $text 'ProtectedData' ''
    $text = Set-ScriptDefault $text 'OrgName' ''
    $text = Set-SavedNotice $text 'none' ''
    Set-Content -Path $scriptPath -Value $text -Encoding UTF8 -NoNewline
    Write-Output 'Saved and protected URL/token and the organization name removed from this script.'
    Close-Prompt
    exit 0
}

if ($SetSaved) {
    if (-not $scriptPath) {
        Write-Output 'ERROR: -SetSaved needs the script to be saved as a file.'
        Close-Prompt
        exit 1
    }
    if ($hasBlob) {
        Write-Output 'ERROR: this script holds protected values. Run -Unprotect first (or -ClearSaved). Nothing was saved.'
        Close-Prompt
        exit 2
    }
    $curUrl = $MsiUrl
    $curTok = $Token
    $haveUrl = $curUrl -notlike 'PASTE_*' -and -not [string]::IsNullOrWhiteSpace($curUrl)
    $haveTok = $curTok -notlike 'PASTE_*' -and -not [string]::IsNullOrWhiteSpace($curTok)
    $haveOrg = -not [string]::IsNullOrWhiteSpace($OrgName)
    $newUrl = $curUrl
    $newTok = $curTok
    $newOrg = $OrgName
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
    if (-not $PSBoundParameters.ContainsKey('OrgName')) {
        $hint = if ($haveOrg) { " (blank = keep current: $OrgName)" } else { ' (optional but recommended, shown in a banner at the top of each run)' }
        $in = Read-Host "Enter the organization/tenant name$hint"
        if (-not [string]::IsNullOrWhiteSpace($in)) { $newOrg = ($in -replace '[\r\n]', ' ').Trim() }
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
    $text = Set-ScriptDefault $text 'OrgName' $newOrg
    $text = Set-SavedNotice $text 'ACTIVE' $newOrg
    Set-Content -Path $scriptPath -Value $text -Encoding UTF8 -NoNewline
    $newTok = $null
    Write-Output "Saved URL and token to $scriptPath"
    if ([string]::IsNullOrWhiteSpace($newOrg)) { Write-Output 'No organization/tenant name saved. Run -SetSaved again to add one.' }
    else { Write-Output "Organization/tenant: $newOrg" }
    Write-Output 'REMINDER: this script now contains your Action1 MSI URL and installation token in plain text.'
    Write-Output 'Run it with -Protect to encrypt them with a passphrase before sharing the script.'
    Write-Output 'Copy it to secure storage if you need it again, then delete it from this machine'
    Write-Output '(or run it with -ClearSaved). Do not share it or commit it to a repo.'
    Close-Prompt
    exit 0
}

if ($Protect) {
    try {
        if (-not $scriptPath) { throw '-Protect needs the script to be saved as a file.' }
        if ($hasBlob) { throw 'This script is already protected. Run -Unprotect first to change the values.' }
        $url = $MsiUrl
        $tok = $Token
        $org = $OrgName
        if ([string]::IsNullOrWhiteSpace($url) -or $url -like 'PASTE_*') { $url = (Read-Host 'Enter the Action1 agent MSI URL').Trim() }
        if ([string]::IsNullOrWhiteSpace($tok) -or $tok -like 'PASTE_*') { $tok = (ConvertTo-PlainText (Read-Host 'Enter the Action1 installation token' -AsSecureString)).Trim() }
        if ([string]::IsNullOrWhiteSpace($org) -and -not $PSBoundParameters.ContainsKey('OrgName')) {
            $in = Read-Host 'Enter the organization/tenant name (optional, shown in a banner at the top of each run)'
            if (-not [string]::IsNullOrWhiteSpace($in)) { $org = ($in -replace '[\r\n]', ' ').Trim() }
        }
        if ([string]::IsNullOrWhiteSpace($url) -or [string]::IsNullOrWhiteSpace($tok)) { throw 'Both a URL and a token are required.' }
        if ($url -notmatch '^https://') { throw 'MSI URL must start with https://' }
        $pw = Get-Passphrase $true
        $blob = Protect-Text "$url`n$tok" $pw
        $text = Get-Content $scriptPath -Raw
        $text = Set-ScriptDefault $text 'Token' 'PASTE_INSTALLATION_TOKEN_HERE'
        $text = Set-ScriptDefault $text 'MsiUrl' 'PASTE_MSI_URL_HERE'
        $text = Set-ScriptDefault $text 'ProtectedData' $blob
        $text = Set-ScriptDefault $text 'OrgName' $org
        $text = Set-SavedNotice $text 'PROTECTED' $org
        Set-Content -Path $scriptPath -Value $text -Encoding UTF8 -NoNewline
        $tok = $null
        $pw = $null
        Write-Output "URL and token encrypted and saved to $scriptPath"
        if (-not [string]::IsNullOrWhiteSpace($org)) { Write-Output "Organization/tenant (plain text, shown in the banner): $org" }
        Write-Output 'Share the passphrase separately from this file. Running the script will ask for it.'
        Close-Prompt
        exit 0
    }
    catch {
        Write-Output "ERROR: $($_.Exception.Message) Nothing was changed."
        Close-Prompt
        exit 1
    }
}

if ($Unprotect) {
    try {
        if (-not $scriptPath) { throw '-Unprotect needs the script to be saved as a file.' }
        if (-not $hasBlob) { throw 'This script has no protected values.' }
        $pw = Get-Passphrase $false
        $plain = Unprotect-Text $ProtectedData $pw
        $parts = $plain -split "`n", 2
        $text = Get-Content $scriptPath -Raw
        $text = Set-ScriptDefault $text 'MsiUrl' $parts[0]
        $text = Set-ScriptDefault $text 'Token' $parts[1]
        $text = Set-ScriptDefault $text 'ProtectedData' ''
        $text = Set-SavedNotice $text 'ACTIVE' $OrgName
        Set-Content -Path $scriptPath -Value $text -Encoding UTF8 -NoNewline
        $plain = $null
        $pw = $null
        Write-Output "URL and token decrypted to plain text in $scriptPath"
        Write-Output 'REMINDER: the values are readable again. Run -Protect before sharing this script.'
        Close-Prompt
        exit 0
    }
    catch {
        Write-Output "ERROR: $($_.Exception.Message) Nothing was changed."
        Close-Prompt
        exit 1
    }
}

New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
$stamp  = Get-Date -Format 'yyyyMMdd_HHmmss'
$Msi    = Join-Path $WorkDir 'action1_agent.msi'
$MsiLog = Join-Path $WorkDir "msi_$stamp.log"
$Tx     = Join-Path $WorkDir "run_$stamp.txt"
Start-Transcript -Path $Tx -Force | Out-Null
if (-not [string]::IsNullOrWhiteSpace($OrgName)) { Write-Output "Organization/tenant (saved in script): $OrgName" }

$exit = 0
$prompted = $false
$saved = $false
try {
    $svc = Get-Service | Where-Object { $_.Name -like 'A1Agent*' -or $_.DisplayName -like '*Action1*' }
    if ($svc -and -not $Force) {
        Write-Output "Action1 agent already installed: $($svc.Name) ($($svc.Status)). Use -Force to reinstall."
    }
    else {
        if ($hasBlob -and -not $PSBoundParameters.ContainsKey('MsiUrl') -and -not $PSBoundParameters.ContainsKey('Token')) {
            Write-Output 'This script holds a protected URL and token.'
            $tries = 0
            while ($true) {
                $tries++
                try {
                    $pw = Get-Passphrase $false
                    $plain = Unprotect-Text $ProtectedData $pw
                    break
                }
                catch {
                    if ($PSBoundParameters.ContainsKey('Passphrase') -or $tries -ge 3) { throw }
                    Write-Output "$($_.Exception.Message) Try again."
                }
            }
            $parts = $plain -split "`n", 2
            $MsiUrl = $parts[0]
            $Token = $parts[1]
            $plain = $null
            $pw = $null
        }
        elseif ($scriptHasSaved -and ($MsiUrl -notlike 'PASTE_*') -and ($Token -notlike 'PASTE_*')) {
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
                    $orgToSave = $OrgName
                    if ([string]::IsNullOrWhiteSpace($orgToSave)) {
                        $in = Read-Host 'Organization/tenant name for this saved copy (optional, shown in a banner at the top of each run)'
                        if (-not [string]::IsNullOrWhiteSpace($in)) { $orgToSave = ($in -replace '[\r\n]', ' ').Trim() }
                    }
                    $text = Get-Content $scriptPath -Raw
                    $text = Set-ScriptDefault $text 'Token' $Token
                    $text = Set-ScriptDefault $text 'MsiUrl' $MsiUrl
                    $text = Set-ScriptDefault $text 'OrgName' $orgToSave
                    $text = Set-SavedNotice $text 'ACTIVE' $orgToSave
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

if ($hasBlob) {
    Write-Output ''
    Write-Output 'REMINDER: this script holds an encrypted URL and token. Keep the passphrase separate from the file,'
    Write-Output 'and delete the script from this machine if it is not needed.'
}
elseif ($scriptHasSaved -or $saved) {
    Write-Output ''
    Write-Output 'REMINDER: this script contains your Action1 MSI URL and installation token in plain text.'
    Write-Output 'Run it with -Protect to encrypt them with a passphrase before sharing it.'
    Write-Output 'Copy it to secure storage if you need it again, then delete it from this machine'
    Write-Output '(or run it with -ClearSaved). Do not share it or commit it to a repo.'
}
Close-Prompt
exit $exit
