# DOES THE DECISIONS LIST READ AND CHECK ONLY WHAT CHANGED, AND NEVER MISS A CHANGE?
#
# T-0606. Every decisions operation folds the whole store again: it read every record file and checked
# every record against its schemas, so a run of n operations cost n squared checks (test-decisions-change:
# 133,627 Test-HordeSchema calls and 41,659 record reads, 583 s on PowerShell 5.1 and 241 s on 7). The
# fix is a per-process cache of parsed, checked records, keyed by a file's name, size and write time.
# This suite attacks both halves of that promise:
#   - SPEED: a second read with nothing changed re-reads no file and re-checks no record (counted
#     through two stand-ins, Test-HordeSchema and Read-HordeDecisionRecordFile);
#   - NEVER STALE: a record changed (to another size, and to the same size straight away), added by
#     another writer or deleted is seen by the very next read in the same process, and what the cache
#     returns equals what a cold read of the same files returns.
#
# EVERY STORE IS A FOLDER THIS SUITE MADE under %TEMP% and removes (CONTRIBUTING 9).

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
. (Join-Path $root "test\lib\Suite.ps1")
trap { Register-HordeSuiteError $_; continue }
Set-StrictMode -Version Latest
. (Join-Path $root "decisions\Operations.ps1")

$defs = Get-HordeDecisionDefinitions
$script:work = Join-Path $env:TEMP ("horde-decisions-cache-test-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $script:work | Out-Null
$script:n = 0
$utf8 = New-Object System.Text.UTF8Encoding($false)
# The cache's two numbers are settings (T-0620), read from <home>\settings\decisions.json: this suite's own
# home, so no real override file can change what it proves. Put back at the end.
$keepHome = $env:HORDE_HOME
$env:HORDE_HOME = (Join-Path $script:work "settings-home")
$overridePath = Join-Path $env:HORDE_HOME "settings\decisions.json"
function Set-CacheOverride {
    param([string]$Values)
    New-Item -ItemType Directory -Path (Split-Path -Parent $overridePath) -Force | Out-Null
    [System.IO.File]::WriteAllText($overridePath, ('{"schemaVersion":1,"values":{' + $Values + '}}'), $utf8)
}

# THE SEAM: two stand-ins that count and pass on. Defined after the dot-sourcing, in the scope the
# module's functions are called from, so they are the ones called. A call to either is a re-check or a
# re-read; the real function does the work.
$script:schemaCalls = 0
$script:fileReads = 0
$realSchema = (Get-Command -Name Test-HordeSchema -CommandType Function).ScriptBlock
$realRead = (Get-Command -Name Read-HordeDecisionRecordFile -CommandType Function).ScriptBlock
function Test-HordeSchema {
    param($Value, $Schema, [string]$Path = '$', $Root = $null, [string[]]$RefsHere = @())
    $script:schemaCalls++
    & $realSchema @PSBoundParameters
}
function Read-HordeDecisionRecordFile {
    param([Parameter(Mandatory = $true)][string]$Path)
    $script:fileReads++
    & $realRead @PSBoundParameters
}
function Reset-Counts { $script:schemaCalls = 0; $script:fileReads = 0 }

function New-TestStore { $script:n++; return (Join-Path $script:work ("home-" + $script:n + "\store\decisions")) }
function Add-Q {
    param([string]$Store, [string]$Title)
    $q = @{ title = $Title; kind = "yes-no"; whatItIs = "The app has no closing sound today."; group = "voice"; askedBy = "orc-b"; waiting = @("orc-b") }
    return (Invoke-HordeDecision -Operation "add" -Request @{ id = [guid]::NewGuid().ToString("N"); actor = "warchief"; question = $q } -Root $Store)
}
function Get-Titles {
    param([string]$Store)
    $st = Read-HordeDecisionState -Root $Store -Definitions $defs
    if ($st.state -cne "ok") { return ("state " + $st.state) }
    return (@($st.list.questions.Values | ForEach-Object { $_["title"] }) -join "|")
}
function Get-Unreadable {
    param([string]$Store)
    $st = Read-HordeDecisionState -Root $Store -Definitions $defs
    return (@($st.list.unreadable | ForEach-Object { "" + $_.sequence }) -join ",")
}
function Get-ListJson {
    # The list as an operation hands it out, at a fixed moment, so two reads of equal files are equal text.
    param([string]$Store)
    $a = Invoke-HordeDecision -Operation "list" -Request @{ state = "all" } -Root $Store -Now ([datetime]"2026-12-01T12:00:00Z")
    return (ConvertTo-Json -InputObject $a.value -Depth 30 -Compress)
}
function Edit-Record {
    # Rewrite one record file in place, as a person or a crash would: -From becomes -To in its text.
    param([string]$Store, [int]$Sequence, [string]$From, [string]$To)
    $p = Join-Path $Store ($Sequence.ToString("D10") + ".json")
    $t = [System.IO.File]::ReadAllText($p, $utf8)
    if (-not $t.Contains($From)) { throw ("record " + $Sequence + " does not hold '" + $From + "'") }
    [System.IO.File]::WriteAllText($p, $t.Replace($From, $To), $utf8)
}

try {

Write-Host ""
Write-Host "--- a store of three questions, and the stand-ins that count ---" -ForegroundColor Cyan
$a = New-TestStore
$null = Add-Q $a "alpha question about sound"
$null = Add-Q $a "bravo question about sound"
$null = Add-Q $a "charlie question about sound"
Check ((Get-Titles $a) -ceq "alpha question about sound|bravo question about sound|charlie question about sound") "three questions were added and read back in order"
# CONTROL: a store this process has never read is read whole, and the stand-ins see it. Without this the
# zero below could mean the stand-ins count nothing.
$cold = New-TestStore
New-Item -ItemType Directory -Path $cold -Force | Out-Null
foreach ($f in @(Get-ChildItem -LiteralPath $a -File -Filter "*.json")) { Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $cold $f.Name) }
Reset-Counts
$null = Read-HordeDecisionState -Root $cold -Definitions $defs
Check ($script:fileReads -eq 3) ("CONTROL: a copy of the store, never read before, is read file by file (" + $script:fileReads + " reads)")
Check ($script:schemaCalls -ge 3) ("CONTROL: and each record is checked against its schemas (" + $script:schemaCalls + " calls)")

Write-Host ""
Write-Host "--- nothing changed: nothing is read again, nothing is checked again ---" -ForegroundColor Cyan
$null = Read-HordeDecisionState -Root $a -Definitions $defs
Start-Sleep -Milliseconds 300
Reset-Counts
$again = Get-Titles $a
Check ($again -ceq "alpha question about sound|bravo question about sound|charlie question about sound") "a second read gives the same list"
Check ($script:schemaCalls -eq 0) ("and checks no record against a schema again (" + $script:schemaCalls + " calls)")
Check ($script:fileReads -eq 0) ("and reads no record file again (" + $script:fileReads + " reads)")

Write-Host ""
Write-Host "--- a record that is changed is seen by the next read ---" -ForegroundColor Cyan
Edit-Record $a 2 "bravo question about sound" "bravo question about sound, longer now"
Reset-Counts
Check ((Get-Titles $a) -ceq "alpha question about sound|bravo question about sound, longer now|charlie question about sound") "a record rewritten to another size is read as it now is"
Check ($script:fileReads -eq 1) ("and only that record was read again (" + $script:fileReads + " reads)")
# The same size, at once: size and write time can agree with the old file's when the clock has not moved
# between two writes. A cache that trusted them would call the old record current.
$null = Get-Titles $a
Edit-Record $a 3 "charlie" "chuckle"
Check ((Get-Titles $a) -ceq "alpha question about sound|bravo question about sound, longer now|chuckle question about sound") "a record rewritten to the SAME size straight after it was read is read as it now is"
Edit-Record $a 1 "alpha question" "omega question"
Check ((Get-Titles $a) -ceq "omega question about sound|bravo question about sound, longer now|chuckle question about sound") "and so is a second one, rewritten to the same size straight after that read"
# A record damaged in place becomes damaged in the list, not kept as the good one it was.
$null = Get-Titles $a
[System.IO.File]::WriteAllText((Join-Path $a "0000000003.json"), "", $utf8)
Check ((Get-Unreadable $a) -ceq "3") "a record emptied after it was read is unreadable in the next list"

Write-Host ""
Write-Host "--- a record another writer adds is seen by the next read ---" -ForegroundColor Cyan
$b = New-TestStore
New-Item -ItemType Directory -Path $b -Force | Out-Null
foreach ($f in @(Get-ChildItem -LiteralPath $a -File -Filter "*.json")) { Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $b $f.Name) }
# Record 3 is damaged in both; a fourth is made in b alone, then handed to a as a file, the way a second
# process would have put it there.
$null = Add-Q $b "delta question about sound"
$null = Get-Titles $a
Copy-Item -LiteralPath (Join-Path $b "0000000004.json") -Destination (Join-Path $a "0000000004.json")
Reset-Counts
Check ((Get-Titles $a) -ceq "omega question about sound|bravo question about sound, longer now|delta question about sound") "a record added by another writer is in the next list"
Check ($script:fileReads -le 2) ("and the records read again are the new one and, at most, the damaged one (" + $script:fileReads + " reads)")
# Our own write, through the module: the next read has it, and the one after reads nothing.
$null = Add-Q $a "echo question about sound"
Check ((Get-Titles $a) -ceq "omega question about sound|bravo question about sound, longer now|delta question about sound|echo question about sound") "a record this process wrote itself is in the next list"

