# DOES THE NIGHT SAY RIGHT WHAT IT TESTED: THE postmerge-net COMMIT STATUS, ITS TOKEN, ITS POST AND WHAT IT NEVER SAYS? T-0562.
#
# The automated release gate reads one GitHub commit status per tested sha. core/NightlyNet.ps1 decides it
# (Get-HordeNightlyCommitStatus), finds the token (Read-HordeNightlyStatusToken) and posts it (Send-HordeNightlyCommit
# Status, Publish-HordeNightlyCommitStatuses); every sender here is a stand-in, so this suite never reaches GitHub. The
# real tool, driven through a night with a stand-in sender script, is in test/test-nightly-net.ps1 ("T-0562").

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
. (Join-Path $root "test\lib\Suite.ps1")
trap { Register-HordeSuiteError $_; continue }
Set-StrictMode -Version Latest
. (Join-Path $root "core\NightlyNet.ps1")

Write-Host ""
Write-Host "--- T-0562: the commit status the night posts on each tested sha: success, failure or error ---" -ForegroundColor Cyan
function StRow {
    param([string[]]$Newly = @(), [string[]]$Still = @(), [string[]]$NewRed = @(), [string[]]$Skipped = @(), [string[]]$Hung = @(), [int]$Run = 484, [int]$Unrun = 0, [string]$Incomplete = "", [string]$Guards = "green", $Culprits = @())
    return [pscustomobject]@{ repo = "Own/Rep"; tip = "0123456789abcdef0123456789abcdef01234567"; lastTip = "x"; merges = @(); guards = [pscustomobject]@{ state = $Guards; text = "" }
        suiteCount = $Run; unrunCount = $Unrun; incomplete = $Incomplete; culprits = @($Culprits); notes = @(); skipReasons = @{}; pending = @()
        compare = [pscustomobject]@{ newlyRed = @($Newly); stillRed = @($Still); newRed = @($NewRed); fixed = @(); unrun = @(); hung = @($Hung); skipped = @($Skipped) } }
}
$stRep = "2026-12-02.txt"
$s = Get-HordeNightlyCommitStatus -Row (StRow -Still @("a", "b", "c")) -ReportName $stRep
Check ($s.state -ceq "success") ("complete night, nothing newly red, three still red: success (" + $s.state + ")")
Check ($s.description -ceq "night 2026-12-02: 484 run, 0 newly red, 3 still red; report 2026-12-02.txt") ("the description names the counts and the report file (" + $s.description + ")")
Check ((Get-HordeNightlyCommitStatus -Row (StRow) -ReportName $stRep).state -ceq "success") "complete and clean: success"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Skipped @("s1", "s2", "s3")) -ReportName $stRep).state -ceq "success") "units skipped because the night lacks their need do not count against it: success"
$s = Get-HordeNightlyCommitStatus -Row (StRow -Newly @("u1")) -ReportName $stRep
Check ($s.state -ceq "failure" -and $s.description -like "*1 newly red*") ("one newly red: failure (" + $s.state + ")")
$flaky = @([pscustomobject]@{ unit = "u1"; state = "flaky"; sha = ""; merge = $null; runs = 1; between = @("", "") })
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Newly @("u1") -Culprits $flaky) -ReportName $stRep).state -ceq "failure") "a newly red the bisect calls flaky is still a failure"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Culprits $flaky) -ReportName $stRep).state -ceq "failure") "a flaky culprit alone (row inconsistent) is still a failure, never a success"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -NewRed @("n1")) -ReportName $stRep).state -ceq "failure") "a red unit with no verdict last night is red now: failure"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Guards "RED") -ReportName $stRep).state -ceq "failure") "the repo-wide guards RED: failure"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Guards "no repo-wide guard for this repo") -ReportName $stRep).state -ceq "success") "a repo with no guards (pytest) is not penalised for it"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Guards "could not run") -ReportName $stRep).state -ceq "error") "guards that could not run: error"
$s = Get-HordeNightlyCommitStatus -Row (StRow -Run 400 -Unrun 84) -ReportName $stRep
Check ($s.state -ceq "error" -and $s.description -like "*84 not run*") ("units unrun, nothing newly red: error (" + $s.state + ")")
$s = Get-HordeNightlyCommitStatus -Row (StRow -Incomplete "the night ran out before every unit ran") -ReportName $stRep
Check ($s.state -ceq "error" -and $s.description -like "*incomplete*") ("an incomplete night: error (" + $s.state + ")")
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Hung @("h1")) -ReportName $stRep).state -ceq "error") "a unit that hung is unproven: error"
Check ((Get-HordeNightlyCommitStatus -Row (StRow -Newly @("u1") -Unrun 5 -Incomplete "x") -ReportName $stRep).state -ceq "failure") "newly red beats incomplete: failure, the red is the news"
$ugly = StRow -Newly @("u1") -Still (1..400 | ForEach-Object { "u" + $_ })
$s = Get-HordeNightlyCommitStatus -Row $ugly -ReportName ("2026-12-02" + [string][char]0xE9 + "x" * 200 + ".txt")
Check ($s.description.Length -le 140) ("the description is at most 140 characters (" + $s.description.Length + ")")
Check ($s.description -cmatch '^[\x20-\x7E]*$') "and plain ASCII"

