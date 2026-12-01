#requires -Version 7
<#
.SYNOPSIS
  Points this Windows machine at the inkwell repo. Safe to re-run.

.DESCRIPTION
  1. Sets the user environment variable INKWELL to this folder.
  2. Moves aside a user-scope PSReadLine that is older than the one bundled with
     PowerShell (an old copy there shadows the bundled one and breaks predictions).
  3. Adds a three-line shim to $PROFILE that loads pwsh/profile.ps1, and comments
     out the legacy oh-my-posh / posh-git module lines.
  4. Adds the Ink schemes to Windows Terminal and sets the scheme and the corner
     wash as profile defaults.
  Every file it edits is backed up next to the original first.

.PARAMETER Tools
  Also install the missing command-line tools with winget (eza, fzf, zoxide, bat)
  and the PSFzf module.

.PARAMETER ClaudeCode
  Also point Claude Code's status line at claude/ink.claude.omp.json (the Ink strip
  with model, 5-hour usage and context). Replaces any status line already configured
  in ~/.claude/settings.json; the old one is kept in the backup and printed.

.PARAMETER Codex
  Also draw the Ink strip as Codex's status line. Registers codex/ink-statusline.mjs
  as a status line provider in $CODEX_HOME/config.toml (or ~/.codex/config.toml) and
  turns on Codex's "Custom status line" experiment. Needs Codex 0.171 or later and
  Node.js on PATH.

.PARAMETER Font
  Font face to set as the Windows Terminal default, e.g. 'JetBrainsMono Nerd Font'.
  Left alone when omitted.

.PARAMETER WashOpacity
  Strength of the corner wash, 0 to 1.

.PARAMETER ProfilePath
.PARAMETER SettingsPath
.PARAMETER ClaudeSettingsPath
.PARAMETER CodexConfigPath
  For trying the installer against copies. When -ProfilePath is given, steps 1 and 2
  and -Tools are skipped. With -Codex, also supply -CodexConfigPath.

.EXAMPLE
  ./install.ps1 -WhatIf      # show what would change
  ./install.ps1 -Tools       # install everything
  ./install.ps1 -ClaudeCode  # add the Claude Code status line
  ./install.ps1 -Codex       # add the Codex status line
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Tools,
    [switch]$SkipTerminal,
    [Alias('Claude')][switch]$ClaudeCode,
    [switch]$Codex,
    [string]$Font,
    [ValidateRange(0, 1)][double]$WashOpacity = 0.4,
    [string]$ProfilePath = $PROFILE,
    [string[]]$SettingsPath,
    [string]$ClaudeSettingsPath = (Join-Path $HOME '.claude/settings.json'),
    [string]$CodexConfigPath = (Join-Path $(if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }) 'config.toml')
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$live = -not $PSBoundParameters.ContainsKey('ProfilePath')
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
if ($Codex -and -not $live -and -not $PSBoundParameters.ContainsKey('CodexConfigPath')) {
    throw 'With -ProfilePath and -Codex, also supply -CodexConfigPath to avoid editing your live Codex config.'
}

function Backup-File([string]$Path) {
    $backup = "$Path.inkwell-$stamp.bak"
    Copy-Item -LiteralPath $Path -Destination $backup
    Write-Host "  backup  $backup"
}

# --- 1. INKWELL -----------------------------------------------------------
if ($live) {
    Write-Host 'INKWELL'
    if ([Environment]::GetEnvironmentVariable('INKWELL', 'User') -eq $root) {
        Write-Host "  ok      already $root"
    } elseif ($PSCmdlet.ShouldProcess('user environment', "set INKWELL=$root")) {
        [Environment]::SetEnvironmentVariable('INKWELL', $root, 'User')
        $env:INKWELL = $root
        Write-Host "  set     $root"
    }
}

