# relays/cloudflare/Wrangler.ps1 - the hosted relay's tooling: the pinned wrangler, installed OUTSIDE the
# repository, the config it is run with, a local `wrangler dev` for the suites, and every run of it.
#
# THE TOOLS LIVE OUTSIDE THE TREE. package.json and package-lock.json here pin wrangler (a development
# tool: the Worker itself loads no package). They are installed by `npm ci` into
# %LOCALAPPDATA%\horde\tools\wrangler-<first 12 hex of the lock's SHA-256>, never into this folder: a
# node_modules in the tree would be read by test/test-host-names.ps1's scan of every file (it reads the
# disk, not git), carry binaries no rule allows, and be copied into every mutation run's throwaway tree.
# A new lock is a new folder, so two checkouts on two locks never share one. The install is made in a
# folder of its own and renamed into place, so two suites installing at once cannot leave half of one;
# --ignore-scripts, because nothing in the lock needs an install script to run (measured 2026-10-11:
# wrangler 4.149.0 ran dev and its runtime with none) and a script is code run at install time.
#
# WHERE IT IS DEPLOYED: wrangler.json's vars hold the shipped relay's origin and the path Google sign-in
# returns to; a home that hosts its own relay names its origin in the setting relayOrigin (Settings.ps1,
# Get-HordeCloudflareRelayDeployment, the one answer). The production config is written with that
# answer's Worker name and origin (-Deployment); a test config with the dev's own (-Origin). The Worker
# reads the origin as a binding.
#
# THE CONFIG IT RUNS WITH IS WRITTEN, NOT USED IN PLACE. wrangler.json beside this file is the one
# production config; New-HordeCloudflareRelayConfig writes a copy into a work folder outside the tree,
# with main, base_dir and the app's folder made absolute, so wrangler's own scratch (.wrangler) lands
# there too. A test run adds test-bindings.json's bindings with a fresh random token, points the
# Worker's origin at the dev's own port (worker/site.js: what sign-in redirects to and machine
# signatures cover), and may add a suite's own vars (the fake provider, a test client, an allowlist, the
# test limits: worker/limits.js);
# a production copy REFUSES a config that holds any HORDE_RELAY_TEST_ binding anywhere (worker/auth.js,
# THE TEST AUTHENTICATOR; worker/oidc.js, THE TEST PROVIDER).
#
# NOTHING IS SENT TO CLOUDFLARE BY A LOCAL RUN. Every run here sets: CLOUDFLARE_CF_FETCH_ENABLED=false
# (a local dev otherwise fetches a request-metadata file from workers.cloudflare.com: measured
# 2026-10-11, it timed out against it), WRANGLER_SEND_METRICS=false and WRANGLER_SEND_ERROR_REPORTS=false
# (and send_metrics false in the config), DO_NOT_TRACK=1, and the local explorer and observability off
# (X_LOCAL_EXPLORER, X_LOCAL_OBSERVABILITY: the second would keep a local copy of every request). Its
# logs and its registry of dev sessions go into the work folder. Only `deploy` and `secret put`, run by
# the deploy, ever reach Cloudflare, with the founder's own wrangler login.
#
# Runs on Windows PowerShell 5.1 and PowerShell 7 alike. No Set-StrictMode here: dot-sourced.

. (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) "core\Tristate.ps1")

$script:HordeCloudflareRelayFolder = $PSScriptRoot
$script:HordeCloudflareRelayTestBinding = "HORDE_RELAY_TEST_AUTH"
# Every test-only binding starts so (test-bindings.json); none may be in the production config.
$script:HordeCloudflareRelayTestPrefix = "HORDE_RELAY_TEST_"
# How long a local dev may take to answer its first request. Measured 2026-10-11: 1.6 s on this box.
$script:HordeCloudflareRelayDevReadyMs = 60000

function Get-HordeCloudflareRelayRepoRoot { return (Split-Path -Parent (Split-Path -Parent $script:HordeCloudflareRelayFolder)) }