$stPlant = "PLANTED-STATUS-TOKEN-7f3a9c"
$stDir = Join-Path ([System.IO.Path]::GetTempPath()) ("horde-status-" + [guid]::NewGuid().ToString("N"))
try {
    [void][System.IO.Directory]::CreateDirectory($stDir)
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "Own"
    Check ($t.token -ceq "") "no token file: no token"
    [System.IO.File]::WriteAllText((Join-Path $stDir "github-status.token"), ("  GENERIC-TOKEN-1`r`n"))
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "Own"
    Check ($t.token -ceq "GENERIC-TOKEN-1" -and $t.name -ceq "github-status.token") "only the generic file: it is used, trimmed"
    [System.IO.File]::WriteAllText((Join-Path $stDir "github-status.own.token"), "OWNER-TOKEN-2")
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "Own"
    Check ($t.token -ceq "OWNER-TOKEN-2" -and $t.name -ceq "github-status.own.token") "a per-owner file (owner in lower case) beats the generic one"
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "Other"
    Check ($t.token -ceq "GENERIC-TOKEN-1") "another owner falls back to the generic file"
    [System.IO.File]::WriteAllText((Join-Path $stDir "github-status.own.token"), "   `r`n")
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "Own"
    Check ($t.token -ceq "GENERIC-TOKEN-1") "an empty per-owner file is no token: the generic one is used"
    Remove-Item -LiteralPath (Join-Path $stDir "github-status.token") -Force
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "Own"
    Check ($t.token -ceq "") "an empty per-owner file and no generic one: no token"
    [System.IO.File]::WriteAllText((Join-Path $stDir "github-status.a b.token"), "ODD-OWNER-TOKEN")
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "a b"
    Check ($t.token -ceq "") "an owner name with a character outside letters, digits, dot, dash and underscore reads no file, even one that exists"
    $t = Read-HordeNightlyStatusToken -Dir $stDir -Owner "..\evil"
    Check ($t.token -ceq "") "an owner name with path characters reads no file"
    $t = Read-HordeNightlyStatusToken -Dir (Join-Path $stDir "nope") -Owner "Own"
    Check ($t.token -ceq "") "a missing folder: no token, no error"

    # The post: the request, then what is said of it. A stand-in sender takes the place of GitHub.
    $script:StSeen = @()
    $okSender = { param($Uri, $Headers, $Body, $TimeoutSeconds) $script:StSeen += [pscustomobject]@{ uri = $Uri; headers = $Headers; body = $Body; timeout = $TimeoutSeconds } }
    $line = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha "0123456789abcdef0123456789abcdef01234567" -State "success" -Description "night x" -Token $stPlant -Sender $okSender
    $q = $script:StSeen[0]
    Check ($script:StSeen.Count -eq 1 -and $q.uri -ceq "https://api.github.com/repos/Own/Rep/statuses/0123456789abcdef0123456789abcdef01234567") ("one POST to the statuses url of the sha (" + $q.uri + ")")
    $bj = $q.body | ConvertFrom-Json
    Check ($bj.state -ceq "success" -and $bj.context -ceq "postmerge-net" -and $bj.description -ceq "night x") "the body is the state, the context postmerge-net and the description"
    Check ($q.headers["Authorization"] -ceq ("Bearer " + $stPlant) -and $q.headers["Accept"] -ceq "application/vnd.github+json" -and $q.headers["User-Agent"] -ceq "horde-nightly-net") "the headers: bearer token, accept, user agent"
    Check ($q.timeout -eq 30) "a 30 second timeout"
    Check ($line -like "*posted*" -and $line -like "*Own/Rep*" -and $line -like "*01234567*" -and $line -notlike ("*" + $stPlant + "*")) ("the result line says it was posted and never carries the token (" + $line + ")")
    # A sender that throws, with the token and the header in its own message (a hostile worst case).
    $bad = { param($Uri, $Headers, $Body, $TimeoutSeconds) throw ("The remote server returned an error: (403) Forbidden. Authorization: Bearer " + $Headers["Authorization"].Substring(7) + " " + ("z" * 600)) }
    $line = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha "0123456789abcdef0123456789abcdef01234567" -State "success" -Description "night x" -Token $stPlant -Sender $bad
    Check ($line -like "*NOT posted*" -and $line -like "*403*") ("a failed post says so with its HTTP status (" + $line + ")")
    Check ($line -notlike ("*" + $stPlant + "*") -and $line -notlike "*Bearer*" -and $line -notlike "*Authorization*") "and the line carries neither the token nor a header"
    Check ($line.Length -lt 300) ("and is short (" + $line.Length + ")")
    $bare = { param($Uri, $Headers, $Body, $TimeoutSeconds) throw ("connection to the host failed for " + $Headers["Authorization"].Substring(7) + " after 30 s") }
    $line = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha "0123456789abcdef0123456789abcdef01234567" -State "success" -Description "night x" -Token $stPlant -Sender $bare
    Check ($line -like "*NOT posted*" -and $line -notlike ("*" + $stPlant + "*")) ("a message that holds the bare token is scrubbed of it (" + $line + ")")
    $line = Send-HordeNightlyCommitStatus -Repo "not a repo" -Sha "0123456789abcdef" -State "success" -Description "d" -Token $stPlant -Sender $okSender
    Check ($line -like "*NOT posted*" -and $script:StSeen.Count -eq 1) "a repo name that is not OWNER/REPO is refused before any request"
    $line = Send-HordeNightlyCommitStatus -Repo "Own/Rep" -Sha "../x" -State "success" -Description "d" -Token $stPlant -Sender $okSender
    Check ($line -like "*NOT posted*" -and $script:StSeen.Count -eq 1) "a sha that is not hex is refused before any request"

    # The whole list: one post per repo row, on its tip, each with its owner's token.
    $script:StSeen = @()
    [System.IO.File]::WriteAllText((Join-Path $stDir "github-status.own.token"), "OWNER-TOKEN-2")
    [System.IO.File]::WriteAllText((Join-Path $stDir "github-status.token"), "GENERIC-TOKEN-1")
    $rowA = StRow -Still @("a")
    $rowB = StRow -Newly @("n"); $rowB.repo = "Elsewhere/Two"; $rowB.tip = "fedcba9876543210fedcba9876543210fedcba98"
    $lines = @(Publish-HordeNightlyCommitStatuses -Rows @($rowA, $rowB) -ReportName $stRep -TokenDir $stDir -Sender $okSender)
    Check ($script:StSeen.Count -eq 2) ("two rows, two posts (" + $script:StSeen.Count + ")")
    Check ($script:StSeen[0].headers["Authorization"] -ceq "Bearer OWNER-TOKEN-2" -and $script:StSeen[0].uri -like "*/repos/Own/Rep/statuses/0123456789abcdef*") "the first repo uses its owner's token, on its tip"
    Check ($script:StSeen[1].headers["Authorization"] -ceq "Bearer GENERIC-TOKEN-1" -and $script:StSeen[1].uri -like "*/repos/Elsewhere/Two/statuses/fedcba98*") "the second owner has no file of its own: the generic token"
    Check (($script:StSeen[0].body | ConvertFrom-Json).state -ceq "success" -and ($script:StSeen[1].body | ConvertFrom-Json).state -ceq "failure") "each row gets the state its own night earned"
    Check ((($lines -join "`n") -notlike "*TOKEN-*")) "no returned line carries any token"
    # No token for one owner: nothing posted for that repo, and the line names the repo.
    Remove-Item -LiteralPath (Join-Path $stDir "github-status.token") -Force
    $script:StSeen = @()
    $lines = @(Publish-HordeNightlyCommitStatuses -Rows @($rowA, $rowB) -ReportName $stRep -TokenDir $stDir -Sender $okSender)
    Check ($script:StSeen.Count -eq 1 -and $script:StSeen[0].uri -like "*/repos/Own/Rep/*") "no token for the second owner: only the first repo is posted"
    Check (@($lines | Where-Object { $_ -like "*no status token: no commit status posted*" -and $_ -like "*Elsewhere/Two*" }).Count -eq 1) ("and one line says no token, naming that repo (" + ($lines -join " | ") + ")")
    Remove-Item -LiteralPath (Join-Path $stDir "github-status.own.token") -Force
    $script:StSeen = @()
    $lines = @(Publish-HordeNightlyCommitStatuses -Rows @($rowA, $rowB) -ReportName $stRep -TokenDir $stDir -Sender $okSender)
    Check ($script:StSeen.Count -eq 0 -and @($lines | Where-Object { $_ -like "*no status token: no commit status posted*" }).Count -eq 2) "no token file at all: nothing posted, a line for each repo"
    # A throwing sender never throws out of the list, and the rest still go.
    [System.IO.File]::WriteAllText((Join-Path $stDir "github-status.token"), $stPlant)
    $script:StSeen = @()
    $thrower = { param($Uri, $Headers, $Body, $TimeoutSeconds) if ($Uri -like "*/Own/*") { throw ("boom " + $Headers["Authorization"]) }; $script:StSeen += $Uri }
    $threw = $false; $lines = @()
    try { $lines = @(Publish-HordeNightlyCommitStatuses -Rows @($rowA, $rowB) -ReportName $stRep -TokenDir $stDir -Sender $thrower) } catch { $threw = $true }
    Check (-not $threw) "a sender that throws does not throw out of the list"
    Check ($script:StSeen.Count -eq 1 -and @($lines | Where-Object { $_ -like "*Own/Rep*NOT posted*" }).Count -eq 1) "the failed repo is said, the other repo is still posted"
    Check ((($lines -join "`n") -notlike ("*" + $stPlant + "*")) -and (($lines -join "`n") -notlike "*Bearer*")) "and no line carries the token or the header"
    # A row with no tip is not posted.
    $rowC = StRow; $rowC.tip = ""
    $script:StSeen = @()
    $lines = @(Publish-HordeNightlyCommitStatuses -Rows @($rowC) -ReportName $stRep -TokenDir $stDir -Sender $okSender)
    Check ($script:StSeen.Count -eq 0 -and @($lines | Where-Object { $_ -like "*NOT posted*" }).Count -eq 1) "a repo with no tip sha posts nothing and says so"
} finally { Remove-Item -LiteralPath $stDir -Recurse -Force -ErrorAction SilentlyContinue }
$rpt = New-HordeNightlyReport -Date "2026-12-02" -Repos @((StRow -Still @("a"))) -StatusLines @("STATUS postmerge-net Own/Rep 01234567: success posted")
Check ($rpt -like "*STATUS postmerge-net Own/Rep 01234567: success posted*") "the report carries the status lines it is given"

Complete-HordeSuite -Success "the night's commit status is success only for a complete night with nothing newly red (a flaky red included), failure for any newly red unit, error when the night proves nothing; its description is short ASCII naming the counts and the report; the token comes from a per-owner file, else the generic one, and never reaches a line; a missing token or a throwing sender posts nothing and never fails the night"
