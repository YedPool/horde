# DOES `horde decisions publish` PUBLISH THE CALLING SESSION'S LIST, AND NOBODY ELSE'S?
#
# decisions/Publish.ps1 against a fleet.db this suite seeds in a home of its own (test/fixtures/
# decisions-publish-seed.mjs): the Thrall M, Orcs F and G, questions 7 and 9. The calling session is a
# test double handed in through the proofs' own seams (as test/test-decisions-change.ps1 hands in its
# sender); the real proof is notices/Sender.ps1's own suite. What it attacks:
#   - a list is published for the proven Orc and prints one line; the same list again is "unchanged" and
#     writes no snapshot; a changed list is a new snapshot and the old one is kept;
#   - the file cannot name who publishes: a file naming another Orc is refused, whatever the session is;
#   - a misspelt field, a field that is not text, a word that is no importance, an unknown question number
#     and a secret-looking text are refused, each naming the exact field and never quoting the value;
#   - an empty list is valid; text beyond 400 characters and text beyond plain ASCII are refused;
#   - the live lists read back through `published`, and the real command line does the same under this
#     PowerShell and, from this suite's first run, under the MSI PowerShell 7 too (the same checks run
#     again in a child with -Inner).
# NODE 24 IS NEEDED (node:sqlite). Without it nothing runs, it says so, and the suite exits 3.

param([switch]$Inner)

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
. (Join-Path $root "test\lib\Suite.ps1")
trap { Register-HordeSuiteError $_; continue }
. (Join-Path $root "decisions\Publish.ps1")
. (Join-Path $root "test\lib\Cli.ps1")

$node = Get-Command node -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if ($null -eq $node) {
    Write-Host "  [SKIP] no node here: fleet.db cannot run" -ForegroundColor Yellow
    Complete-HordeSuite -Success "NOTHING RUN: no node" -PassCode 3
}