function Find-HordeCloudflareRelayNode {
    # node's full path, or "" when it is not on PATH.
    $c = @(Get-Command -Name "node" -CommandType Application -ErrorAction SilentlyContinue)
    if ($c.Count -eq 0) { return "" }
    return "" + $c[0].Source
}

function Get-HordeCloudflareRelayLockHash {
    # The first 12 hex of the lock's SHA-256, its line ends made LF first, so a CRLF checkout and an LF
    # one name the same folder.
    $text = [System.IO.File]::ReadAllText((Join-Path $script:HordeCloudflareRelayFolder "package-lock.json"), [System.Text.Encoding]::UTF8).Replace("`r`n", "`n")
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $h = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($text)) } finally { $sha.Dispose() }
    return ((($h | Select-Object -First 6) | ForEach-Object { $_.ToString("x2") }) -join "")
}

function Get-HordeCloudflareRelayToolsHome {
    # Where this lock's tools are installed. -Base replaces %LOCALAPPDATA%\horde\tools (a suite's own).
    param([string]$Base = "")
    if ($Base -eq "") { $Base = Join-Path $env:LOCALAPPDATA "horde\tools" }
    return (Join-Path $Base ("wrangler-" + (Get-HordeCloudflareRelayLockHash)))
}

function Get-HordeCloudflareRelayWranglerScript {
    # The pinned wrangler's command line, under -ToolsHome.
    param([Parameter(Mandatory = $true)][string]$ToolsHome)
    return (Join-Path $ToolsHome "node_modules\wrangler\wrangler-dist\cli.js")
}

function Get-HordeCloudflareRelayQuietEnv {
    # The environment every wrangler run here gets (header, NOTHING IS SENT TO CLOUDFLARE).
    param([Parameter(Mandatory = $true)][string]$Work)
    return @{
        CLOUDFLARE_CF_FETCH_ENABLED = "false"; WRANGLER_SEND_METRICS = "false"; WRANGLER_SEND_ERROR_REPORTS = "false"
        DO_NOT_TRACK = "1"; X_LOCAL_EXPLORER = "false"; X_LOCAL_OBSERVABILITY = "false"
        WRANGLER_LOG_PATH = (Join-Path $Work "logs"); WRANGLER_REGISTRY_PATH = (Join-Path $Work "registry")
        WRANGLER_HIDE_BANNER = "true"; NO_COLOR = "1"; CI = "true"
    }
}

function Start-HordeCloudflareRelayProcessNoMark {
    # Start -Info so that nothing at all has been written to the child's input yet: the process, or $null
    # (the child stopped already) when its input would begin with a byte order mark.
    #
    # WHY. Windows PowerShell 5.1's Process.Start (.NET Framework) makes the child's input writer with
    # [Console]::InputEncoding and AutoFlush on, and turning AutoFlush on writes that encoding's preamble
    # AT ONCE - before the caller can reach the base stream. Under a console whose input code page is
    # 65001 that is EF BB BF. Measured 2026-10-14: `horde relay deploy` from such a console stored all
    # three Worker secrets with EF BB BF in front, and Google answered invalid_client to every new
    # sign-in; a probe giving node "AB" read 239,187,191,65,66 under 5.1, and 65,66 under PowerShell 7
    # (whose Process strips the preamble itself).
    #
    # So, for the moment of the start only, the input encoding is made UTF-8 WITHOUT a preamble, and the
    # one it was is put back. The console's input code page is the console's, shared with every process
    # attached to it, so it is touched only when its encoding has a preamble, and for the start alone.
    # Where it cannot be set (no console), the writer's encoding is checked instead: a preamble there
    # means it was already sent, so the child is stopped before anything else reaches it.
    param([Parameter(Mandatory = $true)][System.Diagnostics.ProcessStartInfo]$Info)
    $saved = $null
    if ($Info.RedirectStandardInput) {
        try {
            $current = [Console]::InputEncoding
            if ($current.GetPreamble().Length -gt 0) { [Console]::InputEncoding = New-Object System.Text.UTF8Encoding -ArgumentList $false; $saved = $current }
        } catch { $saved = $null }
    }
    try { $p = [System.Diagnostics.Process]::Start($Info) }
    finally { if ($null -ne $saved) { try { [Console]::InputEncoding = $saved } catch { } } }
    if ($Info.RedirectStandardInput -and $p.StandardInput.Encoding.GetPreamble().Length -gt 0) {
        try { $p.Kill() } catch { }
        $null = $p.WaitForExit(10000)
        $p.Dispose()
        return $null
    }
    return $p
}