Write-Host ""
Write-Host "--- a record that is deleted is gone from the next read ---" -ForegroundColor Cyan
$null = Get-Titles $a
Remove-Item -LiteralPath (Join-Path $a "0000000005.json") -Force
Check ((Get-Titles $a) -ceq "omega question about sound|bravo question about sound, longer now|delta question about sound") "the last record deleted is gone from the list"
$null = Get-Titles $a
Remove-Item -LiteralPath (Join-Path $a "0000000002.json") -Force
Check ((Get-Titles $a) -ceq "omega question about sound|delta question about sound") "a record deleted from the middle is gone from the list"
Check ((Get-Unreadable $a) -ceq "2,3") "and its place, and the damaged one's, are named as unreadable"

Write-Host ""
Write-Host "--- a file is believed only while it looks as it did: size, write time, and not too fresh ---" -ForegroundColor Cyan
# Write times are set by hand here, so each case is exact and does not wait on the file system's clock.
function Set-WriteTime { param([string]$Path, [datetime]$At) [System.IO.File]::SetLastWriteTimeUtc($Path, $At) }
$past = [datetime]::UtcNow.AddHours(-1)
$e = New-TestStore
$null = Add-Q $e "bravo question about sound"
$null = Add-Q $e "golf question about sound"
$p2 = Join-Path $e "0000000002.json"
Set-WriteTime $p2 $past
$null = Get-Titles $e
Reset-Counts
$null = Get-Titles $e
Check ($script:fileReads -eq 0) ("CONTROL: a record last written an hour ago, read once, is not read again (" + $script:fileReads + " reads)")
# Another size, the write time put back: only the size can tell.
Edit-Record $e 2 "golf question" "golf question, longer"
Set-WriteTime $p2 $past
Check ((Get-Titles $e) -ceq "bravo question about sound|golf question, longer about sound") "a record rewritten to another size is read again though its write time was put back"
# The same size, another write time: only the time can tell.
Edit-Record $e 2 "golf question, longer" "golf question; longer"
Set-WriteTime $p2 $past.AddMinutes(-30)
Check ((Get-Titles $e) -ceq "bravo question about sound|golf question; longer about sound") "a record rewritten to the same size is read again when its write time moved"
# The same size and the same write time, but the write time is too fresh to prove anything: two writes in
# one tick of the clock look alike. A time in the future stands for that, exactly.
$fresh = [datetime]::UtcNow.AddHours(1)
Set-WriteTime $p2 $fresh
$null = Get-Titles $e
Edit-Record $e 2 "golf question; longer" "golf question! longer"
Set-WriteTime $p2 $fresh
Check ((Get-Titles $e) -ceq "bravo question about sound|golf question! longer about sound") "a record rewritten to the same size and the same write time, while that time was too fresh to trust, is read again"
# A record that cannot be read is never kept as read.
[System.IO.File]::WriteAllText($p2, "", $utf8)
Set-WriteTime $p2 $past
$null = Get-Unreadable $e
Reset-Counts
Check ((Get-Unreadable $e) -ceq "2") "a record emptied is unreadable"
Check ($script:fileReads -ge 1) ("and is read again each time, not kept as it was found (" + $script:fileReads + " reads)")
# This module's own write forgets the name: a record deleted and written again through the store, with the
# same size and the old write time put back, is the new one.
$f = New-TestStore
$null = Add-Q $f "hotel question about sound"
$null = Add-Q $f "india question about sound"
$p2f = Join-Path $f "0000000002.json"
Set-WriteTime $p2f $past
$null = Get-Titles $f
$newText = [System.IO.File]::ReadAllText($p2f, $utf8).Replace("india", "julie")
Remove-Item -LiteralPath $p2f -Force
Check ((Add-HordeDecisionRecord -Root $f -Sequence 2 -Text $newText) -ceq "created") "CONTROL: the record is written again through the store"
Set-WriteTime $p2f $past
Check ((Get-Titles $f) -ceq "hotel question about sound|julie question about sound") "a record this module wrote over a name it had read is the new one, though size and write time are as before"

