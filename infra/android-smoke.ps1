param([Parameter(Mandatory)][string]$Device, [switch]$Resume, [switch]$WithSeats, [switch]$WithMembership)
$ErrorActionPreference = 'Stop'
if ($Device -notmatch '^emulator-\d+$') { throw 'Use a local Android emulator.' }
$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
function Read-LefyiScreen {
  $result = & $adb -s $Device shell uiautomator dump /data/local/tmp/lefyi.xml
  if ($result -notmatch 'dumped to' -or !$result) { return }
  [xml]$screen = (& $adb -s $Device shell cat /data/local/tmp/lefyi.xml)
  return $screen.SelectNodes('//node[@package="dev.lefyi.lefyi"]')
}
function Select-LefyiControl([string]$Label, [switch]$Inspect) {
  for ($attempt=0; $attempt -lt 8; $attempt++) {
    $nodes = Read-LefyiScreen
    $target = $nodes | Where-Object { $_.'content-desc' -match $Label } | Select-Object -First 1
    if ($target) {
      Write-Output "Found $Label"
      if ($Inspect) { return }
      if ($target.bounds -notmatch '^\[(\d+),(\d+)\]\[(\d+),(\d+)\]$') { throw 'Missing bounds' }
      $x = [int](([int]$Matches[1]+[int]$Matches[3])/2)
      $y = [int](([int]$Matches[2]+[int]$Matches[4])/2)
      & $adb -s $Device shell input tap $x $y
      Start-Sleep -Seconds 1
      return
    }
    Start-Sleep -Seconds 1
  }
  throw "Expected $Label on the current Lefyi screen"
}
function Return-LefyiPage {
  & $adb -s $Device shell input keyevent KEYCODE_BACK
  Start-Sleep -Seconds 2
}
if (!$Resume) { & $adb -s $Device shell am start -S -W -n dev.lefyi.lefyi/.MainActivity }
Start-Sleep -Seconds 3
Select-LefyiControl '^Owner$'
if ((Read-LefyiScreen).'content-desc' -contains 'Switch branch') { Select-LefyiControl 'Switch branch' }
Select-LefyiControl 'Lakeside'
Select-LefyiControl 'Access level .*owner' -Inspect
Select-LefyiControl 'Reserved now' -Inspect
if ($WithSeats) {
  Select-LefyiControl '19:30 .*06:00 next day' -Inspect
  Select-LefyiControl '^Seats$'
  Select-LefyiControl 'DEMO-01' -Inspect
  Select-LefyiControl 'Hold for 10 min'
  Select-LefyiControl 'held until' -Inspect
  Select-LefyiControl 'Unavailable' -Inspect
  & $adb -s $Device shell input keyevent KEYCODE_BACK
}
Select-LefyiControl 'Sign out'
Select-LefyiControl '^Owner$'
Select-LefyiControl 'Lakeside' -Inspect
Select-LefyiControl 'Sign out'
Select-LefyiControl '^Staff$'
if ((Read-LefyiScreen).'content-desc' -contains 'Switch branch') { Select-LefyiControl 'Switch branch' }
if ((Read-LefyiScreen).'content-desc' -match 'Lakeside') { throw 'Unauthorized branch visible' }
Select-LefyiControl 'Central'
Select-LefyiControl 'Access level .*staff' -Inspect
if ($WithMembership) {
  Select-LefyiControl 'Checked in' -Inspect
  Select-LefyiControl '^Students$'
  Select-LefyiControl 'DEMO-001' -Inspect
  Select-LefyiControl 'TEST-RECEPTION' -Inspect
  Return-LefyiPage
}
Select-LefyiControl 'Sign out'
if ($WithMembership) {
  Select-LefyiControl '^Student$'
  if ((Read-LefyiScreen).'content-desc' -contains 'Switch branch') { Select-LefyiControl 'Switch branch' }
  Select-LefyiControl 'Central.*'
  Select-LefyiControl '^My profile$'
  Select-LefyiControl 'DEMO-001' -Inspect
  if ((Read-LefyiScreen).'content-desc' -match 'TEST-RECEPTION') { throw 'An unrelated student profile was displayed' }
  Select-LefyiControl '^My membership$'
  Select-LefyiControl 'Seat PILOT-01' -Inspect
  Return-LefyiPage
  Select-LefyiControl '^Attendance$'
  Select-LefyiControl 'Recent visits' -Inspect
  Return-LefyiPage
  Return-LefyiPage
  Select-LefyiControl 'Sign out'
}
Select-LefyiControl 'Choose a demo role' -Inspect