function Invoke-HordeCloudflareRelayNode {
    # Run node with -ArgList; -StdIn, when given, is written as ASCII bytes and the input closed, so a
    # secret travels in the pipe and never in the arguments. { code; out; err; timedOut }. Only the
    # process this function started is ever stopped.
    param([Parameter(Mandatory = $true)][string]$Node, [string[]]$ArgList = @(), [hashtable]$Env = @{},
        [Parameter(Mandatory = $true)][string]$WorkDir, [AllowEmptyString()][string]$StdIn = "", [int]$TimeoutSeconds = 600)
    $quoted = @($ArgList | ForEach-Object { if ($_ -eq "" -or $_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } })
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Node
    $psi.Arguments = ($quoted -join " ")
    $psi.WorkingDirectory = $WorkDir
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    foreach ($k in @($Env.Keys)) { $psi.EnvironmentVariables[$k] = "" + $Env[$k] }
    $p = Start-HordeCloudflareRelayProcessNoMark -Info $psi
    if ($null -eq $p) { return [pscustomobject]@{ code = -1; out = ""; err = "node was stopped before anything was written to it: its input would have begun with a byte order mark"; timedOut = $false } }
    try {
        $outTask = $p.StandardOutput.ReadToEndAsync()
        $errTask = $p.StandardError.ReadToEndAsync()
        # The bytes are written to the base stream, so the value itself is ASCII whatever the writer's
        # encoding; the mark the writer may already have sent is Start-...NoMark's to prevent.
        $in = $p.StandardInput.BaseStream
        if ($StdIn -ne "") { $b = [System.Text.Encoding]::ASCII.GetBytes($StdIn); $in.Write($b, 0, $b.Length); $in.Flush() }
        $in.Close()
        $timedOut = -not $p.WaitForExit($TimeoutSeconds * 1000)
        if ($timedOut) { try { $p.Kill() } catch { }; $null = $p.WaitForExit(10000) }
        $p.WaitForExit()
        return [pscustomobject]@{ code = $p.ExitCode; out = $outTask.Result; err = $errTask.Result; timedOut = $timedOut }
    } finally { $p.Dispose() }
}

function Install-HordeCloudflareRelayTools {
    # The pinned tools, installed when they are not: known { home; script } or unknown with the reason.
    param([string]$Base = "")
    $node = Find-HordeCloudflareRelayNode
    if ($node -eq "") { return (New-HordeUnknown -Reason "node is not installed here (wrangler needs node 22 or later)") }
    $toolsHome = Get-HordeCloudflareRelayToolsHome -Base $Base
    $script = Get-HordeCloudflareRelayWranglerScript -ToolsHome $toolsHome
    if (Test-Path -LiteralPath $script -PathType Leaf) { return (New-HordeKnown -Value ([pscustomobject]@{ home = $toolsHome; script = $script })) }
    $npm = Join-Path (Split-Path -Parent $node) "node_modules\npm\bin\npm-cli.js"
    if (-not (Test-Path -LiteralPath $npm -PathType Leaf)) { return (New-HordeUnknown -Reason ("npm is not beside node (" + $npm + ")")) }
    $staging = $toolsHome + ".installing-" + [guid]::NewGuid().ToString("N").Substring(0, 8)
    [void][System.IO.Directory]::CreateDirectory($staging)
    try {
        foreach ($f in @("package.json", "package-lock.json")) { [System.IO.File]::Copy((Join-Path $script:HordeCloudflareRelayFolder $f), (Join-Path $staging $f)) }
        $r = Invoke-HordeCloudflareRelayNode -Node $node -ArgList @($npm, "ci", "--ignore-scripts", "--no-audit", "--no-fund") -WorkDir $staging -TimeoutSeconds 600
        if ($r.code -ne 0 -or $r.timedOut) {
            $tail = (@(("" + $r.err).Trim() -split "`n" | Select-Object -Last 3) -join " ")
            return (New-HordeUnknown -Reason ("npm ci of the pinned wrangler failed (exit " + $r.code + "): " + $tail))
        }
        try { [System.IO.Directory]::Move($staging, $toolsHome) } catch { if (-not (Test-Path -LiteralPath $script -PathType Leaf)) { throw } }
    } finally { if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue } }
    if (-not (Test-Path -LiteralPath $script -PathType Leaf)) { return (New-HordeUnknown -Reason ("the pinned wrangler is not at " + $script + " after its install")) }
    return (New-HordeKnown -Value ([pscustomobject]@{ home = $toolsHome; script = $script }))
}