$pwsh7 = "C:\Program Files\PowerShell\7\pwsh.exe"
$isCore = ("" + $PSVersionTable.PSEdition) -ceq "Core"
$shell = $(if ($isCore) { $pwsh7 } else { "powershell.exe" })
$utf8 = New-Object System.Text.UTF8Encoding($false)
$work = Join-Path $env:TEMP ("horde-decisions-publish-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $work | Out-Null
$hordeHome = Join-Path $work "home"
$fakeProfile = Join-Path $work "profile"
[void](New-HordeTestProfile $fakeProfile)
$keptProfile = $env:USERPROFILE
$keptHome = $env:HORDE_HOME
$sessionF = "11111111-1111-4111-8111-111111111111"
$sessionG = "22222222-2222-4222-8222-222222222222"
$sessionM = "33333333-3333-4333-8333-333333333333"
$senderF = { [pscustomobject]@{ ok = $true; reason = ""; label = "F"; sessionId = "11111111-1111-4111-8111-111111111111" } }
$senderM = { [pscustomobject]@{ ok = $true; reason = ""; label = "M"; sessionId = "33333333-3333-4333-8333-333333333333" } }
$senderNobody = { [pscustomobject]@{ ok = $false; reason = "no notice was sent: this is not run from inside a session"; label = ""; sessionId = "" } }
# The seat proof: an Orc's letter holds the seat of the role orc; the Thrall holds only the warchief's.
$seat = { param($who, $role) if ("$role" -ceq "warchief") { return [pscustomobject]@{ ok = ("$($who.label)" -ceq "M"); reason = "not the warchief" } }; return [pscustomobject]@{ ok = ("$($who.label)" -cne "M"); reason = "M wears no Orc's seat" } }

function Write-List { param([string]$Name, [string]$Text) $p = Join-Path $work $Name; [System.IO.File]::WriteAllText($p, $Text, $utf8); return $p }
function Publish-List {
    # The verb, in this process, as the session $Sender; { lines; failure } or { threw } when it throws.
    param([string]$Text, [scriptblock]$Sender = $senderF)
    $p = Write-List -Name ("list-" + [guid]::NewGuid().ToString("N") + ".json") -Text $Text
    try {
        $r = Invoke-HordeDecisionPublishVerb -Verb publish -Given @{ File = $p } -Sender $Sender -SeatProof $seat
        return [pscustomobject]@{ lines = @($r.lines); failure = "$($r.failure)"; threw = "" }
    } catch { return [pscustomobject]@{ lines = @(); failure = ""; threw = "$($_.Exception.Message)" } }
}
function Get-PublishedJson {
    param([string]$Orc = "")
    $given = @{ Json = $true }
    if ($Orc -ne "") { $given["Orc"] = $Orc }
    $r = Invoke-HordeDecisionPublishVerb -Verb published -Given $given
    return (($r.lines -join "") | ConvertFrom-Json)
}

try {
    $env:HORDE_HOME = $hordeHome
    $null = & $node.Source (Join-Path $root "test\fixtures\decisions-publish-seed.mjs") $hordeHome
    Check (Test-Path -LiteralPath (Join-Path $hordeHome "fleet.db")) "CONTROL: the seeded fleet.db is there"

    Write-Host ""
    Write-Host "=== publish, again, changed ===" -ForegroundColor Cyan
    $one = '{"items":[{"questionNumber":7,"text":"Ship the page?","recommendation":"yes","importance":"high","blocks":"all"},{"questionNumber":null,"text":"Pick a colour"}]}'
    $a = Publish-List $one
    Check ($a.threw -eq "" -and $a.failure -eq "" -and @($a.lines).Count -eq 1 -and $a.lines[0] -cmatch '\Apublished 2 items \(snapshot [0-9A-Z]{26}\)\z') ("a list is published in one line (" + (@($a.lines) -join "|") + $a.threw + $a.failure + ")")
    $live = Get-PublishedJson -Orc "F"
    Check (@($live.lists).Count -eq 1 -and $live.lists[0].count -eq 2 -and $live.lists[0].items[0].questionNumber -eq 7 -and $live.lists[0].items[1].text -ceq "Pick a colour") "it reads back in order, question 7 by its number"
    $snap1 = $live.lists[0].snapshot
    $b = Publish-List $one
    # Since fleet.db migration 5 an equal publish also records a confirm, and the line says when.
    Check ($b.lines.Count -eq 1 -and $b.lines[0] -cmatch ('\Aunchanged, confirmed \d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z \(snapshot ' + $snap1 + '\)\z')) ("the same list again is unchanged, confirmed, naming the same snapshot (" + (@($b.lines) -join "|") + $b.threw + ")")
    Start-Sleep -Milliseconds 20
    $two = '{"items":[{"questionNumber":9,"text":"Merge it?"}]}'
    $c = Publish-List $two
    Check ($c.lines.Count -eq 1 -and $c.lines[0] -cmatch '\Apublished 1 item \(snapshot ' -and $c.lines[0] -cnotlike ("*" + $snap1 + "*")) ("a changed list is a new snapshot (" + (@($c.lines) -join "|") + $c.threw + ")")
    $live2 = Get-PublishedJson -Orc "F"
    Check ($live2.lists[0].count -eq 1 -and $live2.lists[0].items[0].questionNumber -eq 9) "the live list is now the new one"
    $snapCount = (& $node.Source "--input-type=module" "-e" ("import { DatabaseSync } from 'node:sqlite'; const d = new DatabaseSync(process.argv[1], { readOnly: true }); console.log(d.prepare('SELECT count(*) AS n FROM decisions_snapshot').get().n + ' ' + d.prepare('SELECT count(*) AS n FROM decisions_snapshot_item WHERE snapshot_id = ?').get('" + $snap1 + "').n)") (Join-Path $hordeHome "fleet.db"))
    Check ("$snapCount".Trim() -ceq "2 2") ("the old list stays as history with its two lines, beside the new one (snapshots and old lines: " + "$snapCount".Trim() + ")")

    Write-Host ""
    Write-Host "=== who publishes ===" -ForegroundColor Cyan
    $named = Publish-List '{"orc":"G","items":[]}'
    Check ($named.failure -like "refused: the file names who publishes ('orc')*never taken from a file*") ("a file naming another Orc is refused (" + $named.failure + $named.threw + ")")
    Check ((Get-PublishedJson).lists.Count -eq 1) "and nothing was published for G"
    foreach ($key in @("orcId", "letter", "session", "by", "Orc")) {
        $r = Publish-List ('{"' + $key + '":"F","items":[]}')
        Check ($r.failure -like "refused: the file names who publishes*") ("a file with '" + $key + "' is refused too")
    }
    $nobody = Publish-List $one $senderNobody
    Check ($nobody.threw -like "*could not be proven*not run from inside a session*") ("a command outside any session is refused (" + $nobody.threw + ")")
    $thrall = Publish-List '{"items":[{"text":"Thrall asks"}]}' $senderM
    Check ($thrall.lines.Count -eq 1 -and $thrall.lines[0] -cmatch '\Apublished 1 item') ("the Thrall publishes as itself (" + (@($thrall.lines) -join "|") + $thrall.threw + ")")
    Check ((Get-PublishedJson).lists.Count -eq 2) "and its list is its own beside F's"
    $senderLetterNoSeat = { [pscustomobject]@{ ok = $true; reason = ""; label = "X"; sessionId = "44444444-4444-4444-8444-444444444444" } }
    $noRow = Publish-List $one $senderLetterNoSeat
    Check ($noRow.failure -like "*no row for Orc X*" -or $noRow.threw -ne "") ("an Orc fleet.db does not know publishes nowhere (" + $noRow.failure + $noRow.threw + ")")

    Write-Host ""
    Write-Host "=== refusals name the field ===" -ForegroundColor Cyan
    $mis = Publish-List '{"items":[{"txet":"x"}]}'
    Check ($mis.failure -ceq "refused: item 1 has no field 'txet'; its fields are questionNumber, text, recommendation, importance, blocks") ("a misspelt field is refused, named (" + $mis.failure + ")")
    $top = Publish-List '{"itemz":[]}'
    Check ($top.failure -like "refused: the file has no field 'itemz'*") ("a misspelt top field is refused (" + $top.failure + ")")
    $notText = Publish-List '{"items":[{"text":"ok"},{"text":5}]}'
    Check ($notText.failure -ceq "refused: item 2 text must be text") ("a value that is not text is refused (" + $notText.failure + ")")
    $word = Publish-List '{"items":[{"text":"x","importance":"urgent"}]}'
    Check ($word.failure -like "refused: item 1 importance must be one of*") ("an importance that is no word is refused (" + $word.failure + ")")
    $blk = Publish-List '{"items":[{"text":"x","blocks":"some"}]}'
    Check ($blk.failure -like "refused: item 1 blocks must be one of*") "a blocks that is no word is refused"
    $unk = Publish-List '{"items":[{"text":"x"},{"questionNumber":4242,"text":"y"}]}'
    Check ($unk.failure -ceq "refused: item 2 names question 4242, which is not in the decisions store") ("an unknown question number is refused, the number named (" + $unk.failure + ")")
    $badNum = Publish-List '{"items":[{"questionNumber":"7","text":"y"}]}'
    Check ($badNum.failure -like "refused: item 1 questionNumber must be*") "a question number written as text is refused"
    $missing = Publish-List '{"items":[{"questionNumber":7}]}'
    Check ($missing.failure -ceq "refused: item 1 text is missing") ("a line with no text is refused (" + $missing.failure + ")")
    $long = Publish-List ('{"items":[{"text":"' + ("a" * 401) + '"}]}')
    Check ($long.failure -ceq "refused: item 1 text is 401 characters; at most 400") ("text beyond 400 characters is refused (" + $long.failure + ")")
    $edge = Publish-List ('{"items":[{"text":"' + ("a" * 400) + '"}]}')
    Check ($edge.lines.Count -eq 1 -and $edge.lines[0] -cmatch '\Apublished') "400 characters are fine"
    $uni = Publish-List '{"items":[{"text":"caf\u00e9"}]}'
    Check ($uni.failure -ceq "refused: item 1 text holds the character U+00E9, which is not plain ASCII") ("text beyond plain ASCII is refused (" + $uni.failure + ")")
    $nl = Publish-List '{"items":[{"text":"two\nlines"}]}'
    Check ($nl.failure -like "refused: item 1 text holds a line break*") ("a line break inside a text line is refused (" + $nl.failure + ")")
    $tab = Publish-List '{"items":[{"text":"a\tb"}]}'
    Check ($tab.failure -like "refused: item 1 text holds the character U+0009*") ("a tab inside a text line is refused (" + $tab.failure + ")")
    $notArray = Publish-List '{"items":{"text":"x"}}'
    Check ($notArray.failure -ceq "refused: items must be a list (an empty one is a list)") "items that is not a list is refused"
    $noItems = Publish-List '{}'
    Check ($noItems.failure -like "refused: the file needs items*") "a file with no items is refused"
    $notJson = Publish-List 'items: nothing'
    Check ($notJson.threw -like "*is not JSON*") "a file that is not JSON is refused"
    $secretValue = "sk-" + ("A1b2C3d4" * 6)
    $sec = Publish-List ('{"items":[{"text":"use ' + $secretValue + ' now"}]}')
    Check ($sec.failure -like "refused: the file holds what looks like a secret*" -and $sec.failure -notlike ("*" + $secretValue + "*")) ("a secret-looking text is refused and never repeated (" + $sec.failure + ")")
    $secName = Publish-List ('{"items":[{"' + $secretValue + '":"x","text":"y"}]}')
    Check ($secName.failure -like "refused: the file holds what looks like a secret*" -and $secName.failure -notlike ("*" + $secretValue + "*")) "a secret-looking field name is not repeated either"
    $env:HORDE_HOME = ""
    $env:USERPROFILE = $fakeProfile
    try { $nh = Publish-List $one } finally { $env:HORDE_HOME = $hordeHome; $env:USERPROFILE = $keptProfile }
    Check ($nh.threw -like "*needs HORDE_HOME*") ("with HORDE_HOME unset publishing is refused in a sentence about the home (" + $nh.threw + ")")
    Check (-not (Test-Path -LiteralPath (Join-Path $fakeProfile ".horde"))) "and no default home was made under the profile"
    $live3 = Get-PublishedJson -Orc "F"
    Check ($live3.lists[0].count -eq 1 -and $live3.lists[0].items[0].text.Length -eq 400) "none of the refusals changed F's live list (the last good one stands)"

    Write-Host ""
    Write-Host "=== an empty list ===" -ForegroundColor Cyan
    $empty = Publish-List '{"items":[]}'
    Check ($empty.lines.Count -eq 1 -and $empty.lines[0] -cmatch '\Apublished 0 items \(snapshot [0-9A-Z]{26}\)\z') ("an empty list is valid: nothing open (" + (@($empty.lines) -join "|") + $empty.threw + $empty.failure + ")")
    Check ((Get-PublishedJson -Orc "F").lists[0].count -eq 0) "and it is F's live list"
    $empty2 = Publish-List '{"items":[]}'
    Check ($empty2.lines.Count -eq 1 -and $empty2.lines[0] -cmatch '\Aunchanged') "an empty list again is unchanged"

    Write-Host ""
    Write-Host "=== read back, at the real command line ===" -ForegroundColor Cyan
    $cli = @{ HORDE_HOME = $hordeHome }
    $rp = Invoke-HordeCliProcess -Root $root -HordeArgs @("decisions", "published") -Env $cli -Shell $shell
    Check ($rp.code -eq 0 -and $rp.out -cmatch '(?m)^F: 0 items, published ' -and $rp.out -cmatch '(?m)^M: 1 item, published ') ("published lists every Orc's live list (" + $rp.code + ")")
    $rj = Invoke-HordeCliProcess -Root $root -HordeArgs @("decisions", "published", "-Orc", "M", "-Json") -Env $cli -Shell $shell
    $parsed = $null
    try { $parsed = ($rj.out.Trim() -split "\r?\n")[0] | ConvertFrom-Json } catch { }
    Check ($rj.code -eq 0 -and $null -ne $parsed -and @($parsed.lists).Count -eq 1 -and $parsed.lists[0].orc -ceq "M" -and $parsed.lists[0].items[0].text -ceq "Thrall asks") "published -Orc M -Json is one line of data for M alone"
    $rn = Invoke-HordeCliProcess -Root $root -HordeArgs @("decisions", "published", "-Orc", "G") -Env $cli -Shell $shell
    Check ($rn.code -eq 0 -and $rn.out -like "*Orc G has not published a decisions list*") "an Orc with no list says so"
    $rb = Invoke-HordeCliProcess -Root $root -HordeArgs @("decisions", "published", "-Orc", "f") -Env $cli -Shell $shell
    Check ($rb.code -ne 0 -and $rb.out -like "*-Orc is an Orc's lane letter*") "a lower-case letter is refused"
    $rw = Invoke-HordeCliProcess -Root $root -HordeArgs @("decisions", "publish", "-Json") -Env $cli -Shell $shell
    Check ($rw.code -ne 0 -and $rw.out -like "*-Json does not belong to decisions publish*") "a flag that belongs to another verb is refused"
    $fp = Write-List -Name "real.json" -Text $one
    $before = Invoke-HordeCliProcess -Root $root -HordeArgs @("decisions", "published", "-Json") -Env $cli -Shell $shell
    $rr = Invoke-HordeCliProcess -Root $root -HordeArgs @("decisions", "publish", "-File", $fp) -Env $cli -Shell $shell
    $after = Invoke-HordeCliProcess -Root $root -HordeArgs @("decisions", "published", "-Json") -Env $cli -Shell $shell
    # Run from this session's own process tree the proof may succeed or fail by the fleet's own records; either
    # way it must be one line, and a refusal must have changed nothing.
    Check ($rr.code -eq 0 -or ($rr.code -ne 0 -and $before.out -ceq $after.out)) ("the real command line either publishes as the proven session or refuses and changes nothing (exit " + $rr.code + ")")
    $rm = Invoke-HordeCliProcess -Root $root -HordeArgs @("decisions", "publish", "-File", $fp) -Env @{ HORDE_HOME = ""; USERPROFILE = $fakeProfile } -Shell $shell
    Check ($rm.code -ne 0) "with HORDE_HOME unset the real command line publishes nothing"

    # T-0601: a question `decisions add` wrote to the store is a question publish must accept. add and show read
    # <home>\store\decisions; publish checks fleet.db's question table in the SAME home, which only `db import`
    # fills. U's report (2026-12-11): add made question 83, show found it, publish refused it as not in the store.
    Write-Host ""
    Write-Host "=== a question added to the store is accepted by publish (T-0601) ===" -ForegroundColor Cyan
    $senderG = { [pscustomobject]@{ ok = $true; reason = ""; label = "G"; sessionId = "22222222-2222-4222-8222-222222222222" } }
    $qFile = Write-List -Name "t0601-question.json" -Text '{"title":"Is the publish store the add store?","kind":"yes-no","whatItIs":"A question made by add.","group":"t0601","askedBy":"orc-g"}'
    $addR = Invoke-HordeDecisionCommand -Verb add -Given @{ File = $qFile }
    Check ($addR.failure -eq "" -and @($addR.lines).Count -gt 0) ("CONTROL: add put a question in the store (" + (@($addR.lines) -join "|") + $addR.failure + ")")
    $showR = Invoke-HordeDecisionCommand -Verb show -Given @{ Number = 1 }
    Check ($showR.failure -eq "" -and (@($showR.lines) -join "|") -like "*Is the publish store the add store?*") ("CONTROL: show finds question 1 (" + $showR.failure + ")")
    $storeFiles = @(Get-ChildItem -LiteralPath (Get-HordeDecisionStoreRoot) -File | ForEach-Object { $_.Name })
    $acc = Publish-List '{"items":[{"questionNumber":1,"text":"Is the publish store the add store?"}]}' $senderG
    Check ($acc.threw -eq "" -and $acc.failure -eq "" -and @($acc.lines).Count -eq 1 -and $acc.lines[0] -cmatch '\Apublished 1 item') ("publish accepts a question that add made and show finds (" + (@($acc.lines) -join "|") + $acc.threw + $acc.failure + ")")
    $accLive = Get-PublishedJson -Orc "G"
    Check (@($accLive.lists).Count -eq 1 -and $accLive.lists[0].items[0].questionNumber -eq 1) "and G's live list names question 1"
    $gone = Publish-List '{"items":[{"questionNumber":4242,"text":"never asked"}]}' $senderG
    Check ($gone.failure -ceq "refused: item 1 names question 4242, which is not in the decisions store") ("CONTROL: a number the store never held is still refused (" + $gone.failure + ")")
    $storeAfter = @(Get-ChildItem -LiteralPath (Get-HordeDecisionStoreRoot) -File | ForEach-Object { $_.Name })
    Check (($storeFiles -join ",") -ceq ($storeAfter -join ",")) "publishing wrote nothing to the decisions store"

    # T-0601 follow-up (review of PR 544): when the store could not be brought into fleet.db the refusal must say so
    # and carry the importer's own words, never repeat "not in the decisions store" for a question that IS in it.
    Write-Host ""
    Write-Host "=== a store that cannot be brought over says so (T-0601 follow-up) ===" -ForegroundColor Cyan
    $storeNow = { @(Get-ChildItem -LiteralPath (Get-HordeDecisionStoreRoot) -File | ForEach-Object { $_.Name }) }
    $q2File = Write-List -Name "t0601-q2.json" -Text '{"title":"Is the second question stored?","kind":"yes-no","whatItIs":"Another one.","group":"t0601","askedBy":"orc-g"}'
    $before2 = & $storeNow
    $add2 = Invoke-HordeDecisionCommand -Verb add -Given @{ File = $q2File }
    $after2 = & $storeNow
    $q2Files = @($after2 | Where-Object { $before2 -cnotcontains $_ })
    Check ($add2.failure -eq "" -and $q2Files.Count -ge 1) ("CONTROL: question 2 was added to the store (" + $q2Files.Count + " new file(s))")
    # (b) the importer fails hard: the seam is the fleet-db script publish starts for the import.
    $script:HordePublishImportScript = "no-such-importer.mjs"
    try { $hard = Publish-List '{"items":[{"questionNumber":2,"text":"Second question?"}]}' $senderG } finally { $script:HordePublishImportScript = "cli.mjs" }
    Check ($hard.threw -eq "" -and $hard.failure -like "question 2 could not be brought into fleet.db: the import of the decisions store failed:*") ("an importer that fails hard is named as the failure (" + $hard.failure + $hard.threw + ")")
    Check ($hard.failure -notlike "*which is not in the decisions store*") "and the false 'not in the decisions store' is not repeated"
    # (a) a store with a gap: the importer exits 0 and says "source refused"; question 3 is in the store.
    $q3File = Write-List -Name "t0601-q3.json" -Text '{"title":"Is the third question stored?","kind":"yes-no","whatItIs":"And another.","group":"t0601","askedBy":"orc-g"}'
    $add3 = Invoke-HordeDecisionCommand -Verb add -Given @{ File = $q3File }
    Check ($add3.failure -eq "") "CONTROL: question 3 was added to the store"
    foreach ($f in $q2Files) { Remove-Item -LiteralPath (Join-Path (Get-HordeDecisionStoreRoot) $f) -Force }
    $gap = Publish-List '{"items":[{"questionNumber":3,"text":"Third question?"}]}' $senderG
    Check ($gap.threw -eq "" -and $gap.failure -like "question 3 could not be brought into fleet.db: *source refused*nothing imported from it*") ("a store with a gap is named, with the importer's own line (" + $gap.failure + $gap.threw + ")")
    Check ($gap.failure -notlike "*which is not in the decisions store*") "and the false 'not in the decisions store' is not repeated for it"
    $still = Publish-List '{"items":[{"questionNumber":4242,"text":"never asked"}]}' $senderG
    Check ($still.failure -like "*question 4242*" -and $still.failure -like "*could not be brought into fleet.db*") ("CONTROL: with the store unreadable the number is named as not brought over (" + $still.failure + ")")
}
finally {
    $env:HORDE_HOME = $keptHome
    $env:USERPROFILE = $keptProfile
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}

if (-not $Inner) {
    Write-Host ""
    Write-Host "=== the same checks under PowerShell 7 (MSI) ===" -ForegroundColor Cyan
    Check (Test-Path -LiteralPath $pwsh7 -PathType Leaf) "CONTROL: the MSI PowerShell 7 is installed"
    if (Test-Path -LiteralPath $pwsh7 -PathType Leaf) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $pwsh7
        $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $MyInvocation.MyCommand.Path + '" -Inner'
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $errTask = $p.StandardError.ReadToEndAsync()
        $out = $p.StandardOutput.ReadToEnd()
        if (-not $p.WaitForExit(600000)) { try { $p.Kill() } catch { } }
        $code = $p.ExitCode
        $p.Dispose()
        $text = $out + "`n" + $errTask.Result
        $passes = ([regex]::Matches($text, '\[PASS\]')).Count
        foreach ($l in ($text -split "\r?\n")) { if ($l -match '\[(FAIL|ERROR)\]') { Write-Host ("  (pwsh 7) " + $l.Trim()) -ForegroundColor Red } }
        Check ($passes -ge 40) ("CONTROL: the PowerShell 7 run really ran its checks (" + $passes + " passed)")
        Check ($code -eq 0 -and $text -notmatch '\[(FAIL|ERROR)\]') ("every check passes under PowerShell 7 (exit " + $code + ")")
    }
}

Complete-HordeSuite -Success "decisions publish publishes the proven session's list and nobody else's"
