param(
    [switch]$SkipRuntimeWrite
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$ProjectRoot = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
$RepairScript = Join-Path $ProjectRoot 'Repair-CodexChromeBridge.ps1'
$ManifestPath = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'OpenAI\extension\com.openai.codexextension.json'
$RegExe = Join-Path ([Environment]::GetFolderPath('Windows')) 'System32\reg.exe'

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (!$Condition) {
        throw $Message
    }
}

function Assert-JsonFile {
    param([string]$Path)

    Assert-True (Test-Path -LiteralPath $Path) "Missing JSON file: $Path"
    $raw = [System.IO.File]::ReadAllText($Path, [System.Text.UTF8Encoding]::new($false))
    [void]($raw | ConvertFrom-Json)
}

$null = [scriptblock]::Create([System.IO.File]::ReadAllText($RepairScript))

& "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $RepairScript -PlanOnly
Assert-True ($LASTEXITCODE -eq 0) "PlanOnly failed with exit code $LASTEXITCODE"

if (!$SkipRuntimeWrite) {
    & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $RepairScript -SkipChromeRestart
    Assert-True ($LASTEXITCODE -eq 0) "SkipChromeRestart repair failed with exit code $LASTEXITCODE"
}

$manifest = Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json
$hostPath = $manifest.path
Assert-True (![string]::IsNullOrWhiteSpace($hostPath)) "Manifest path field is empty"
Assert-True (Test-Path -LiteralPath $hostPath) "Manifest host executable is missing: $hostPath"
$configPath = Join-Path (Split-Path -Parent $hostPath) 'extension-host-config.json'

Assert-JsonFile -Path $ManifestPath
Assert-JsonFile -Path $configPath
Assert-True (Test-Path -LiteralPath $RegExe) "Missing reg.exe at $RegExe"

$regOutput = & $RegExe query 'HKCU\Software\Google\Chrome\NativeMessagingHosts\com.openai.codexextension' /ve
Assert-True ($LASTEXITCODE -eq 0) "Registry query failed with exit code $LASTEXITCODE"
Assert-True (($regOutput -join "`n") -like "*$ManifestPath*") "Registry key does not point to $ManifestPath"

Write-Host 'CODEX_CHROME_BRIDGE_REPAIR_TEST_PASS'