function Test-HordeCloudflareRelayHasTestBinding {
    # Does this config text name a test binding (HORDE_RELAY_TEST_...) anywhere at all - in vars, in an
    # env section, in a comment? Matched as text, so no shape of config can hide it.
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)
    return ($Text.IndexOf($script:HordeCloudflareRelayTestPrefix, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
}

function New-HordeCloudflareRelayConfig {
    # Write the config wrangler runs with into -Out (a folder outside the tree): wrangler.json with main,
    # base_dir and assets.directory absolute, the app's files at -Site. -TestToken adds the test binding
    # (test runs only). -CommittedTestBinding adds test-bindings.json exactly as committed, placeholder
    # and all: only for the suite that shows the Worker refuses the placeholder. With either, -Origin
    # (http to this machine) replaces HORDE_RELAY_ORIGIN and -ExtraVars adds a suite's own vars over the rest.
    # A production config takes -Deployment instead (Get-HordeCloudflareRelayDeployment's { name; origin }):
    # the Worker's name and HORDE_RELAY_ORIGIN are the home's, and without it nothing is written.
    # Known: the config's path. Unknown when wrangler.json holds a test binding, the token is too short
    # to count, the origin is not this machine's, or a production config has no deployment.
    param([Parameter(Mandatory = $true)][string]$Out, [Parameter(Mandatory = $true)][string]$Site, [string]$TestToken = "", [switch]$CommittedTestBinding,
        [string]$Origin = "", [hashtable]$ExtraVars = @{}, $Deployment = $null)
    $text = [System.IO.File]::ReadAllText((Join-Path $script:HordeCloudflareRelayFolder "wrangler.json"), [System.Text.Encoding]::UTF8)
    if (Test-HordeCloudflareRelayHasTestBinding -Text $text) { return (New-HordeUnknown -Reason ("wrangler.json names a " + $script:HordeCloudflareRelayTestPrefix + " binding: the production config must never carry the test binding, nor any other test-only one")) }
    $isTest = $TestToken -ne "" -or $CommittedTestBinding
    if (-not $isTest -and ($Origin -ne "" -or $ExtraVars.Count -gt 0)) { return (New-HordeUnknown -Reason "-Origin and -ExtraVars are for a test config only") }
    if ($isTest -and $null -ne $Deployment) { return (New-HordeUnknown -Reason "-Deployment is for a production config only") }
    if (-not $isTest -and ($null -eq $Deployment -or ("" + $Deployment.name) -cnotmatch '\A[a-z0-9][a-z0-9-]{0,62}\z' -or ("" + $Deployment.origin) -cnotmatch '\Ahttps://')) { return (New-HordeUnknown -Reason "a production config needs a deployment: Get-HordeCloudflareRelayDeployment's Worker name and https origin") }
    if ($Origin -ne "" -and $Origin -cnotmatch '\Ahttp://127\.0\.0\.1:[0-9]{1,5}\z') { return (New-HordeUnknown -Reason "a test origin is http://127.0.0.1:<port>") }
    $cfg = $text | ConvertFrom-Json
    $slash = { param([string]$p) ([System.IO.Path]::GetFullPath($p)) -replace '\\', '/' }
    $cfg.main = & $slash (Join-Path $script:HordeCloudflareRelayFolder $cfg.main)
    $cfg.base_dir = & $slash (Get-HordeCloudflareRelayRepoRoot)
    $cfg.assets.directory = & $slash $Site
    if ($isTest) {
        if (-not $CommittedTestBinding -and $TestToken -cnotmatch '\A[0-9a-f]{32,}\z') { return (New-HordeUnknown -Reason "a test token is 32 or more lower-case hex digits") }
        $overlay = [System.IO.File]::ReadAllText((Join-Path $script:HordeCloudflareRelayFolder "test-bindings.json"), [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $vars = [ordered]@{}
        if ($null -ne $cfg.PSObject.Properties["vars"]) { foreach ($p in $cfg.vars.PSObject.Properties) { $vars[$p.Name] = $p.Value } }
        foreach ($p in $overlay.vars.PSObject.Properties) { $vars[$p.Name] = $p.Value }
        if (-not $CommittedTestBinding) { $vars[$script:HordeCloudflareRelayTestBinding] = $TestToken }
        if ($Origin -ne "") { $vars["HORDE_RELAY_ORIGIN"] = $Origin }
        foreach ($k in @($ExtraVars.Keys)) { $vars[$k] = $ExtraVars[$k] }
        $cfg | Add-Member -NotePropertyName vars -NotePropertyValue ([pscustomobject]$vars) -Force
    } else {
        $cfg.name = "" + $Deployment.name
        $cfg.vars | Add-Member -NotePropertyName HORDE_RELAY_ORIGIN -NotePropertyValue ("" + $Deployment.origin) -Force
    }
    [void][System.IO.Directory]::CreateDirectory($Out)
    $path = Join-Path $Out "wrangler.json"
    [System.IO.File]::WriteAllText($path, ($cfg | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding -ArgumentList $false))
    return (New-HordeKnown -Value $path)
}

function Get-HordeCloudflareRelayFreePort {
    # A port no one listens on now, from the system's own choice. Another process may take it before
    # wrangler does; the start then fails, and says so.
    $l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
    $l.Start()
    try { return ([System.Net.IPEndPoint]$l.LocalEndpoint).Port } finally { $l.Stop() }
}

function New-HordeCloudflareRelayToken {
    # 32 random bytes as 64 lower-case hex digits.
    $b = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($b) } finally { $rng.Dispose() }
    return (($b | ForEach-Object { $_.ToString("x2") }) -join "")
}

function Start-HordeCloudflareRelayDev {
    # A local `wrangler dev` of the Worker with the test binding, serving the app's files at -Site, its
    # state and scratch in -Work: known { process; origin; token; work } once it answers, or unknown.
    # Stop it with Stop-HordeCloudflareRelayDev; if the caller dies first, it ends with it (dev-host.cjs).
    # -CommittedTestBinding runs it with test-bindings.json's placeholder instead of a token (Config);
    # -ExtraVars adds a suite's own (Config). Its origin is its own port's, written in as the Worker's.
    param([Parameter(Mandatory = $true)][string]$Work, [Parameter(Mandatory = $true)][string]$Site, [Parameter(Mandatory = $true)][string]$Script, [switch]$CommittedTestBinding,
        [hashtable]$ExtraVars = @{})
    $node = Find-HordeCloudflareRelayNode
    if ($node -eq "") { return (New-HordeUnknown -Reason "node is not installed here") }
    $token = New-HordeCloudflareRelayToken
    $port = Get-HordeCloudflareRelayFreePort
    $origin = "http://127.0.0.1:" + $port
    if ($CommittedTestBinding) { $cfg = New-HordeCloudflareRelayConfig -Out (Join-Path $Work "config") -Site $Site -CommittedTestBinding -Origin $origin -ExtraVars $ExtraVars }
    else { $cfg = New-HordeCloudflareRelayConfig -Out (Join-Path $Work "config") -Site $Site -TestToken $token -Origin $origin -ExtraVars $ExtraVars }
    if ($cfg.state -cne "known") { return $cfg }
    $inspector = Get-HordeCloudflareRelayFreePort
    $argv = @((Join-Path $script:HordeCloudflareRelayFolder "dev-host.cjs"), $Script, "dev", "--config", $cfg.value, "--ip", "127.0.0.1", "--port", "$port",
        "--inspector-port", "$inspector", "--persist-to", (Join-Path $Work "state"), "--show-interactive-dev-session=false")
    $quoted = @($argv | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } })
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $node
    $psi.Arguments = ($quoted -join " ")
    $psi.WorkingDirectory = $Work
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    # Its words are read as they come (a full pipe would stop it) and kept for the reason of a failed
    # start; nothing of them reaches the suite's own output.
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $quiet = Get-HordeCloudflareRelayQuietEnv -Work $Work
    foreach ($k in @($quiet.Keys)) { $psi.EnvironmentVariables[$k] = $quiet[$k] }
    $p = [System.Diagnostics.Process]::Start($psi)
    $dev = [pscustomobject]@{ process = $p; origin = $origin; token = $token; work = $Work; out = $p.StandardOutput.ReadToEndAsync(); err = $p.StandardError.ReadToEndAsync() }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    Add-Type -AssemblyName System.Net.Http
    $http = New-Object System.Net.Http.HttpClient
    $http.Timeout = [TimeSpan]::FromSeconds(5)
    try {
        while ($clock.ElapsedMilliseconds -lt $script:HordeCloudflareRelayDevReadyMs) {
            if ($p.HasExited) {
                $said = (@(("" + $dev.out.Result + $dev.err.Result).Trim() -split "`n" | Select-Object -Last 6) -join " | ")
                return (New-HordeUnknown -Reason ("wrangler dev ended with exit " + $p.ExitCode + " before it answered: " + $said))
            }
            try {
                $r = $http.GetAsync($origin + "/v1/").GetAwaiter().GetResult()
                $code = [int]$r.StatusCode
                $r.Dispose()
                # 401 is the Worker itself answering: nobody vouched for that request, as it should be.
                if ($code -eq 401) { return (New-HordeKnown -Value $dev) }
            } catch { }
            Start-Sleep -Milliseconds 200
        }
    } finally { $http.Dispose() }
    Stop-HordeCloudflareRelayDev -Dev $dev
    return (New-HordeUnknown -Reason ("wrangler dev did not answer within " + $script:HordeCloudflareRelayDevReadyMs + " ms"))
}

