# Mutations of tools/NightlyNet.ps1's report and mail-copy write sites (T-0577): the report FILE is never cut, the tell is given the mail copy, a mail copy
# that cannot be written falls back to the full report. Each is caught by the end-to-end nights of test\test-nightly-net.ps1. Run:
# powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-net-mail-tool.psd1
@{
    Target = "tools\NightlyNet.ps1"
    Suite  = "test\test-nightly-net.ps1"
    Mutations = @(
        @{ Name = 'report-file-cut-again'
           Find = '$mailFile = Get-HordeNightlyMailPath -ReportPath $file'
           Replace = 'if ($body.Length -gt $MailLimit) { $body = $body.Substring(0, $MailLimit) + " ...cut" }; $mailFile = Get-HordeNightlyMailPath -ReportPath $file' }
        @{ Name = 'tell-given-the-full-file'
           Find = '$told = Send-NightlyReport $tellFile $file'
           Replace = '$told = Send-NightlyReport $file $file' }
        @{ Name = 'second-site-leaves-the-mail-copy-stale'
           Find = '            $tellFile = Write-NightlyMailCopy -Body $body -File $file -MailFile $mailFile'
           Replace = '            $tellFile = $mailFile' }
        @{ Name = 'mail-copy-failure-fails-the-night'
           Find = '        return $File'
           Replace = '        throw "mail copy"' }
    )
}
