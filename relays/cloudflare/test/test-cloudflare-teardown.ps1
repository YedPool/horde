# DOES TEARING DOWN THE WORKER'S LOCAL DEV WAIT FOR EVERYTHING THAT STILL HOLDS ITS FOLDER, AND SAY WHAT
# HELD IT WHEN IT NEVER LETS GO?
#
# T-0619. The 12-12 nightly failed test-cloudflare-worker.ps1 on one check, "the suite's folder is gone",
# in both shells, and at the same commit it had passed on: a flake that began when this box got about
# twice as slow at starting processes. Stop-HordeCloudflareRelayDev waited for the dev host (dev-host.cjs)
# only; the Worker runtime (workerd) and its helpers are the host's children and can outlive it by a
# moment, still holding files in the dev's folder, and the suite then ran ONE silent removal.
# Measured 2026-12-13: after Stop returned (32 ms) one workerd was still alive 47 ms later.
# Pinned here, with no wrangler and no network, from holders the suite makes itself:
#   1. Remove-HordeCloudflareRelayWork keeps trying for a bounded time, by a monotonic clock, while a
#      file in the folder is held open and then let go (CONTROL: one plain removal fails meanwhile);
#   2. a holder that never lets go makes it return unknown, in the holder's own words, folder kept;
#   3. Stop-HordeCloudflareRelayDev waits for the children its host left behind (found by parent id
#      before the input is closed, held by handle) and never ends any of them.
# Part 3 needs node; without it that part is skipped, said so, and the suite exits 3, never 0.

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $here))
. (Join-Path $root "test\lib\Suite.ps1")
trap { Register-HordeSuiteError $_; continue }
. (Join-Path $root "relays\Port.ps1")
foreach ($f in @(Get-HordeRelayFiles)) { . $f }
Set-StrictMode -Version Latest

$work = Join-Path ([System.IO.Path]::GetTempPath()) ("horde-cf-teardown-test-" + [guid]::NewGuid().ToString("N").Substring(0, 12))
[void][System.IO.Directory]::CreateDirectory($work)
$holders = New-Object System.Collections.ArrayList