function Get-HordeCloudflareRelayChildren {
    # The processes below a process we started, as handles (a handle cannot be mistaken for a process that
    # reused the id): the dev host's runtime and its helpers. Found by parent id, never by name.
    param([int]$RootId)
    $found = @()
    try {
        $all = @(Get-CimInstance -ClassName Win32_Process -Property ProcessId, ParentProcessId, CreationDate)
        # A child is born after its parent: one older than the root is a reused parent id, not a child.
        # A second of slack, for the two clocks' rounding.
        $born = $null
        try { $born = [System.Diagnostics.Process]::GetProcessById($RootId).StartTime.AddSeconds(-1) } catch { }
        $queue = New-Object System.Collections.Queue
        $queue.Enqueue($RootId)
        $seen = @{}
        while ($queue.Count -gt 0) {
            $parent = [int]$queue.Dequeue()
            foreach ($c in @($all | Where-Object { [int]$_.ParentProcessId -eq $parent })) {
                $id = [int]$c.ProcessId
                if ($seen.ContainsKey($id)) { continue }
                if ($null -ne $born -and $null -ne $c.CreationDate -and ([datetime]$c.CreationDate) -lt $born) { continue }
                $seen[$id] = $true
                $queue.Enqueue($id)
                try { $found += [System.Diagnostics.Process]::GetProcessById($id) } catch { }
            }
        }
    } catch { }
    return $found
}

