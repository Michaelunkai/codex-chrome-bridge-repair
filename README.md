# Codex Chrome Bridge Repair

Durable Windows PowerShell repair utility for the Codex Chrome Extension native messaging bridge.

The repair script recreates the Codex Chrome native messaging manifest, writes the matching host config, validates the Windows registry key, removes leading UTF-8 BOM bytes from Chrome JSON profile files when present, and reopens Chrome to the Apify API integration page by default.

## Main Script

```powershell
F:\study\AI_ML\AI_and_Machine_Learning\Artificial_Intelligence\cli\codex\codex-chrome-bridge-repair\Repair-CodexChromeBridge.ps1
```

## Usage

Run the full repair:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "F:\study\AI_ML\AI_and_Machine_Learning\Artificial_Intelligence\cli\codex\codex-chrome-bridge-repair\Repair-CodexChromeBridge.ps1"
```

Dry-run path resolution without changing files or restarting Chrome:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "F:\study\AI_ML\AI_and_Machine_Learning\Artificial_Intelligence\cli\codex\codex-chrome-bridge-repair\Repair-CodexChromeBridge.ps1" -PlanOnly
```

Repair files and registry without closing or reopening Chrome:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "F:\study\AI_ML\AI_and_Machine_Learning\Artificial_Intelligence\cli\codex\codex-chrome-bridge-repair\Repair-CodexChromeBridge.ps1" -SkipChromeRestart
```

Run the packaged verification:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "F:\study\AI_ML\AI_and_Machine_Learning\Artificial_Intelligence\cli\codex\codex-chrome-bridge-repair\scripts\Test-CodexChromeBridgeRepair.ps1"
```

## What This Repairs

- `HKCU\Software\Google\Chrome\NativeMessagingHosts\com.openai.codexextension`
- `%LOCALAPPDATA%\OpenAI\extension\com.openai.codexextension.json`
- `extension-host-config.json` beside the Codex Chrome extension host executable
- Leading UTF-8 BOM bytes in Chrome profile JSON files that break the Codex plugin profile scanner

## Reboot Persistence

The native messaging manifest and registry key are durable across Windows reboots. Chrome control still requires the Codex Chrome Extension to remain installed and enabled in the active Chrome profile.