function New-Held {
    # A folder with a file in it that is held open without sharing: { dir; stream }.
    param([string]$Name)
    $dir = Join-Path $work $Name
    [void][System.IO.Directory]::CreateDirectory((Join-Path $dir "state"))
    $fs = New-Object System.IO.FileStream((Join-Path $dir "state\held.sqlite"), [System.IO.FileMode]::Create, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    [void]$holders.Add($fs)
    return [pscustomobject]@{ dir = $dir; stream = $fs }
}

try {
    Write-Host ""
    Write-Host "--- 1. a holder that lets go after a moment ---" -ForegroundColor Cyan
    $h = New-Held "late"
    $plainFailed = $false
    try { Remove-Item -LiteralPath $h.dir -Recurse -Force -ErrorAction Stop } catch { $plainFailed = $true }
    Check ($plainFailed -and (Test-Path -LiteralPath $h.dir)) "CONTROL: one plain removal fails while the file is held, and the folder stays"
    $release = New-Object System.Timers.Timer(2500)
    $release.AutoReset = $false
    $stream = $h.stream
    $null = Register-ObjectEvent -InputObject $release -EventName Elapsed -Action { $Event.MessageData.Dispose() } -MessageData $stream
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $release.Start()
    $r = Remove-HordeCloudflareRelayWork -Path $h.dir -WaitMs 15000
    $took = $clock.ElapsedMilliseconds
    Check ($r.state -ceq "known" -and -not (Test-Path -LiteralPath $h.dir)) ("the folder is removed once the holder lets go (" + $(if ($r.state -ceq "known") { "" } else { $r.reason }) + ")")
    Check ($took -ge 2000 -and $took -lt 12000) ("it waited for the holder, not for the whole bound (" + $took + " ms)")
    $absent = Remove-HordeCloudflareRelayWork -Path $h.dir -WaitMs 1000
    Check ($absent.state -ceq "known") "a folder already gone is removed, trivially"

    Write-Host ""
    Write-Host "--- 2. a holder that never lets go ---" -ForegroundColor Cyan
    $h2 = New-Held "never"
    $clock.Restart()
    $r2 = Remove-HordeCloudflareRelayWork -Path $h2.dir -WaitMs 1500
    $took2 = $clock.ElapsedMilliseconds
    Check ($r2.state -ceq "unknown" -and (Test-Path -LiteralPath $h2.dir)) "the folder is kept and the answer is unknown"
    Check ($took2 -ge 1400 -and $took2 -lt 10000) ("it tried for its bound and no longer (" + $took2 + " ms)")
    Check ($r2.state -ceq "unknown" -and $r2.reason.Contains("held.sqlite")) ("the reason names what held it (" + $(if ($r2.state -ceq "unknown") { $r2.reason } else { "" }) + ")")
    $h2.stream.Dispose()
    $r3 = Remove-HordeCloudflareRelayWork -Path $h2.dir -WaitMs 5000
    Check ($r3.state -ceq "known" -and -not (Test-Path -LiteralPath $h2.dir)) "CONTROL: let go, the same folder is removed"

    Write-Host ""
    Write-Host "--- 3. a stop waits for the children its host left behind ---" -ForegroundColor Cyan
    $node = Find-HordeCloudflareRelayNode
    if ($node -eq "") {
        Write-Host "  [SKIP] node is not installed here: part 3 was NOT RUN" -ForegroundColor Yellow
        Complete-HordeSuite -Success "parts 1 and 2 hold; part 3 was NOT RUN here" -PassCode 3
    }
    $pidFile = Join-Path $work "child.pid"
    $hostJs = Join-Path $work "host.js"
    # The host starts one child that lives 3 s, tells where, and ends when its input ends: like
    # dev-host.cjs, whose runtime child outlives it for a moment. Detached, because libuv puts an
    # undetached child of a node host in a job that ends with the host, at once (measured 2026-12-13).
    $js = 'const cp=require("node:child_process"),fs=require("node:fs");' +
        'const c=cp.spawn(process.execPath,["-e","setTimeout(function(){},3000)"],{stdio:"ignore",detached:true});' +
        'fs.writeFileSync(process.argv[2],String(c.pid));' +
        'process.stdin.on("end",function(){process.exit(0)});process.stdin.resume();'
    [System.IO.File]::WriteAllText($hostJs, $js, (New-Object System.Text.UTF8Encoding -ArgumentList $false))
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $node
    $psi.Arguments = '"' + $hostJs + '" "' + $pidFile + '"'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $clock.Restart()
    while (-not (Test-Path -LiteralPath $pidFile) -and $clock.ElapsedMilliseconds -lt 20000) { Start-Sleep -Milliseconds 50 }
    $childId = 0
    if (Test-Path -LiteralPath $pidFile) { $raw = ([System.IO.File]::ReadAllText($pidFile)).Trim(); if ($raw -match '^\d+$') { $childId = [int]$raw } }
    # The file is written before the child may be listed by its parent; give the listing its moment.
    Start-Sleep -Milliseconds 300
    $child = $null
    if ($childId -gt 0) { try { $child = [System.Diagnostics.Process]::GetProcessById($childId) } catch { } }
    Check ($null -ne $child -and -not $child.HasExited) "CONTROL: the host's child is running before the stop"
    $dev = [pscustomobject]@{ process = $p }
    $clock.Restart()
    Stop-HordeCloudflareRelayDev -Dev $dev
    $stopped = $clock.ElapsedMilliseconds
    $gone = ($null -eq $child) -or $child.HasExited
    Check ($gone) ("by the time the stop returned, the child was gone too (" + $stopped + " ms)")
    Check ($stopped -ge 1500 -and $stopped -lt 14000) ("it waited for the child, within its bound (" + $stopped + " ms)")
    if ($null -ne $child) { $child.Dispose() }
} finally {
    foreach ($fs in @($holders)) { try { $fs.Dispose() } catch { } }
    Get-EventSubscriber -ErrorAction SilentlyContinue | Where-Object { $_.SourceObject -is [System.Timers.Timer] } | Unregister-Event -ErrorAction SilentlyContinue
    if ($work -like "*horde-cf-teardown-test-*" -and (Test-Path -LiteralPath $work)) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}

Complete-HordeSuite -Success "a teardown waits for what holds the dev's folder, and says what held it when nothing lets go"
