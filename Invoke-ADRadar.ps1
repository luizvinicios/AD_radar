<#
.SYNOPSIS
    AD Radar — Ferramenta defensiva e somente leitura para auditoria do Active Directory.
.DESCRIPTION
    Compara dois snapshots do Active Directory e gera um relatorio HTML offline
    com contas inativas, contas sem logon, mudancas em grupos privilegiados e
    contas com senha sem expiracao.
.EXAMPLE
    .\Invoke-ADRadar.ps1 -Mode Demo
.EXAMPLE
    .\Invoke-ADRadar.ps1 -Mode Real -InactiveDaysThreshold 60
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $false)]
    [ValidateSet("Demo", "Real")]
    [string]$Mode = "Demo",

    [Parameter(Mandatory = $false)]
    [int]$InactiveDaysThreshold = 0,

    [Parameter(Mandatory = $false)]
    [string]$ConfigPath = "",

    [Parameter(Mandatory = $false)]
    [string]$ExceptionsPath = "",

    [Parameter(Mandatory = $false)]
    [string]$OutputDir = "",

    [Parameter(Mandatory = $false)]
    [string]$ReportPath = ""
)

$ErrorActionPreference = "Stop"
$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path

. (Join-Path $scriptRoot "src\Collector.ps1")
. (Join-Path $scriptRoot "src\Comparator.ps1")
. (Join-Path $scriptRoot "src\Reporter.ps1")

function Read-JsonFile {
    param([string]$Path)
    $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    return ($raw | ConvertFrom-Json)
}

if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    $OutputDir = Join-Path $scriptRoot "output"
}

# Carrega configuracao
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $localConfig = Join-Path $scriptRoot "config\radar.config.json"
    $exampleConfig = Join-Path $scriptRoot "config\radar.config.example.json"
    $ConfigPath = if (Test-Path $localConfig) { $localConfig } else { $exampleConfig }
}

$config = Read-JsonFile -Path $ConfigPath
$threshold = if ($InactiveDaysThreshold -gt 0) {
    $InactiveDaysThreshold
} elseif ($config.InactiveDaysThreshold) {
    [int]$config.InactiveDaysThreshold
} else {
    90
}
$targetGroups = @($config.PrivilegedGroups)

# Carrega excecoes
$exceptions = @()
if (-not [string]::IsNullOrWhiteSpace($ExceptionsPath)) {
    if (Test-Path $ExceptionsPath) {
        $exceptions = @(Read-JsonFile -Path $ExceptionsPath)
    }
}
elseif ($Mode -eq "Demo") {
    $exampleExPath = Join-Path $scriptRoot "config\exceptions.example.json"
    if (Test-Path $exampleExPath) {
        $exceptions = @(Read-JsonFile -Path $exampleExPath)
    }
}
else {
    $localExPath = Join-Path $scriptRoot "config\exceptions.json"
    if (Test-Path $localExPath) {
        $exceptions = @(Read-JsonFile -Path $localExPath)
    }
}

$previousSnapshot = $null
$currentSnapshot = $null

if ($Mode -eq "Demo") {
    $prevPath = Join-Path $scriptRoot "examples\snapshots\snapshot-previous.json"
    $currPath = Join-Path $scriptRoot "examples\snapshots\snapshot-current.json"
    $previousSnapshot = Read-JsonFile -Path $prevPath
    $currentSnapshot = Read-JsonFile -Path $currPath

    if ([string]::IsNullOrWhiteSpace($ReportPath)) {
        $ReportPath = Join-Path $OutputDir "reports\ad-radar-demo.html"
    }
}
else {
    $snapshotsDir = Join-Path $OutputDir "snapshots"
    if (Test-Path $snapshotsDir) {
        $latestFile = Get-ChildItem -Path $snapshotsDir -Filter "snapshot-*.json" |
            Sort-Object -Property Name -Descending |
            Select-Object -First 1
        if ($latestFile) {
            $previousSnapshot = Read-JsonFile -Path $latestFile.FullName
        }
    }

    $currentSnapshot = Get-ADRadarSnapshot -TargetGroups $targetGroups
    $stamp = [datetime]::UtcNow.ToString("yyyyMMddTHHmmssZ")
    $savedSnapshotPath = Join-Path $snapshotsDir "snapshot-$stamp.json"
    Save-ADRadarSnapshot -Snapshot $currentSnapshot -Path $savedSnapshotPath
    Write-Host "[AD Radar] Snapshot salvo em: $savedSnapshotPath"

    if ([string]::IsNullOrWhiteSpace($ReportPath)) {
        $ReportPath = Join-Path $OutputDir "reports\ad-radar-$stamp.html"
    }
}

$comparison = Compare-ADRadarSnapshots `
    -CurrentSnapshot $currentSnapshot `
    -PreviousSnapshot $previousSnapshot `
    -InactiveDaysThreshold $threshold `
    -Exceptions $exceptions

$html = New-ADRadarHtmlReport -ComparisonResult $comparison -Mode $Mode
Save-ADRadarHtmlReport -HtmlContent $html -Path $ReportPath

Write-Host "[AD Radar] Modo: $Mode"
Write-Host "[AD Radar] Resumo: $($comparison.ChangesSummary)"
Write-Host "[AD Radar] Contas inativas (> $threshold dias): $(@($comparison.InactiveAccounts).Count)"
Write-Host "[AD Radar] Sem logon registrado (antigas): $(@($comparison.NeverLoggedOnAccounts).Count)"
Write-Host "[AD Radar] Senhas sem expiracao (alertas): $(@($comparison.PasswordNeverExpiresAlerts).Count)"
Write-Host "[AD Radar] Relatorio HTML gerado em: $ReportPath"
