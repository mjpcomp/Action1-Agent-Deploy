<#
.SYNOPSIS
  Silently installs the Action1 RMM agent on a Windows endpoint.
.DESCRIPTION
  Re-launches itself elevated (UAC prompt) if not run as Administrator.
  Prompts for the installation token and MSI URL if not supplied (or if the
  placeholder is unchanged). Skips machines that already have the agent,
  logs the run, masks the token in logs, and verifies the service afterward.
.PARAMETER Token
  Action1 installation token.
.PARAMETER MsiUrl
  Agent MSI URL from the Action1 console (Agents > Install agent).
.PARAMETER Force
  Reinstall even if an agent is already present.
.NOTES
  Version: 2026120101 (YYYYMMDDNN, like a DNS serial)
.EXAMPLE
  .\Install-Action1Agent.ps1
.EXAMPLE
  .\Install-Action1Agent.ps1 -MsiUrl 'https://app.<region>.action1.com/agent/<id>/msi' -Token 'xxxx'
#>
[CmdletBinding()]
param(
    [string]$Token   = 'PASTE_INSTALLATION_TOKEN_HERE',
    [string]$MsiUrl  = 'PASTE_MSI_URL_HERE',
    [string]$WorkDir = 'C:\ProgramData\Action1Install',
    [switch]$Force,
    [switch]$Elevated
)

$ErrorActionPreference = 'Stop'
$ScriptVersion = '2026120101'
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

if ([string]::IsNullOrWhiteSpace($MsiUrl) -or $MsiUrl -like 'PASTE_*') {
    $MsiUrl = Read-Host 'Enter the Action1 agent MSI URL'
}
if ([string]::IsNullOrWhiteSpace($Token) -or $Token -like 'PASTE_*') {
    $Token = ConvertTo-PlainText (Read-Host 'Enter the Action1 installation token' -AsSecureString)
}
if ([string]::IsNullOrWhiteSpace($Token) -or [string]::IsNullOrWhiteSpace($MsiUrl)) {
    Write-Output 'ERROR: Token and MSI URL are required.'
    Close-Prompt
    exit 2
}
if ($MsiUrl -notmatch '^https://') {
    Write-Output 'ERROR: MSI URL must start with https://'
    Close-Prompt
    exit 2
}

New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
$stamp  = Get-Date -Format 'yyyyMMdd_HHmmss'
$Msi    = Join-Path $WorkDir 'action1_agent.msi'
$MsiLog = Join-Path $WorkDir "msi_$stamp.log"
$Tx     = Join-Path $WorkDir "run_$stamp.txt"
Start-Transcript -Path $Tx -Force | Out-Null

$exit = 0
try {
    $svc = Get-Service | Where-Object { $_.Name -like 'A1Agent*' -or $_.DisplayName -like '*Action1*' }
    if ($svc -and -not $Force) {
        Write-Output "Action1 agent already installed: $($svc.Name) ($($svc.Status)). Use -Force to reinstall."
    }
    else {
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
    }
}
catch {
    Write-Output "ERROR: $($_.Exception.Message)"
    $exit = 1
}
finally {
    Remove-Item $Msi -Force -ErrorAction SilentlyContinue
    Stop-Transcript | Out-Null
    $Token = $null
}
Close-Prompt
exit $exit
