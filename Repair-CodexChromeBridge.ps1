param(
    [switch]$PlanOnly,
    [switch]$SkipChromeRestart
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

function Write-Step {
    param([string]$Message)
    Write-Host "[CodexChromeRepair] $Message"
}

function Resolve-FirstExistingPath {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Paths,
        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    foreach ($path in $Paths) {
        if ($path -and (Test-Path -LiteralPath $path)) {
            return (Resolve-Path -LiteralPath $path).Path
        }
    }

    throw "Could not find $Name. Checked: $($Paths -join '; ')"
}

function Resolve-CommandPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CommandName,
        [string[]]$FallbackPaths = @()
    )

    $command = Get-Command $CommandName -ErrorAction SilentlyContinue
    if ($command -and $command.Source -and (Test-Path -LiteralPath $command.Source)) {
        return (Resolve-Path -LiteralPath $command.Source).Path
    }

    return Resolve-FirstExistingPath -Paths $FallbackPaths -Name $CommandName
}

function Resolve-WindowsToolPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ToolName
    )

    $windowsDirectory = [Environment]::GetFolderPath('Windows')
    $candidatePaths = @(
        (Join-Path $windowsDirectory "System32\$ToolName"),
        (Join-Path $windowsDirectory "Sysnative\$ToolName")
    )

    $command = Get-Command $ToolName -ErrorAction SilentlyContinue
    if ($command -and $command.Source -and (Test-Path -LiteralPath $command.Source)) {
        $candidatePaths = @($command.Source) + $candidatePaths
    }

    return Resolve-FirstExistingPath -Paths $candidatePaths -Name $ToolName
}

function Resolve-ChromePath {
    $candidatePaths = @(
        (Join-Path ${env:ProgramFiles} 'Google\Chrome\Application\chrome.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
        (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Google\Chrome\Application\chrome.exe')
    ) | Where-Object { $_ }

    $command = Get-Command 'chrome.exe' -ErrorAction SilentlyContinue
    if ($command -and $command.Source -and (Test-Path -LiteralPath $command.Source)) {
        $candidatePaths = @($command.Source) + $candidatePaths
    }

    return Resolve-FirstExistingPath -Paths $candidatePaths -Name 'chrome.exe'
}

function Resolve-CodexChromePluginRoot {
    param([string]$HomePath)

    $chromeCacheRoot = Join-Path $HomePath '.codex\plugins\cache\openai-bundled\chrome'
    $candidatePaths = New-Object System.Collections.Generic.List[string]
    $candidatePaths.Add((Join-Path $chromeCacheRoot 'latest'))

    if (Test-Path -LiteralPath $chromeCacheRoot) {
        Get-ChildItem -LiteralPath $chromeCacheRoot -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne 'latest' } |
            Sort-Object LastWriteTime -Descending |
            ForEach-Object { $candidatePaths.Add($_.FullName) }
    }

    foreach ($candidate in $candidatePaths.ToArray()) {
        if (!$candidate -or !(Test-Path -LiteralPath $candidate)) {
            continue
        }

        $hostPath = Join-Path $candidate 'extension-host\windows\x64\extension-host.exe'
        $browserClientPath = Join-Path $candidate 'scripts\browser-client.mjs'
        if ((Test-Path -LiteralPath $hostPath) -and (Test-Path -LiteralPath $browserClientPath)) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    throw "Could not find a Codex Chrome plugin root containing extension-host.exe and scripts\browser-client.mjs under $chromeCacheRoot"
}

function Write-Utf8NoBomJson {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [object]$Object
    )

    $json = $Object | ConvertTo-Json -Depth 10
    $encoding = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($Path, $json + [Environment]::NewLine, $encoding)
}

function Remove-LeadingUtf8Bom {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$Timestamp
    )

    if (!(Test-Path -LiteralPath $Path)) {
        return $false
    }

    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -le 3) {
        return $false
    }

    $hasBom = $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191
    if (!$hasBom) {
        return $false
    }

    Copy-Item -LiteralPath $Path -Destination "$Path.codex-bomfix-$Timestamp.bak" -Force
    $cleanBytes = New-Object byte[] ($bytes.Length - 3)
    [Array]::Copy($bytes, 3, $cleanBytes, 0, $cleanBytes.Length)
    [System.IO.File]::WriteAllBytes($Path, $cleanBytes)
    return $true
}