# --- 2. stale PSReadLine --------------------------------------------------------
if ($live) {
    Write-Host 'PSReadLine'
    $all = @(Get-Module -ListAvailable PSReadLine)
    $bundled = $all | Where-Object { $_.ModuleBase.StartsWith($PSHOME, 'OrdinalIgnoreCase') } |
        Sort-Object Version -Descending | Select-Object -First 1
    $userModules = Join-Path (Split-Path $PROFILE.CurrentUserAllHosts) 'Modules'
    $stale = @($all | Where-Object {
            $bundled -and $_.Version -lt $bundled.Version -and
            $_.ModuleBase.StartsWith($userModules, 'OrdinalIgnoreCase')
        })
    if (-not $stale) { Write-Host '  ok      nothing shadows the bundled module' }
    foreach ($module in $stale) {
        $target = Join-Path (Split-Path $userModules) "inkwell-backup\PSReadLine-$($module.Version)"
        if ($PSCmdlet.ShouldProcess($module.ModuleBase, "move aside (older than bundled $($bundled.Version)) to $target")) {
            try {
                New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
                Move-Item -LiteralPath $module.ModuleBase -Destination $target
                $parent = Split-Path $module.ModuleBase
                if (-not (Get-ChildItem -LiteralPath $parent -Force)) { Remove-Item -LiteralPath $parent }
                Write-Host "  moved   PSReadLine $($module.Version) to $target"
            } catch {
                Write-Warning "Could not move $($module.ModuleBase): $($_.Exception.Message)"
                Write-Warning 'It is probably loaded by an open PowerShell window. Close them all, then from cmd.exe run:  pwsh -NoProfile -NonInteractive -File install.ps1'
            }
        }
    }
}

# --- 3. profile shim ------------------------------------------------------------
Write-Host "Profile  $ProfilePath"
$begin = '# >>> inkwell >>>'
$end = '# <<< inkwell <<<'
$shim = @(
    $begin
    'if ($env:INKWELL -and (Test-Path "$env:INKWELL/pwsh/profile.ps1")) { . "$env:INKWELL/pwsh/profile.ps1" }'
    $end
)
$existing = if (Test-Path -LiteralPath $ProfilePath) { @(Get-Content -LiteralPath $ProfilePath) } else { @() }
$kept = [System.Collections.Generic.List[string]]::new()
$inBlock = $false
$disabled = 0
foreach ($line in $existing) {
    if ($line.Trim() -eq $begin) { $inBlock = $true; continue }
    if ($line.Trim() -eq $end) { $inBlock = $false; continue }
    if ($inBlock) { continue }
    if ($line -match '^\s*(Import-Module\s+(oh-my-posh|posh-git)\b|Set-(Theme|PoshPrompt)\b)') {
        $kept.Add("# disabled by inkwell: $($line.Trim())")
        $disabled++
    } else {
        $kept.Add($line)
    }
}
while ($kept.Count -and -not $kept[$kept.Count - 1].Trim()) { $kept.RemoveAt($kept.Count - 1) }
$updated = @($kept) + $(if ($kept.Count) { '' }) + $shim
if (($updated -join "`n") -eq ($existing -join "`n")) {
    Write-Host '  ok      shim already in place'
} elseif ($PSCmdlet.ShouldProcess($ProfilePath, "add the inkwell shim, comment out $disabled legacy prompt line(s)")) {
    if ($existing) { Backup-File $ProfilePath } else { New-Item -ItemType Directory -Force (Split-Path $ProfilePath) | Out-Null }
    Set-Content -LiteralPath $ProfilePath -Value $updated
    Write-Host "  wrote   shim added, $disabled legacy line(s) commented out"
}

# --- 4. Windows Terminal --------------------------------------------------------
if (-not $SkipTerminal) {
    if (-not $SettingsPath) {
        $SettingsPath = @(
            "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json"
            "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json"
            "$env:LOCALAPPDATA\Microsoft\Windows Terminal\settings.json"
        ) | Where-Object { Test-Path -LiteralPath $_ }
    }
    $schemes = @(Get-Content -Raw (Join-Path $root 'terminal\schemes.json') | ConvertFrom-Json -AsHashtable)
    $names = $schemes.name
    foreach ($path in $SettingsPath) {
        Write-Host "Terminal $path"
        $before = Get-Content -Raw -LiteralPath $path
        $json = $before | ConvertFrom-Json -AsHashtable
        if ($json.profiles -isnot [System.Collections.IDictionary]) {
            Write-Warning '  profiles is not in the { defaults, list } form; skipped. Open Settings once in Windows Terminal and re-run.'
            continue
        }
        $json.schemes = @(@($json.schemes) | Where-Object { $_ -and $_.name -notin $names }) + $schemes
        if ($json.profiles.defaults -isnot [System.Collections.IDictionary]) { $json.profiles.defaults = [ordered]@{} }
        $defaults = $json.profiles.defaults
        $defaults.colorScheme = [ordered]@{ dark = 'Ink Parchment'; light = 'Ink Paper' }
        $defaults.backgroundImage = Join-Path $root 'terminal\wash.png'
        $defaults.backgroundImageAlignment = 'bottomRight'
        $defaults.backgroundImageStretchMode = 'none'
        $defaults.backgroundImageOpacity = $WashOpacity
        if ($Font) {
            if ($defaults.font -isnot [System.Collections.IDictionary]) { $defaults.font = [ordered]@{} }
            $defaults.font.face = $Font
        }
        $after = $json | ConvertTo-Json -Depth 32
        if ($after.Trim() -eq $before.Trim()) {
            Write-Host '  ok      already applied'
        } elseif ($PSCmdlet.ShouldProcess($path, 'add Ink Parchment and Ink Paper, set scheme and corner wash as defaults')) {
            Backup-File $path
            Set-Content -LiteralPath $path -Value $after
            Write-Host "  wrote   schemes, defaults (wash opacity $WashOpacity)"
        }
    }
}