Write-Host ""
Write-Host "--- two homes in one process never see each other's records ---" -ForegroundColor Cyan
# Same names, same sizes, same write times, different words: the only thing that tells the two stores
# apart is the folder, so a cache key without the folder would hand one store's record to the other.
$h1 = New-TestStore
$h2 = New-TestStore
foreach ($h in @($h1, $h2)) { $word = "kilo"; if ($h -ceq $h2) { $word = "lima" }; $null = Add-Q $h ($word + " question about sound"); $null = Add-Q $h ($word + " second about sound") }
foreach ($h in @($h1, $h2)) { foreach ($i in 1, 2) { Set-WriteTime (Join-Path $h ($i.ToString("D10") + ".json")) $past } }
$sizes = @((Get-Item -LiteralPath (Join-Path $h1 "0000000001.json")).Length, (Get-Item -LiteralPath (Join-Path $h2 "0000000001.json")).Length)
Check ($sizes[0] -eq $sizes[1]) ("CONTROL: the two homes' first records are the same size (" + ($sizes -join " and ") + ")")
$t1 = "kilo question about sound|kilo second about sound"
$t2 = "lima question about sound|lima second about sound"
$null = Get-Titles $h1
$null = Get-Titles $h2
Check ((Get-Titles $h1) -ceq $t1 -and (Get-Titles $h2) -ceq $t2) "each home, read in turn after both were read, lists its own records"
# One home gets a record, the other loses one, between reads.
$null = Add-Q $h1 "kilo third about sound"
Remove-Item -LiteralPath (Join-Path $h2 "0000000002.json") -Force
Check ((Get-Titles $h1) -ceq ($t1 + "|kilo third about sound")) "the home that got a record lists it, and nothing of the other"
Check ((Get-Titles $h2) -ceq "lima question about sound") "the home that lost a record no longer lists it, and nothing of the other"
Check ((Get-Titles $h1) -ceq ($t1 + "|kilo third about sound") -and (Get-Titles $h2) -ceq "lima question about sound") "and so on a second round"