function Get-ChromeJsonFiles {
    param([string]$ChromeRoot)

    $files = New-Object System.Collections.Generic.List[string]
    $files.Add((Join-Path $ChromeRoot 'Local State'))

    if (Test-Path -LiteralPath $ChromeRoot) {
        Get-ChildItem -LiteralPath $ChromeRoot -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -eq 'Default' -or $_.Name -match '^Profile \d+$' } |
            ForEach-Object {
                $files.Add((Join-Path $_.FullName 'Preferences'))
                $files.Add((Join-Path $_.FullName 'Secure Preferences'))
            }
    }

    return $files.ToArray()
}

function Stop-ChromeForRepair {
    if ($SkipChromeRestart) {
        Write-Step 'Skipping Chrome restart because -SkipChromeRestart was provided.'
        return
    }

    $chromeProcesses = @(Get-Process chrome -ErrorAction SilentlyContinue)
    if ($chromeProcesses.Count -eq 0) {
        Write-Step 'Chrome is not running.'
        return
    }

    Write-Step "Closing $($chromeProcesses.Count) Chrome process(es)."
    foreach ($process in $chromeProcesses) {
        try {
            [void]$process.CloseMainWindow()
        } catch {
        }
    }

    Start-Sleep -Seconds 3

    $remaining = @(Get-Process chrome -ErrorAction SilentlyContinue)
    if ($remaining.Count -gt 0) {
        Write-Step "Force-stopping $($remaining.Count) remaining Chrome process(es)."
        $remaining | Stop-Process -Force
    }
}

function Test-JsonReadable {
    param([string]$Path)

    if (!(Test-Path -LiteralPath $Path)) {
        return
    }

    try {
        $raw = [System.IO.File]::ReadAllText($Path, [System.Text.UTF8Encoding]::new($false))
        [void]($raw | ConvertFrom-Json)
    } catch {
        throw "JSON validation failed for $Path : $($_.Exception.Message)"
    }
}

