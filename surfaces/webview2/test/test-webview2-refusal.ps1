# DOES THE WINDOW SURFACE REFUSE, IN WORDS, A RUNTIME IT CANNOT RUN UNDER?
#
# The window surface is Windows PowerShell 5.1 only (T-0544): its native form is compiled with
# Add-Type -ReferencedAssemblies System.Windows.Forms, which on .NET 10 (PowerShell 7) stops with
# CS0012 ('Component' needs System.ComponentModel.Primitives) - measured 2026-12-02, and the full
# window suite had never been green under 7. The decision is to refuse there, before anything is
# compiled, as channels/chat/Photo.ps1 and files/Key.ps1 refuse under 7, and not to add Core references.
#
# This suite runs in BOTH shells: the refusal takes -Edition, so each edition is asked from either one.
# It opens no window and loads none of the engine.

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $here))
. (Join-Path $root "test\lib\Suite.ps1")
trap { Register-HordeSuiteError $_; continue }
. (Join-Path $root "surfaces\Port.ps1")
. (Join-Path $root "surfaces\webview2\Surface.ps1")

function Test-EngineLoaded { return (@([System.AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -like "Microsoft.Web.WebView2*" }).Count -gt 0) }

Write-Host ""
Write-Host "--- the refusal names the runtime ---" -ForegroundColor Cyan
$desktop = Get-HordeWebView2RuntimeRefusal -Edition "Desktop"
$core = Get-HordeWebView2RuntimeRefusal -Edition "Core" -Version "7.6.6"
Check ($desktop -ceq "") "Windows PowerShell 5.1 (Desktop) is not refused"
Check ($core -cmatch "Windows PowerShell 5\.1 only") "the Core edition is refused, naming Windows PowerShell 5.1 as the only runtime"
Check ($core.Contains("PowerShell 7.6.6") -and $core.Contains("powershell.exe")) "and it says which version it saw and which program to run instead"
Check ((Get-HordeWebView2RuntimeRefusal -Edition "core") -cne "") "an edition spelled any other way than Desktop is refused too"
Check ($core -cmatch '\A[\x20-\x7e]+\z') "the words are ASCII"

Write-Host ""
Write-Host "--- the refusal comes before anything is compiled or loaded ---" -ForegroundColor Cyan
$said = Import-HordeWebView2Libraries -Edition "Core"
Check ($said -cmatch "Windows PowerShell 5\.1 only") "loading the libraries under Core answers with the refusal, not a compile error"
Check ($said -cnotmatch "CS0012") "and the answer is not the compiler's"
Check ($null -eq ("HordeSurfaceForm" -as [type]) -or ("" + $PSVersionTable.PSEdition) -ceq "Desktop") "no form class was compiled by the refused load"
Check (-not (Test-EngineLoaded)) "none of the engine's files was loaded by it"
$opened = Open-HordeWebView2Surface -Spec ([pscustomobject]@{}) -Edition "Core"
Check ($opened.state -ceq "failed" -and $opened.reason -cmatch "Windows PowerShell 5\.1 only") "opening a window under Core answers failed, with the same words, not a crash"
Check (-not (Test-EngineLoaded)) "and still none of the engine's files was loaded"

Complete-HordeSuite -Success "the window surface refuses a runtime other than Windows PowerShell 5.1, in words, before it compiles anything"
