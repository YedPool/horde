# Mutations of the remembered findings in decisions/Rules.ps1 (T-0606). Run:
#   powershell -File tools\Mutate.ps1 -Spec test\mutations\decisions-cache-rules.psd1
# test\test-decisions-cache.ps1 must fail for it: a record checked again on every read.
@{
    Target = "decisions\Rules.ps1"
    Suite  = "test\test-decisions-cache.ps1"
    Mutations = @(
        @{ Name = "findings-never-remembered"
           Find = 'if (-not $Remember) {'
           Replace = 'if ($true) {' }
        @{ Name = "findings-remembered-without-remember"
           Find = 'if (-not $Remember) {'
           Replace = 'if ($false) {' }
    )
}
