# Mutations of tools/nightly/pytest-wrap.ps1, the nightly net's pytest wrapper: its own --basetemp (T-0331, 2026-10-27).
# Run: powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-pytest-wrap.psd1
@{
    Target = "tools\nightly\pytest-wrap.ps1"
    Suite  = "test\test-nightly-net.ps1"
    Mutations = @(
        @{ Name = "nodes-mode-uses-the-shared-temp"
           Find = '& $py -m pytest -q -p no:cacheprovider $baseTempArg @nodes'
           Replace = '& $py -m pytest -q -p no:cacheprovider @nodes' }
        @{ Name = "all-mode-uses-the-shared-temp"
           Find = '$lines = @(& $py -m pytest -q -p no:cacheprovider $baseTempArg --ignore=$Ignore'
           Replace = '$lines = @(& $py -m pytest -q -p no:cacheprovider --ignore=$Ignore' }
        @{ Name = "basetemp-is-not-unique"
           Find = '("pytest-tmp-" + $PID + "-" + [guid]::NewGuid().ToString("N").Substring(0, 8))'
           Replace = '"pytest-tmp"' }
        @{ Name = "basetemp-in-the-shared-pytest-of-folder"
           Find = '$tmpParent = Split-Path -Parent ([System.IO.Path]::GetFullPath($NodesFile))'
           Replace = '$tmpParent = Join-Path ([System.IO.Path]::GetTempPath()) ("pytest-of-" + $env:USERNAME)' }
        @{ Name = "log-lines-before-the-summary-count-as-tests"
           Find = '$inSummary = $false'
           Replace = '$inSummary = $true' }
        @{ Name = "venv-is-made-but-the-path-python-runs"
           Find = '    $py = $vpy'
           Replace = '    $py = "python"' }
        @{ Name = "a-failed-pip-install-is-not-71"
           Find = 'if ($pipCode -ne 0) {'
           Replace = 'if ($false) {' }
        @{ Name = "a-venv-that-did-not-come-up-runs-anyway"
           Find = 'if (-not (Test-Path -LiteralPath $vpy)) { Write-Output ("pytest-wrap: the venv at "'
           Replace = 'if ($false) { Write-Output ("pytest-wrap: the venv at "' }
        @{ Name = "requirements-text-is-not-in-the-stamp"
           Find = '"requirements:" + $reqText + "|tools:pytest flake8"'
           Replace = '"requirements:" + "|tools:pytest flake8"' }
        @{ Name = "error-lines-of-the-summary-are-dropped"
           Find = '$l -match ''^(FAILED|ERROR) '''
           Replace = '$l -match ''^FAILED ''' }
        @{ Name = "evidence-keeps-the-first-lines-not-the-last-200"
           Find = '$lines | Select-Object -Last 200 |'
           Replace = '$lines | Select-Object -First 200 |' }
        @{ Name = "evidence-keeps-only-100-lines"
           Find = '$lines | Select-Object -Last 200 |'
           Replace = '$lines | Select-Object -Last 100 |' }
        @{ Name = "evidence-file-is-never-written"
           Find = '    [System.IO.File]::WriteAllText($evidenceFile, (($evidence -join "`n") + "`n"))'
           Replace = '    $evidence = $evidence' }
        @{ Name = "evidence-appends-instead-of-overwriting"
           Find = '    [System.IO.File]::WriteAllText($evidenceFile, (($evidence -join "`n") + "`n"))'
           Replace = '    [System.IO.File]::AppendAllText($evidenceFile, (($evidence -join "`n") + "`n"))' }
        @{ Name = "evidence-loses-the-real-pytest-exit-code"
           Find = '@(("pytest exit code: " + $code), '
           Replace = '@(("pytest exit code: 70"), ' }
        @{ Name = "printed-line-loses-the-real-pytest-exit-code"
           Find = 'not a verdict (real pytest exit code " + $code + ")"'
           Replace = 'not a verdict (real pytest exit code 70)"' }
        @{ Name = "a-verdict-leaves-a-stale-evidence-file"
           Find = 'if ($code -eq 0) { Remove-Item -LiteralPath $evidenceFile -Force -ErrorAction SilentlyContinue; '
           Replace = 'if ($code -eq 0) { ' }
        @{ Name = "a-red-verdict-leaves-a-stale-evidence-file"
           Find = 'if ($code -eq 1 -and $failed.Count -gt 0) { Remove-Item -LiteralPath $evidenceFile -Force -ErrorAction SilentlyContinue; '
           Replace = 'if ($code -eq 1 -and $failed.Count -gt 0) { ' }
    )
}
