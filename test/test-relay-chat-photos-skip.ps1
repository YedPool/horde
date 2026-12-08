# DOES THE CHAT-PHOTOS SUITE SKIP, HONESTLY, UNDER POWERSHELL 7?
#
# T-0545: test/test-relay-chat-photos.ps1 was never green under PowerShell 7. channels/chat/Photo.ps1
# (Get-HordeChatPhotoRuntimeRefusal) refuses every photo off Windows PowerShell 5.1 on purpose, and the relay
# runs under 5.1, so under 7 the suite counted that refusal as hundreds of failures and exited 1 - which the
# nightly net read as a broken suite. The convention for a suite that cannot apply to a shell (test-files-cli,
# test-files-store and the others) is to stop at the top with ONE line naming why and exit 3. This suite runs
# the chat-photos suite under a real PowerShell 7 and holds that:
#   - it exits 3, not 1 and never 0;
#   - it says ONE line naming why (photos are taken under Windows PowerShell 5.1 only);
#   - it ran no check at all (no check line, no failure banner): a skip, not a half run.
# Without the MSI pwsh.exe (never the Store copy) the check is NOT RUN, said loudly, and the suite exits 3.

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
. (Join-Path $root "test\lib\Suite.ps1")
trap { Register-HordeSuiteError $_; continue }

$pwshPath = "C:\Program Files\PowerShell\7\pwsh.exe"
$suite = Join-Path $root "test\test-relay-chat-photos.ps1"

Write-Host ""
Write-Host "--- the chat-photos suite under PowerShell 7 ---" -ForegroundColor Cyan
Check (Test-Path -LiteralPath $suite) "CONTROL: the suite under test is there"
if (-not (Test-Path -LiteralPath $pwshPath)) {
    Write-Host "  [NOT RUN] POWERSHELL 7 IS NOT INSTALLED AT ITS MSI PATH: the skip under 7 was NOT RUN." -ForegroundColor Yellow
    Complete-HordeSuite -Success "the skip under PowerShell 7 was NOT RUN (no MSI pwsh.exe)" -PassCode 3
}

$said = @(& $pwshPath -NoProfile -NonInteractive -File $suite)
$code = $LASTEXITCODE
$text = @($said | ForEach-Object { "" + $_ })
$skipLines = @($text | Where-Object { $_.Contains("NOTHING RUN") })

Check ($code -eq 3) ("under PowerShell 7 the suite exits 3, a skip (it exited " + $code + ")")
Check ($skipLines.Count -eq 1 -and $skipLines[0].Contains("photos are taken under Windows PowerShell 5.1 only")) ("it says ONE line naming why (" + ($skipLines -join " / ") + ")")
Check (@($text | Where-Object { $_ -match "FAILURE\(S\)|^\s*\[FAIL\]|unexpected error" }).Count -eq 0) "TWIN: it counted no failure - a skip, not a refusal counted hundreds of times"
Check (@($text | Where-Object { $_ -match "^\s*\[PASS\]|^\s*ok " }).Count -eq 0) "and it ran no check of its own: nothing run is said as nothing run"

Complete-HordeSuite -Success "the chat-photos suite skips under PowerShell 7: exit 3, one line naming why, nothing counted"
