# Mutations of tools/NightlyNet.ps1 for the installer as the net's third default repo (T-0564): it is in the default -Repos, and it
# alone runs in a venv of its own, so its pinned requirements never touch the shared python Universal runs in. Run:
# powershell -File tools\Mutate.ps1 -Spec test\mutations\nightly-net-installer.psd1
# test\test-nightly-net.ps1 must fail for every one of them.
@{
    Target = "tools\NightlyNet.ps1"
    Suite  = "test\test-nightly-net.ps1"
    Mutations = @(
        @{ Name = "installer-dropped-from-the-default-repos"
           Find = ', "OrahVision/installer:pytest:master"),'
           Replace = '),' }
        @{ Name = "no-repo-runs-in-a-venv-by-default"
           Find = '[string[]]$VenvRepos = @("OrahVision/installer"),'
           Replace = '[string[]]$VenvRepos = @(),' }
        @{ Name = "venv-never-handed-to-the-wrap"
           Find = 'if (@($VenvRepos) -contains $Ctx.repo) { return @("-Venv"'
           Replace = 'if ($false) { return @("-Venv"' }
        @{ Name = "every-repo-gets-the-venv"
           Find = 'if (@($VenvRepos) -contains $Ctx.repo) { return @("-Venv"'
           Replace = 'if ($true) { return @("-Venv"' }
        @{ Name = "flake8-runs-in-the-shared-python"
           Find = '(@("-Tree", $tree, "-Mode", "flake8") + @(Get-NightlyVenvArgs $Ctx))'
           Replace = '@("-Tree", $tree, "-Mode", "flake8")' }
    )
}