Write-Host ""
Write-Host "--- the remembered findings: a bad record stays bad, and no -Remember means a fresh check ---" -ForegroundColor Cyan
$g = New-TestStore
$null = Add-Q $g "mike question about sound"
$null = Add-Q $g "nova question about sound"
$null = Add-Q $g "oscar question about sound"
Edit-Record $g 2 '"schemaVersion"' '"schemaVersionX"'
foreach ($i in 1, 2, 3) { Set-WriteTime (Join-Path $g ($i.ToString("D10") + ".json")) $past }
$null = Get-Unreadable $g
Reset-Counts
Check ((Get-Unreadable $g) -ceq "2") "a record that parses but fails its schema is unreadable on a second, warm read"
Check ((Get-Titles $g) -ceq "mike question about sound|oscar question about sound") "and the records either side of it are listed"
Check ($script:schemaCalls -eq 0) ("CONTROL: and those warm reads checked nothing again, so it was the remembered findings that said so (" + $script:schemaCalls + " calls)")
# A caller that does not pass -Remember is always checked afresh, whatever was remembered before: here one
# hand-built record is changed between two calls so that it becomes invalid.
$one = [System.IO.File]::ReadAllText((Join-Path $h1 "0000000001.json"), $utf8)
$ev = ConvertFrom-HordeJson -Text $one
Check (@(Get-HordeDecisionRecordFindings -Ev $ev -Definitions $defs -Level "envelope").Count -eq 0) "CONTROL: a hand-built record that is valid has no findings"
$ev.PSObject.Properties.Remove("kind")
Check (@(Get-HordeDecisionRecordFindings -Ev $ev -Definitions $defs -Level "envelope").Count -gt 0) "the same object, changed to be invalid, is reported by the next call without -Remember"
$ev2 = ConvertFrom-HordeJson -Text $one
Check (@(Get-HordeDecisionRecordFindings -Ev $ev2 -Definitions $defs -Level "event" -Remember).Count -eq 0) "CONTROL: a valid stored record has no findings with -Remember"
$ev2.PSObject.Properties.Remove("kind")
Check (@(Get-HordeDecisionRecordFindings -Ev $ev2 -Definitions $defs -Level "event").Count -gt 0) "and a call without -Remember on that object ignores what was remembered and finds it invalid"

