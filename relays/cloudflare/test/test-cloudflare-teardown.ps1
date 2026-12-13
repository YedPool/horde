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
#   3. the removal refuses any path that is not a horde-cf-<name>- folder directly under the temp folder,
#      and touches nothing of it;
#   4. Stop-HordeCloudflareRelayDev waits for the children its host left behind (found by parent id
#      before the input is closed, held by handle) and never ends any of them.
# The holders are let go by a .NET timer on a thread-pool thread (a PowerShell scriptblock cannot run
# there, and an event action waits for the main thread's idle moments): no timing here depends on how
# quickly this suite reaches its next line, only on a release that is already scheduled.
# Part 4 needs node; without it that part is skipped, said so, and the suite exits 3, never 0.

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
$badNames = New-Object System.Collections.ArrayList
Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Threading;
public sealed class HordeTeardownTimers {
    private readonly Timer timer;
    private HordeTeardownTimers(TimerCallback cb, int ms) { timer = new Timer(cb, null, ms, Timeout.Infinite); }
    public static HordeTeardownTimers DisposeAfter(IDisposable what, int ms) { return new HordeTeardownTimers(delegate(object o) { what.Dispose(); }, ms); }
    public static HordeTeardownTimers TouchAfter(string path, int ms) { return new HordeTeardownTimers(delegate(object o) { File.WriteAllText(path, "go"); }, ms); }
}
"@

