param(
    [Parameter(Mandatory)][ValidatePattern('^emulator-\d+$')][string]$Serial,
    [Parameter(Mandatory)][string]$Apk
)
$ErrorActionPreference = 'Stop'
$package = 'cn.luotopia.qa.apt_lifecycle_probe'
$activity = "$package/.MainActivity"
function Invoke-ProbeDevice {
    $output = adb -s $Serial @args
    if ($LASTEXITCODE -ne 0) { throw 'Android emulator command failed' }
    return $output
}
function Wait-ProbeText([string]$expected) {
    $deadline = [DateTime]::UtcNow.AddSeconds(45)
    do {
        $xml = (Invoke-ProbeDevice exec-out uiautomator dump /dev/tty) -join ''
        if ($xml.Contains($expected)) { return $xml }
        Start-Sleep -Milliseconds 500
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "Missing event $expected"
}
if (Invoke-ProbeDevice shell pm list packages $package) { throw 'Use a clean emulator without the probe installed' }
if ((Invoke-ProbeDevice install -t $Apk) -notcontains 'Success') { throw 'Installation failed' }
try {
    Invoke-ProbeDevice shell am start -W -n $activity
    $null = Wait-ProbeText 'smoke_ready manual 1'
    Invoke-ProbeDevice shell input keyevent KEYCODE_HOME
    Start-Sleep -Seconds 2
    Invoke-ProbeDevice shell am start -W -n $activity
    $tree = Wait-ProbeText 'app_foreground automatic 1'
    $events = [regex]::Matches($tree, 'app_(background|foreground) automatic 1')
    $events.Value
    if (($events.Value -join ',') -ne 'app_background automatic 1,app_foreground automatic 1') {
        throw 'Unexpected Android visibility event sequence'
    }
} finally {
    Invoke-ProbeDevice uninstall $package
}