Write-Host ""
Write-Host "--- what the cache hands out is what a cold read hands out ---" -ForegroundColor Cyan
$null = Get-ListJson $a
$warm = Get-ListJson $a
$twin = New-TestStore
New-Item -ItemType Directory -Path $twin -Force | Out-Null
foreach ($f in @(Get-ChildItem -LiteralPath $a -File -Filter "*.json")) { Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $twin $f.Name) }
$coldJson = Get-ListJson $twin
Check ($warm.Length -gt 200) ("CONTROL: the list is long enough to mean something (" + $warm.Length + " characters)")
Check ($warm -ceq $coldJson) "the list from a store read before equals the list from a copy of its files read for the first time"
# NO CALLER CHANGES A RECORD, so the cache may hand out the parsed record itself: the fold copies what it
# keeps (ConvertTo-HordeDecisionFields) and writes nothing into a record's data. Held here, so that a
# change which made the fold keep a reference into a record fails.
$loaded = Get-HordeDecisionRecords -Root $a
$before = ConvertTo-Json -InputObject @($loaded.records | ForEach-Object { $_.data }) -Depth 30 -Compress
$null = ConvertTo-HordeDecisionState -Records $loaded.records -Definitions $defs
$after = ConvertTo-Json -InputObject @($loaded.records | ForEach-Object { $_.data }) -Depth 30 -Compress
Check ($before -ceq $after) "folding the records into a list writes nothing into a record's data"