function Stop-HordeCloudflareRelayDev {
    # End a dev this file started: close its input (dev-host.cjs then exits, and the runtime with it),
    # and kill that one process, by the handle held, if it has not gone within 10 s. Then wait, up to
    # 15 s by one clock, for the children it had when we began (T-0619): the runtime ends a moment AFTER
    # its host (measured 2026-12-13: one workerd alive 47 ms after this returned, on a box twice as slow
    # at process start as a day before), still holding files in the dev's folder. Children are only
    # waited for, never ended.
    param($Dev)
    if ($null -eq $Dev -or $null -eq $Dev.process) { return }
    $p = $Dev.process
    $kids = @()
    try {
        if (-not $p.HasExited) {
            $kids = @(Get-HordeCloudflareRelayChildren -RootId $p.Id)
            try { $p.StandardInput.BaseStream.Close() } catch { }
            if (-not $p.WaitForExit(10000)) { try { $p.Kill() } catch { }; $null = $p.WaitForExit(10000) }
        }
    } finally { $p.Dispose() }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    foreach ($k in $kids) {
        try {
            $left = 15000 - [int]$clock.ElapsedMilliseconds
            if ($left -gt 0 -and -not $k.HasExited) { $null = $k.WaitForExit($left) }
        } catch { } finally { try { $k.Dispose() } catch { } }
    }
}

