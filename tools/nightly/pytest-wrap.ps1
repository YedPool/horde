# tools/nightly/pytest-wrap.ps1 - pytest and flake8 for a Python repo, for the nightly net (T-0331).
# HeavySlot starts this under Windows PowerShell 5.1. Modes:
#   -Mode all    the whole suite from the tree's root; the failing node ids (one per line, FAILED or ERROR) go to -NodesFile,
#                and the exit code is 0 when nothing failed, 1 when something did. A repo with a failing baseline is
#                judged by DIFFERENCE between nights, never by this exit code alone (the night's report does that).
#                Any other outcome exits 70 (pytest crashed, was interrupted, found nothing, or exited 1 without naming a failing
#                node) or 71 (python is missing) and writes NO nodes file: the net reads that as the run not done, never green.
#                A 70 from a code that is no verdict also writes <NodesFile>.nonverdict.txt (the real pytest code and the last 200 lines of its output).
#   -Mode nodes  only the node ids listed in -NodesFile (one per line), the way a bisect asks; exit 0 green, 1 red,
#                and 4 or 5 (pytest found nothing to run: the test is not in this commit) is passed on for the caller to read.
#   -Mode flake8 the critical flake8 classes (E9, F63, F7, F82) over the whole tree; exit 0 clean, 1 findings.
# python is run WITHOUT -I (isolated mode hides pytest's plugins from the path, found 2026-10-15).
# pytest gets --basetemp: a fresh folder of this run's own beside -NodesFile (the night's run folder), never the shared
# %TEMP%\pytest-of-<user>. On 2026-10-26 that shared folder had an ACL even its owner could not read (last written 10-19,
# likely by an ACL-hardening test), and 786 tmp_path tests died at setup with WinError 5. pytest empties a basetemp
# before use, so the name is unique per run (pid + random) and never an existing folder; it is removed after, best effort.
param(
    [Parameter(Mandatory = $true)][string]$Tree,
    [Parameter(Mandatory = $true)][ValidateSet("all", "nodes", "flake8")][string]$Mode,
    [string]$NodesFile = "",
    [string]$Ignore = "backend",
    [string]$Venv = ""
)
Set-Location -LiteralPath $Tree
if ($null -eq (Get-Command python -ErrorAction SilentlyContinue)) { Write-Output "pytest-wrap: python is not on the PATH"; exit 71 }
# T-0564 -Venv: the repo runs in a venv of its own (the installer's pinned psutil and urllib3 would downgrade the shared python Universal
# runs in). The venv is made once with the PATH python; pytest and flake8 are installed into it with the tree's requirements.txt, and a
# stamp (the sha256 of that text and the tool list) skips the install on every later call until requirements.txt changes. A venv that
# cannot be made or an install that fails is 71, the run not done, never green. Nothing here touches the shared python.
$py = "python"
if ($Venv -ne "") {
    $vpy = Join-Path $Venv "Scripts\python.exe"
    if (-not (Test-Path -LiteralPath $vpy)) {
        & python -m venv $Venv
        if (-not (Test-Path -LiteralPath $vpy)) { Write-Output ("pytest-wrap: the venv at " + $Venv + " could not be made"); exit 71 }
    }
    $reqFile = Join-Path $Tree "requirements.txt"
    $reqText = $(if (Test-Path -LiteralPath $reqFile) { [System.IO.File]::ReadAllText($reqFile) } else { "" })
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $want = ([System.BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes("requirements:" + $reqText + "|tools:pytest flake8"))) -replace '-', '').ToLowerInvariant()
    $stampFile = Join-Path $Venv "net-requirements.sha256"
    $have = $(if (Test-Path -LiteralPath $stampFile) { ([System.IO.File]::ReadAllText($stampFile)).Trim() } else { "" })
    if ($have -cne $want) {
        $pipArgs = @("-m", "pip", "install", "--disable-pip-version-check", "-q")
        if ($reqText -ne "") { $pipArgs += @("-r", $reqFile) }
        $pipArgs += @("pytest", "flake8")
        $pipOut = @(& $vpy @pipArgs)
        $pipCode = $LASTEXITCODE
        $pipOut | ForEach-Object { Write-Output $_ }
        if ($pipCode -ne 0) { Write-Output ("pytest-wrap: pip install into " + $Venv + " failed (exit " + $pipCode + ")"); exit 71 }
        [System.IO.File]::WriteAllText($stampFile, $want)
    }
    $py = $vpy
}
if ($Mode -ceq "flake8") {
    & $py -m flake8 --select=E9,F63,F7,F82 --exclude=.git,node_modules,venv,.venv .
    exit $(if ($LASTEXITCODE -eq 0) { 0 } else { 1 })
}
if ($NodesFile -eq "") { Write-Output "pytest-wrap: -NodesFile is required (the basetemp goes beside it)"; exit 70 }
$tmpParent = Split-Path -Parent ([System.IO.Path]::GetFullPath($NodesFile))
do { $baseTemp = Join-Path $tmpParent ("pytest-tmp-" + $PID + "-" + [guid]::NewGuid().ToString("N").Substring(0, 8)) } while (Test-Path -LiteralPath $baseTemp)
$baseTempArg = "--basetemp=" + $baseTemp
if ($Mode -ceq "nodes") {
    $nodes = @(Get-Content -LiteralPath $NodesFile | Where-Object { $_.Trim() -ne "" })
    & $py -m pytest -q -p no:cacheprovider $baseTempArg @nodes
    $code = $LASTEXITCODE
    Remove-Item -LiteralPath $baseTemp -Recurse -Force -ErrorAction SilentlyContinue
    exit $code
}
$lines = @(& $py -m pytest -q -p no:cacheprovider $baseTempArg --ignore=$Ignore --continue-on-collection-errors -rfE)
$code = $LASTEXITCODE
Remove-Item -LiteralPath $baseTemp -Recurse -Force -ErrorAction SilentlyContinue
$lines | ForEach-Object { Write-Output $_ }
# ONLY THE SUMMARY NAMES A FAILED TEST. Text above it is captured output: on 2026-11-05 the log line
# "ERROR    root:web_reader_dialog.py:2953 ..." was reported as a newly red test.
$inSummary = $false
$named = @(foreach ($l in $lines) {
    if ($l -match '^=+ short test summary info =+$') { $inSummary = $true; continue }
    if ($inSummary -and $l -match '^(FAILED|ERROR) ') { ($l -replace '^(FAILED|ERROR) ', '') -replace ' - .*$', '' }
})
$failed = @($named | Sort-Object -Unique)
# THE EVIDENCE OF A NON-VERDICT (T-0655). On 2026-12-28 pytest-all ended "did not finish as pytest does (exit 70)" and nothing said why:
# the output above went to the unit's own log and the real pytest code was never kept. A code that is no verdict now leaves
# <NodesFile>.nonverdict.txt: the real pytest exit code and the LAST 200 LINES of pytest's stdout (its summary, a crash trace or the
# "no tests ran" line). Overwritten each run; a run with a verdict removes a stale one. Only pytest's own output is saved: no
# environment variable is read or written. Only stdout is kept: a native command is never wrapped in 2>&1 under PowerShell 5.1.
$evidenceFile = $NodesFile + ".nonverdict.txt"
if ($code -eq 0) { Remove-Item -LiteralPath $evidenceFile -Force -ErrorAction SilentlyContinue; [System.IO.File]::WriteAllText($NodesFile, "`n"); exit 0 }
if ($code -eq 1 -and $failed.Count -gt 0) { Remove-Item -LiteralPath $evidenceFile -Force -ErrorAction SilentlyContinue; [System.IO.File]::WriteAllText($NodesFile, (($failed -join "`n") + "`n")); exit 1 }
$tail = @($lines | Select-Object -Last 200 | ForEach-Object { "" + $_ })
$evidenceNote = ""
try {
    $evidence = @(("pytest exit code: " + $code), ("failing nodes named: " + $failed.Count), ("last " + $tail.Count + " lines of pytest output follow"), "-----") + $tail
    [System.IO.File]::WriteAllText($evidenceFile, (($evidence -join "`n") + "`n"))
    $evidenceNote = "; the last " + $tail.Count + " lines are in " + $evidenceFile
} catch { $evidenceNote = "; the evidence file could not be written" }
Write-Output ("pytest-wrap: pytest exited " + $code + " with " + $failed.Count + " failing nodes named: not a verdict (real pytest exit code " + $code + ")" + $evidenceNote)
exit 70