function New-Held {
    # A folder with a file in it that is held open without sharing: { dir; stream }.
    param([string]$Name)
    # Directly under the temp folder with a suite-folder name: the removal refuses anything else.
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("horde-cf-teardown-held-" + $Name + "-" + [guid]::NewGuid().ToString("N").Substring(0, 12))
    [void]$badNames.Add($dir)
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
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $release = [HordeTeardownTimers]::DisposeAfter($h.stream, 2500)
    $r = Remove-HordeCloudflareRelayWork -Path $h.dir -WaitMs 15000
    $took = $clock.ElapsedMilliseconds
    Check ($r.state -ceq "known" -and -not (Test-Path -LiteralPath $h.dir)) ("the folder is removed once the holder lets go (" + $(if ($r.state -ceq "known") { "" } else { $r.reason }) + ")")
    Check ($took -ge 2000 -and $took -lt 14000) ("it waited for the holder, not for the whole bound (" + $took + " ms)")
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
    Check ($r2.state -ceq "unknown" -and $r2.reason -match 'after 1500 ms: \S' -and $r2.reason.Contains("held.sqlite") -and $r2.reason.Contains("(left: ")) ("the reason carries the system's own words, names what held it, and lists the files left (" + $(if ($r2.state -ceq "unknown") { $r2.reason } else { "" }) + ")")
    $h2.stream.Dispose()
    $r3 = Remove-HordeCloudflareRelayWork -Path $h2.dir -WaitMs 5000
    Check ($r3.state -ceq "known" -and -not (Test-Path -LiteralPath $h2.dir)) "CONTROL: let go, the same folder is removed"

    Write-Host ""
    Write-Host "--- 3. the removal refuses what is not a suite's own folder ---" -ForegroundColor Cyan
    $tempRoot = [System.IO.Path]::GetTempPath().TrimEnd('\')
    $nested = Join-Path $work "horde-cf-nested-0123456789ab"
    [void][System.IO.Directory]::CreateDirectory($nested)
    $badLeaf = Join-Path $tempRoot ("horde-teardown-badleaf-" + [guid]::NewGuid().ToString("N").Substring(0, 12))
    [void][System.IO.Directory]::CreateDirectory($badLeaf)
    [void]$badNames.Add($badLeaf)
    $r4 = Remove-HordeCloudflareRelayWork -Path $nested -WaitMs 500
    Check ($r4.state -ceq "unknown" -and (Test-Path -LiteralPath $nested)) "a horde-cf- folder that is not directly under the temp folder is refused and kept"
    $r5 = Remove-HordeCloudflareRelayWork -Path $badLeaf -WaitMs 500
    Check ($r5.state -ceq "unknown" -and (Test-Path -LiteralPath $badLeaf)) "a folder under the temp folder with another name is refused and kept"
    $r6 = Remove-HordeCloudflareRelayWork -Path "   " -WaitMs 500
    Check ($r6.state -ceq "unknown") "a blank path is refused"
    $r7 = Remove-HordeCloudflareRelayWork -Path $tempRoot -WaitMs 500
    Check ($r7.state -ceq "unknown" -and (Test-Path -LiteralPath $tempRoot)) "the temp folder itself is refused and kept"
    $ownName = Split-Path -Leaf $work
    Check ($ownName -cmatch '^horde-cf-[a-z-]+-') "CONTROL: this suite's own folder has a name the removal accepts"
    Write-Host ""
    Write-Host "--- 4. a stop waits for the children its host left behind ---" -ForegroundColor Cyan
    $node = Find-HordeCloudflareRelayNode
    if ($node -eq "") {
        Write-Host "  [SKIP] node is not installed here: part 4 was NOT RUN" -ForegroundColor Yellow
        Complete-HordeSuite -Success "parts 1 to 3 hold; part 4 was NOT RUN here" -PassCode 3
    }
    $pidFile = Join-Path $work "child.pid"
    $goFile = Join-Path $work "child.go"
    $hostJs = Join-Path $work "host.js"
    # The host starts one child and tells where. The child ends when the suite's release file appears (or
    # after 60 s, so a suite that dies leaves nothing behind); the host ends when its input ends: like
    # dev-host.cjs, whose runtime child outlives it for a moment. Detached, because libuv puts an
    # undetached child of a node host in a job that ends with the host, at once (measured 2026-12-13).
    $js = 'const cp=require("node:child_process"),fs=require("node:fs");' +
        'const c=cp.spawn(process.execPath,["-e","const fs=require(\"node:fs\");const t0=Date.now();setInterval(function(){if(fs.existsSync(process.argv[1])||Date.now()-t0>60000)process.exit(0)},50)",process.argv[3]],{stdio:"ignore",detached:true});' +
        'fs.writeFileSync(process.argv[2],String(c.pid));' +
        'process.stdin.on("end",function(){process.exit(0)});process.stdin.resume();'
    [System.IO.File]::WriteAllText($hostJs, $js, (New-Object System.Text.UTF8Encoding -ArgumentList $false))
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $node
    $psi.Arguments = '"' + $hostJs + '" "' + $pidFile + '" "' + $goFile + '"'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $clock.Restart()
    while (-not (Test-Path -LiteralPath $pidFile) -and $clock.ElapsedMilliseconds -lt 20000) { Start-Sleep -Milliseconds 50 }
    $childId = 0
    if (Test-Path -LiteralPath $pidFile) { $raw = ([System.IO.File]::ReadAllText($pidFile)).Trim(); if ($raw -match '^\d+$') { $childId = [int]$raw } }
    $child = $null
    if ($childId -gt 0) { try { $child = [System.Diagnostics.Process]::GetProcessById($childId) } catch { } }
    Check ($null -ne $child -and -not $child.HasExited) "CONTROL: the host's child is running before the stop"
    $dev = [pscustomobject]@{ process = $p }
    # The release is scheduled before the stop starts, so the stop has a child to wait for however late
    # it starts: the child ends 1.5 s after this line, whatever the box's speed.
    $clock.Restart()
    $touch = [HordeTeardownTimers]::TouchAfter($goFile, 1500)
    Stop-HordeCloudflareRelayDev -Dev $dev
    $stopped = $clock.ElapsedMilliseconds
    $gone = ($null -eq $child) -or $child.HasExited
    Check ($gone) ("by the time the stop returned, the child was gone too (" + $stopped + " ms)")
    Check ($stopped -ge 200 -and $stopped -lt 14000) ("it waited for the child, within its bound (" + $stopped + " ms)")
    if ($null -ne $child) { $child.Dispose() }

} finally {
    foreach ($fs in @($holders)) { try { $fs.Dispose() } catch { } }
    foreach ($b in @($badNames)) { if (($b -like "*horde-teardown-badleaf-*" -or $b -like "*horde-cf-teardown-held-*") -and (Test-Path -LiteralPath $b)) { Remove-Item -LiteralPath $b -Recurse -Force -ErrorAction SilentlyContinue } }
    if ($work -like "*horde-cf-teardown-test-*" -and (Test-Path -LiteralPath $work)) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}

Complete-HordeSuite -Success "a teardown waits for what holds the dev's folder, and says what held it when nothing lets go"