function Test-HordeCloudflareRelayWorkPath {
    # True for a suite's own folder only: a direct child of the temp folder whose name is horde-cf-<what>-...
    # (T-0619: a recursive forced removal must never be aimed at anything else, whatever a caller passes).
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    try {
        $full = [System.IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
        $parent = [System.IO.Path]::GetDirectoryName($full)
        $leaf = [System.IO.Path]::GetFileName($full)
    } catch { return $false }
    if ($null -eq $parent -or $leaf -cnotmatch '^horde-cf-[a-z-]+-') { return $false }
    foreach ($t in @([System.IO.Path]::GetTempPath(), $env:TEMP)) {
        if ([string]::IsNullOrWhiteSpace($t)) { continue }
        try { if ([string]::Equals($parent, [System.IO.Path]::GetFullPath($t).TrimEnd('\', '/'), [System.StringComparison]::OrdinalIgnoreCase)) { return $true } } catch { }
    }
    return $false
}

function Remove-HordeCloudflareRelayWork {
    # Remove a suite's own folder under the temp folder (see Test-HordeCloudflareRelayWorkPath; any other path
    # is refused, nothing touched): known when it is gone, else unknown with what still held it. A child of
    # the dev (or a virus scanner) may keep a file open for a moment after the dev is stopped, so a single
    # removal is not enough (T-0619); this retries for up to -WaitMs by a monotonic clock, 100 ms apart.
    param([Parameter(Mandatory = $true)][string]$Path, [int]$WaitMs = 15000)
    if (-not (Test-HordeCloudflareRelayWorkPath -Path $Path)) { return (New-HordeUnknown -Reason "refused: not a horde-cf-<name>- folder directly under the temp folder") }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $last = ""
    while ($true) {
        if (-not (Test-Path -LiteralPath $Path)) { return (New-HordeKnown -Value $Path) }
        try { Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop } catch { $last = $_.Exception.Message }
        if (-not (Test-Path -LiteralPath $Path)) { return (New-HordeKnown -Value $Path) }
        if ($clock.ElapsedMilliseconds -ge $WaitMs) { break }
        Start-Sleep -Milliseconds 100
    }
    # "The directory is not empty" names nobody: say which files are left.
    $left = @(Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue | Select-Object -First 3 | ForEach-Object { $_.FullName })
    return (New-HordeUnknown -Reason ("the folder is still there after " + $WaitMs + " ms: " + $last + $(if ($left.Count -gt 0) { " (left: " + ($left -join ", ") + ")" } else { "" })))
}