# --- 5. tools ---------------------------------------------------------------------
$wanted = [ordered]@{
    'oh-my-posh' = 'JanDeDobbeleer.OhMyPosh'
    'eza'        = 'eza-community.eza'
    'fzf'        = 'junegunn.fzf'
    'zoxide'     = 'ajeetdsouza.zoxide'
    'bat'        = 'sharkdp.bat'
}
$missing = @($wanted.Keys | Where-Object { -not (Get-Command $_ -ErrorAction Ignore) })
$needPsFzf = -not (Get-Module -ListAvailable PSFzf)
Write-Host 'Tools'
if ($Tools -and $live -and ($missing -or $needPsFzf)) {
    foreach ($name in $missing) {
        if ($PSCmdlet.ShouldProcess($wanted[$name], 'winget install')) {
            winget install --id $wanted[$name] --exact --source winget --accept-package-agreements --accept-source-agreements
        }
    }
    if ($needPsFzf -and $PSCmdlet.ShouldProcess('PSFzf', 'Install-Module -Scope CurrentUser')) {
        Install-Module PSFzf -Scope CurrentUser -Force
    }
} elseif ($missing -or $needPsFzf) {
    $list = @($missing) + $(if ($needPsFzf) { 'PSFzf (module)' })
    Write-Host "  missing $($list -join ', ')"
    Write-Host '          The profile works without them; run ./install.ps1 -Tools to add them.'
} else {
    Write-Host '  ok      everything is installed'
}

