<#
.SYNOPSIS
  Silently installs the Action1 RMM agent on a Windows endpoint.
.DESCRIPTION
  Prompts for the installation token and MSI URL if not supplied (or if the
  placeholder is unchanged). Skips machines that already have the agent,
  logs the run, masks the token in logs, and verifies the service afterward.
.PARAMETER Token
  Action1 installation token.
.PARAMETER MsiUrl
  Agent MSI URL from the Action1 console (Agents > Install agent).
.EXAMPLE
  .\Install-Action1Agent.ps1
.EXAMPLE
  .\Install-Action1Agent.ps1 -MsiUrl 'https://app.<region>.action1.com/agent/<id>/msi' -Token 'xxxx'
#>
#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [string]$Token   = 'PASTE_INSTALLATION_TOKEN_HERE',
    [string]$MsiUrl  = 'PASTE_MSI_URL_HERE',
    [string]$WorkDir = 'C:\ProgramData\Action1Install',
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

function ConvertTo-PlainText([securestring]$s) {
    $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
}

if ([string]::IsNullOrWhiteSpace($MsiUrl) -or $MsiUrl -like 'PASTE_*') {
    $MsiUrl = Read-Host 'Enter the Action1 agent MSI URL'
}
if ([string]::IsNullOrWhiteSpace($Token) -or $Token -like 'PASTE_*') {
    $Token = ConvertTo-PlainText (Read-Host 'Enter the Action1 installation token' -AsSecureString)
}
if ([string]::IsNullOrWhiteSpace($Token) -or [string]::IsNullOrWhiteSpace($MsiUrl)) {
    Write-Error 'Token and MSI URL are required.'
    exit 2
}
if ($MsiUrl -notmatch '^https://') {
    Write-Error 'MSI URL must start with https://'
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
    $svc = Get-Service | Where-Object { $_.Name -like '*Action1*' -or $_.DisplayName -like '*Action1*' -or $_.Name -like 'A1Agent*' }
    if ($svc -and -not $Force) {
        Write-Output "Action1 agent already installed: $($svc.Name) ($($svc.Status)). Use -Force to reinstall."
        return
    }

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Write-Output 'Downloading agent MSI...'
    Invoke-WebRequest -Uri $MsiUrl -OutFile $Msi -UseBasicParsing

    Write-Output 'Installing agent...'
    $argList = "/i `"$Msi`" /quiet /qn /norestart INSTALLATION_TOKEN=$Token /l*v `"$MsiLog`""
    $p = Start-Process -FilePath msiexec.exe -ArgumentList $argList -Wait -PassThru
    $exit = $p.ExitCode
    Write-Output "msiexec exit code: $exit"

    if (Test-Path $MsiLog) {
        (Get-Content $MsiLog -Raw) -replace [regex]::Escape($Token), '***TOKEN***' | Set-Content $MsiLog
    }

    if ($exit -notin 0, 3010) { throw "msiexec failed with exit code $exit" }

    Start-Sleep -Seconds 15
    $svc = Get-Service | Where-Object { $_.Name -like '*Action1*' -or $_.DisplayName -like '*Action1*' -or $_.Name -like 'A1Agent*' }
    if ($svc) { Write-Output "Service: $($svc.Name) - $($svc.Status)" }
    else { Write-Warning 'Install finished but no Action1 service was found.'; $exit = 1 }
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
exit $exit
