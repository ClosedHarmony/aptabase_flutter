$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class AptabaseSmokeWindow {
    [DllImport("user32.dll")]
    public static extern bool ShowWindowAsync(IntPtr handle, int command);
}
'@

$log = [IO.Path]::GetTempFileName()
$start = [Diagnostics.ProcessStartInfo]::new((Join-Path $PSScriptRoot 'build/windows/x64/runner/Debug/example.exe'))
$start.UseShellExecute = $false
$start.EnvironmentVariables['APTABASE_SMOKE_LOG'] = $log
$app = [Diagnostics.Process]::Start($start)
function Wait-AptabaseSmokeEvent([string]$line) {
    $deadline = [DateTime]::UtcNow.AddSeconds(30)
    do {
        $app.Refresh()
        if ($app.HasExited) { throw 'Smoke application exited early' }
        if ($app.MainWindowHandle -ne 0 -and (Get-Content $log) -contains $line) { return }
        Start-Sleep -Milliseconds 100
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "Missing event $line"
}
try {
    Wait-AptabaseSmokeEvent 'smoke_ready manual 1'
    $window = $app.MainWindowHandle
    [void][AptabaseSmokeWindow]::ShowWindowAsync($window, 6)
    Wait-AptabaseSmokeEvent 'app_background automatic 1'
    [void][AptabaseSmokeWindow]::ShowWindowAsync($window, 9)
    Wait-AptabaseSmokeEvent 'app_foreground automatic 1'
    $changes = Get-Content $log | Where-Object { $_ -match '^app_(background|foreground) ' }
    if (($changes -join ',') -ne 'app_background automatic 1,app_foreground automatic 1') {
        throw 'Unexpected sequence of visibility events'
    }
} finally {
    Get-Content $log
    if (!$app.HasExited) {
        [void]$app.CloseMainWindow()
        if (!$app.WaitForExit(5000)) { $app.Kill() }
    }
    Remove-Item -LiteralPath $log
}
