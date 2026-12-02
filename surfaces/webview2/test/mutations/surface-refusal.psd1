# Mutations of surfaces/webview2/Surface.ps1's refusal of every runtime but Windows PowerShell 5.1 (T-0544). Run:
#   powershell -File tools\Mutate.ps1 -Spec surfaces\webview2\test\mutations\surface-refusal.psd1
# surfaces\webview2\test\test-webview2-refusal.ps1 must fail for each. It opens no window and loads none of the engine.
@{
    Target = "surfaces\webview2\Surface.ps1"
    Suite  = "surfaces\webview2\test\test-webview2-refusal.ps1"
    Mutations = @(
        @{ Name = "every-runtime-is-let-through"
           Find = 'if ($Edition -ceq "Desktop") { return "" }'
           Replace = 'if ($true) { return "" }' }
        @{ Name = "the-refusal-is-not-in-words"
           Find = 'return ("the window surface runs under Windows PowerShell 5.1 only, and this is PowerShell "'
           Replace = 'return ("this runtime failed, and this is PowerShell "' }
        @{ Name = "the-library-load-goes-on-after-the-refusal"
           Find = 'if ($wrongRuntime -ne "") { return $wrongRuntime }'
           Replace = 'if ($false) { return $wrongRuntime }' }
        @{ Name = "opening-a-window-goes-on-after-the-refusal"
           Find = 'if ($wrongRuntime -ne "") { return (& $fail $wrongRuntime) }'
           Replace = 'if ($false) { return (& $fail $wrongRuntime) }' }
    )
}