Write-Host ""
Write-Host "--- the two numbers of the cache are settings, and each one is obeyed ---" -ForegroundColor Cyan
# Records written a long time ago, so only the setting under test decides whether they are believed.
$longAgo = [datetime]::UtcNow.AddSeconds(-30)
function New-OldStore {
    param([string]$Word)
    $s = New-TestStore
    $null = Add-Q $s ($Word + " question about sound")
    Set-WriteTime (Join-Path $s "0000000001.json") $longAgo
    return $s
}
# THE FOLDER LIMIT. With 2: two stores are remembered, a third makes the process forget them all.
Set-CacheOverride '"decisions.store.cacheMaxFolders":2'
$s1 = New-OldStore "papa"
$s2 = New-OldStore "quebec"
$s3 = New-OldStore "romeo"
$null = Get-Titles $s1
$null = Get-Titles $s2
Reset-Counts
$null = Get-Titles $s1
Check ($script:fileReads -eq 0) ("CONTROL: with a limit of 2 folders, two folders read before are remembered (" + $script:fileReads + " reads)")
$null = Get-Titles $s3
Reset-Counts
Check ((Get-Titles $s2) -ceq "quebec question about sound") "a folder read before the limit was passed is still listed right"
Check ($script:fileReads -ge 1) ("and was forgotten when the third folder came past the limit of 2, so it was read again (" + $script:fileReads + " reads)")
# The same three folders with the shipped limit of 32: nothing is forgotten.
Remove-Item -LiteralPath $overridePath -Force
$null = Get-Titles $s1
$null = Get-Titles $s2
$null = Get-Titles $s3
Reset-Counts
$null = Get-Titles $s1
$null = Get-Titles $s2
Check ($script:fileReads -eq 0) ("CONTROL: with no override the limit is 32, and three folders are all remembered (" + $script:fileReads + " reads)")
# THE RACY WINDOW. A record last written 30 seconds ago is believed with the shipped 100 ms and is not
# believed inside a window of 60000 ms, whatever it looks like.
$r = New-OldStore "sierra"
$null = Get-Titles $r
Reset-Counts
$null = Get-Titles $r
Check ($script:fileReads -eq 0) ("CONTROL: with the shipped 100 ms, a record written 30 seconds ago is believed (" + $script:fileReads + " reads)")
# Whether a record is believed is worked out when it is read, so each window gets a store of its own.
Set-CacheOverride '"decisions.store.cacheRacyMs":60000'
$r2 = New-OldStore "tango"
$null = Get-Titles $r2
Reset-Counts
$null = Get-Titles $r2
Check ($script:fileReads -eq 1) ("with a window of 60000 ms, a record of the same age is too fresh to believe and is read again (" + $script:fileReads + " reads)")
Set-CacheOverride '"decisions.store.cacheRacyMs":0'
$r3 = New-OldStore "uniform"
$null = Get-Titles $r3
Reset-Counts
$null = Get-Titles $r3
Check ($script:fileReads -eq 0) ("with a window of 0 ms, a record of that age is believed (" + $script:fileReads + " reads)")
# A setting outside its range refuses the whole override: nothing is read as the default in its place.
Set-CacheOverride '"decisions.store.cacheMaxFolders":0'
Check (Throws { Get-HordeDecisionRecords -Root $r } "cacheMaxFolders") "a limit of 0 folders is refused by name, not read as the default"
Remove-Item -LiteralPath $overridePath -Force

} finally {
    $env:HORDE_HOME = $keepHome
    if ((Split-Path -Leaf $script:work) -match '\Ahorde-decisions-cache-test-[0-9a-f]{32}\z' -and (Test-Path -LiteralPath $script:work)) { Remove-Item -LiteralPath $script:work -Recurse -Force }
}
Check (-not (Test-Path -LiteralPath $script:work)) "the suite's temp folder is removed"

Complete-HordeSuite -Success "the decisions list reads and checks only what changed, and sees every change at once"
