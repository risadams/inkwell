# Use Codex's TOML editor rather than rewriting user settings with regular expressions.
function Get-CodexStatusLineConfig {
    param(
        [AllowEmptyString()][string]$Content,
        [Parameter(Mandatory)][string]$Executable
    )

    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    $scratch = Join-Path $tempRoot "inkwell-codex-$([guid]::NewGuid())"
    $process = $null
    try {
        New-Item -ItemType Directory -Path $scratch | Out-Null
        $start = [Diagnostics.ProcessStartInfo]::new()
        if ([IO.Path]::GetExtension($Executable) -in '.cmd', '.bat') {
            $start.FileName = $env:ComSpec
            $start.Arguments = "/d /s /c `"`"$Executable`" app-server`""
        } else {
            $start.FileName = $Executable
            $start.ArgumentList.Add('app-server')
        }
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $start.RedirectStandardInput = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $start.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
        $start.StandardOutputEncoding = [Text.UTF8Encoding]::new($false)
        $start.Environment['CODEX_HOME'] = $scratch
        $start.WorkingDirectory = $scratch
        $process = [Diagnostics.Process]::Start($start)
        $stderr = $process.StandardError.ReadToEndAsync()

        function Invoke-ConfigRequest($Id, $Method, $Params) {
            $request = @{ id = $Id; method = $Method; params = $Params } | ConvertTo-Json -Depth 16 -Compress
            $process.StandardInput.WriteLine($request)
            $timer = [Diagnostics.Stopwatch]::StartNew()
            while ($timer.ElapsedMilliseconds -lt 30000) {
                $line = $process.StandardOutput.ReadLineAsync()
                $remaining = [Math]::Max(1, 30000 - [int]$timer.ElapsedMilliseconds)
                if (-not $line.Wait($remaining)) { break }
                if ($null -eq $line.Result) { throw "Codex exited before responding to $Method." }
                $response = $line.Result | ConvertFrom-Json -AsHashtable
                if ($response.id -ne $Id) { continue }
                if ($response.error) { throw "Codex $Method failed: $($response.error.message)" }
                return $response.result
            }
            throw "Codex timed out responding to $Method. No user config was changed."
        }

        $null = Invoke-ConfigRequest 1 'initialize' @{ clientInfo = @{ name = 'inkwell'; version = '1' } }
        $process.StandardInput.WriteLine('{"method":"initialized"}')
        # Start with an empty home so user auth commands, MCP servers and project config
        # are not loaded. Only give the TOML editor the original contents after startup.
        $path = Join-Path $scratch 'config.toml'
        [IO.File]::WriteAllText($path, $Content)
        $items = @('current-dir', 'git-branch', 'model-with-reasoning', 'context-used', 'five-hour-limit', 'weekly-limit')
        $edits = @(
            @{ keyPath = 'tui.status_line'; value = $items; mergeStrategy = 'replace' }
            @{ keyPath = 'tui.status_line_use_colors'; value = $true; mergeStrategy = 'replace' }
            @{ keyPath = 'tui.status_line_provider'; value = 'default'; mergeStrategy = 'replace' }
        )
        $null = Invoke-ConfigRequest 2 'config/batchWrite' @{ edits = $edits }
        return [IO.File]::ReadAllText($path)
    } finally {
        if ($process) {
            if (-not $process.HasExited) { $process.Kill($true) }
            $process.WaitForExit()
            $process.Dispose()
        }
        $resolved = [IO.Path]::GetFullPath($scratch)
        if ((Split-Path $resolved) -eq $tempRoot.TrimEnd('\', '/') -and
            (Split-Path $resolved -Leaf) -like 'inkwell-codex-*' -and (Test-Path -LiteralPath $resolved)) {
            Remove-Item -LiteralPath $resolved -Recurse -Force
        }
    }
}