try {
    $homePath = [Environment]::GetFolderPath('UserProfile')
    $localAppData = [Environment]::GetFolderPath('LocalApplicationData')
    $timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $apifyUrl = 'https://console.apify.com/account#/integrations'

    $pluginRoot = Resolve-CodexChromePluginRoot -HomePath $homePath
    $extensionHostExe = Resolve-FirstExistingPath -Paths @(
        (Join-Path $pluginRoot 'extension-host\windows\x64\extension-host.exe')
    ) -Name 'Codex Chrome extension host'
    $browserClientPath = Resolve-FirstExistingPath -Paths @(
        (Join-Path $pluginRoot 'scripts\browser-client.mjs')
    ) -Name 'browser-client.mjs'

    $nodePath = Resolve-CommandPath -CommandName 'node.exe' -FallbackPaths @(
        (Join-Path $localAppData 'OpenAI\CodexPatchedMobileSlash\app\resources\node.exe'),
        (Join-Path $localAppData 'OpenAI\Codex\bin\node.exe')
    )
    $codexCliPath = Resolve-CommandPath -CommandName 'codex.exe' -FallbackPaths @(
        (Join-Path $localAppData 'Microsoft\WinGet\Links\codex.exe')
    )
    $nodeReplPath = Resolve-FirstExistingPath -Paths @(
        (Join-Path $localAppData 'OpenAI\Codex\bin\node_repl.exe'),
        (Join-Path $localAppData 'OpenAI\CodexPatchedMobileSlash\app\resources\node_repl.exe'),
        (Join-Path $localAppData 'Packages\OpenAI.Codex_2p2nqsd0c76g0\LocalCache\Local\OpenAI\Codex\bin\node_repl.exe'),
        (Join-Path $homePath '.codex\node_repl')
    ) -Name 'node_repl.exe'

    $manifestDir = Join-Path $localAppData 'OpenAI\extension'
    $manifestPath = Join-Path $manifestDir 'com.openai.codexextension.json'
    $configPath = Join-Path (Split-Path -Parent $extensionHostExe) 'extension-host-config.json'
    $chromeRoot = Join-Path $localAppData 'Google\Chrome\User Data'
    $regExePath = Resolve-WindowsToolPath -ToolName 'reg.exe'
    $chromeExePath = Resolve-ChromePath

    Write-Step "Plugin root: $pluginRoot"
    Write-Step "Extension host: $extensionHostExe"
    Write-Step "Manifest path: $manifestPath"
    Write-Step "Config path: $configPath"
    Write-Step "Registry tool: $regExePath"
    Write-Step "Chrome executable: $chromeExePath"

    if ($PlanOnly) {
        Write-Step 'PlanOnly: paths resolved successfully. No files changed and Chrome was not restarted.'
        exit 0
    }

    Stop-ChromeForRepair

    $fixedBomCount = 0
    foreach ($jsonPath in Get-ChromeJsonFiles -ChromeRoot $chromeRoot) {
        if (Remove-LeadingUtf8Bom -Path $jsonPath -Timestamp $timestamp) {
            $fixedBomCount++
            Write-Step "Removed leading UTF-8 BOM from $jsonPath"
        }
    }
    Write-Step "Chrome JSON BOM repairs: $fixedBomCount"

    New-Item -ItemType Directory -Path $manifestDir -Force | Out-Null

    $manifest = [ordered]@{
        allowed_origins = @('chrome-extension://hehggadaopoacecdllhhajmbjkdcmajg/')
        description = 'Codex chrome native messaging host'
        name = 'com.openai.codexextension'
        path = $extensionHostExe
        type = 'stdio'
    }
    Write-Utf8NoBomJson -Path $manifestPath -Object $manifest

    $config = [ordered]@{
        schemaVersion = 1
        channel = 'prod'
        browserClientPath = $browserClientPath
        codexCliPath = $codexCliPath
        extensionId = 'hehggadaopoacecdllhhajmbjkdcmajg'
        nodePath = $nodePath
        nodeReplPath = $nodeReplPath
        proxyHost = '127.0.0.1'
        proxyPort = 0
    }
    Write-Utf8NoBomJson -Path $configPath -Object $config

    Test-JsonReadable -Path $manifestPath
    Test-JsonReadable -Path $configPath

    $regArgs = @(
        'add',
        'HKCU\Software\Google\Chrome\NativeMessagingHosts\com.openai.codexextension',
        '/ve',
        '/t',
        'REG_SZ',
        '/d',
        $manifestPath,
        '/f'
    )
    & $regExePath @regArgs | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Registry registration failed with exit code $LASTEXITCODE"
    }

    $regQueryOutput = & $regExePath query 'HKCU\Software\Google\Chrome\NativeMessagingHosts\com.openai.codexextension' /ve
    if ($LASTEXITCODE -ne 0 -or (($regQueryOutput -join "`n") -notlike "*$manifestPath*")) {
        throw "Registry validation failed: HKCU native host key does not point to $manifestPath"
    }

    Write-Step 'Native messaging manifest and registry registration repaired.'

    if (!$SkipChromeRestart) {
        Start-Process -FilePath $chromeExePath -ArgumentList $apifyUrl
        Write-Step "Chrome reopened at $apifyUrl"
    }

    Write-Host 'CODEX_CHROME_BRIDGE_REPAIRED'
    Write-Host 'Now return to Codex and ask: retry Chrome now'
    exit 0
} catch {
    Write-Host 'CODEX_CHROME_BRIDGE_REPAIR_FAILED'
    Write-Host $_.Exception.Message
    exit 1
}