# --- 6. Claude Code status line (opt-in) ------------------------------------------
if ($ClaudeCode) {
    Write-Host "Claude   $ClaudeSettingsPath"
    $theme = (Join-Path $root 'claude/ink.claude.omp.json') -replace '\\', '/'
    # The theme needs a recent oh-my-posh (the `claude` command plus its usage and effort
    # fields), so try each copy on PATH against sample session data and use one that renders.
    $sample = @{
        cwd            = $root
        session_id     = 'inkwell-probe'
        model          = @{ id = 'probe'; display_name = 'Probe' }
        workspace      = @{ current_dir = $root; project_dir = $root }
        version        = '0'
        cost           = @{ total_cost_usd = 0; total_duration_ms = 0; total_api_duration_ms = 0; total_lines_added = 0; total_lines_removed = 0 }
        context_window = @{ total_input_tokens = 1; total_output_tokens = 1; context_window_size = 200000; used_percentage = 10; remaining_percentage = 90 }
        effort         = @{ level = 'high' }
        rate_limits    = @{ five_hour = @{ used_percentage = 10; resets_at = 0 }; seven_day = @{ used_percentage = 10; resets_at = 0 } }
    } | ConvertTo-Json -Depth 5 -Compress
    $copies = @(Get-Command oh-my-posh -All -CommandType Application -ErrorAction Ignore | ForEach-Object { $_.Source })
    $capable = $copies | Where-Object {
        $rendered = ($sample | & $_ claude --config $theme --plain 2>$null) -join ''
        $LASTEXITCODE -eq 0 -and $rendered -match 'Probe' -and $rendered -notmatch 'unable to create text'
    } | Select-Object -First 1
    if (-not $capable) {
        Write-Warning 'No oh-my-posh on PATH can render the Claude Code theme yet; it needs a newer release.'
        Write-Warning 'Run:  winget upgrade JanDeDobbeleer.OhMyPosh   then:  ./install.ps1 -ClaudeCode'
        foreach ($copy in $copies) { Write-Host "          found $(& $copy version)  $copy" }
    } else {
        $exe = 'oh-my-posh'
        if ($capable -ne $copies[0]) {
            # An older copy comes first on PATH, so name the newer one outright.
            $exe = $capable -replace '\\', '/'
            Write-Host "  note    $($copies[0]) is older and comes first on PATH; using $capable"
        }
        $quote = { param($text) if ($text -match '\s') { "`"$text`"" } else { $text } }
        $command = "$(& $quote $exe) claude --config $(& $quote $theme)"
        $settings = if (Test-Path -LiteralPath $ClaudeSettingsPath) {
            Get-Content -Raw -LiteralPath $ClaudeSettingsPath | ConvertFrom-Json -AsHashtable
        } else { [ordered]@{} }
        $previous = if ($settings.statusLine -is [System.Collections.IDictionary]) { $settings.statusLine.command }
        if ($previous -eq $command) {
            Write-Host '  ok      status line already set'
        } elseif ($PSCmdlet.ShouldProcess($ClaudeSettingsPath, "set statusLine to: $command")) {
            if (Test-Path -LiteralPath $ClaudeSettingsPath) { Backup-File $ClaudeSettingsPath }
            else { New-Item -ItemType Directory -Force (Split-Path $ClaudeSettingsPath) | Out-Null }
            $settings.statusLine = [ordered]@{ type = 'command'; command = $command; padding = 0 }
            Set-Content -LiteralPath $ClaudeSettingsPath -Value ($settings | ConvertTo-Json -Depth 32)
            Write-Host "  wrote   $command"
            if ($previous) { Write-Host "          replaced: $previous" }
        }
    }
}

# --- 7. Codex status line (opt-in) -----------------------------------------------
if ($Codex) {
    $CodexConfigPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($CodexConfigPath)
    Write-Host "Codex    $CodexConfigPath"
    $provider = (Join-Path $root 'codex/ink-statusline.mjs') -replace '\\', '/'
    $node = Get-Command node -CommandType Application -ErrorAction Ignore | Select-Object -First 1
    $codexExe = Get-Command codex -CommandType Application -ErrorAction Ignore | Select-Object -First 1
    if (-not $codexExe) {
        # The ChatGPT extension for VS Code ships its own Codex; borrow its config editor.
        $extCodex = Get-ChildItem (Join-Path $HOME '.vscode/extensions') -Directory -Filter 'openai.chatgpt-*' -ErrorAction Ignore |
            Sort-Object LastWriteTime -Descending |
            ForEach-Object { Get-ChildItem (Join-Path $_.FullName 'bin') -Recurse -Filter 'codex.exe' -ErrorAction Ignore } |
            Select-Object -First 1
        if ($extCodex) { $codexExe = Get-Command $extCodex.FullName -CommandType Application }
    }
    # Draw the strip from sample data first, so a broken provider never reaches Codex.
    $sample = if ($node) { (& $node.Source $provider --sample 2>$null) -join '' }
    if (-not $node) {
        Write-Warning 'Node.js is not on PATH; the Codex status line runs on it. Install Node, then re-run ./install.ps1 -Codex.'
    } elseif ($LASTEXITCODE -ne 0 -or $sample -notmatch 'gpt') {
        Write-Warning "The provider failed to draw sample data with $($node.Source) ($(& $node.Source --version)). Node 18 or later is needed."
    } elseif (-not $codexExe) {
        Write-Warning 'Codex is not on PATH; install Codex 0.171 or later, then re-run ./install.ps1 -Codex.'
    } else {
        Write-Host "  sample  $sample"
        # Codex starts MCP servers with a trimmed environment, so name node outright.
        $nodePath = $node.Source -replace '\\', '/'
        . (Join-Path $root 'codex/status-line.ps1')
        $exists = Test-Path -LiteralPath $CodexConfigPath
        $before = if ($exists) { [IO.File]::ReadAllText($CodexConfigPath) } else { '' }
        $after = Get-CodexStatusLineConfig -Content $before -Executable $codexExe.Source -Node $nodePath -Provider $provider
        if ($after -ceq $before) {
            Write-Host '  ok      status line already set'
        } elseif ($PSCmdlet.ShouldProcess($CodexConfigPath, "register the Ink strip provider ($nodePath $provider) and turn on the Custom status line experiment")) {
            # Do not overwrite a change made while Codex was preparing the edit.
            if ((Test-Path -LiteralPath $CodexConfigPath) -ne $exists -or
                ($exists -and [IO.File]::ReadAllText($CodexConfigPath) -cne $before)) {
                throw 'Codex config changed during installation; re-run to use the latest contents.'
            }
            if ($exists) { Backup-File $CodexConfigPath }
            else { New-Item -ItemType Directory -Force (Split-Path $CodexConfigPath) | Out-Null }
            [IO.File]::WriteAllText($CodexConfigPath, $after)
            Write-Host '  wrote   Ink strip provider; restart Codex and start a new conversation to see it'
        }
    }
}

Write-Host ''
Write-Host $(if ($WhatIfPreference) { 'Nothing was changed (-WhatIf).' } else { 'Done. Open a new terminal tab to see it.' })
