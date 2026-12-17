# Installs the app like a customer would, opens it, makes it look like an older version, lets its own updater
# bring it to the live version, and checks that it opens again with its data.
param([ValidateSet('parcels','employee')][string]$App, [string]$Version, [switch]$Staged)
$ErrorActionPreference = 'Stop'
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw 'bad version' }
$main = $App -eq 'parcels'
$name = if ($main) { "PREPP'D Parcels" } else { "PREPP'D Parcels Employee" }
$setup = if ($main) { "PREPPD-Parcels-Setup-$Version.exe" } else { "PREPPD-Parcels-Employee-Setup-$Version.exe" }
$data = if ($main) { "$env:APPDATA\PREPPD Parcels" } else { "$env:APPDATA\$name" }
$log = "$data\app.log"
$out = 'C:\t\out'; New-Item -ItemType Directory -Force $out | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes

function Ok($m) { Write-Host "PASS  $m" }
function Shot($n) {
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $i = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  [System.Drawing.Graphics]::FromImage($i).CopyFromScreen(0, 0, 0, 0, $i.Size); $i.Save("$out\$n.png")
}
function Keep($n) { if (Test-Path $log) { Copy-Item $log "$out\$n.log" -Force } }
function Wait-For($what, $seconds, [scriptblock]$test) {
  $end = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $end) { $r = try { & $test } catch { $null }; if ($r) { Ok $what; return $r }; Start-Sleep 2 }
  Shot 'failed'; Keep 'failed'; if (Test-Path $log) { Get-Content $log -Tail 40 }
  throw "FAIL  $what"
}
# The test machine signs in as administrator, customers usually don't run apps that way (and the database refuses it).
function Run-Normal($file, $arguments = '') {
  $cmd = "C:\t\run-$([guid]::NewGuid().ToString('N')).cmd"
  Set-Content $cmd "@start `"`" `"$file`" $arguments" -Encoding ascii
  runas /trustlevel:0x20000 /machine:amd64 $cmd | Out-Host
}
$exe = "$env:LOCALAPPDATA\Programs"
function Find-Exe { Get-ChildItem $exe -Recurse -Filter "$name.exe" -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName }
function Procs { Get-Process | Where-Object { $_.Path -and $_.Path.StartsWith((Split-Path (Find-Exe))) } }
function Window { Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1 }
function Stop-App {
  $w = Window; if ($w) { $w.CloseMainWindow() | Out-Null }
  $end = (Get-Date).AddSeconds(40)
  while ((Procs) -and (Get-Date) -lt $end) { Start-Sleep 1 }
  if (Procs) { Write-Host 'NOTE  the app did not close by itself in 40 s; stopping it'; Procs | Stop-Process -Force; Start-Sleep 3 }
}
function Login-Page {
  foreach ($c in Get-NetTCPConnection -State Listen -LocalAddress 127.0.0.1 | Where-Object { $_.OwningProcess -in (Procs).Id -and $_.LocalPort -ne 54330 }) {
    try { if ((Invoke-WebRequest "http://localhost:$($c.LocalPort)/login" -TimeoutSec 20).StatusCode -eq 200) { return $true } } catch {}
  }
}
function Db($sql) {
  $app = Join-Path (Split-Path (Find-Exe)) 'resources\app'
  $js = "const {Client}=require('pg');const c=JSON.parse(require('fs').readFileSync(process.argv[1],'utf8'));(async()=>{const d=new Client({host:'127.0.0.1',port:54330,user:'preppd',password:c.pgPassword,database:'postex'});await d.connect();const r=await d.query(process.argv[2]);console.log(JSON.stringify(r.rows??[]));await d.end()})().catch(e=>{console.error(e.message);process.exit(1)})"
  Push-Location $app; try { $r = node -e $js "$data\config.json" $sql; if ($LASTEXITCODE) { throw 'database question failed' }; $r } finally { Pop-Location }
}
function Installed-Version {
  $r = Join-Path (Split-Path (Find-Exe)) 'resources'
  if (Test-Path "$r\app\package.json") { return (Get-Content "$r\app\package.json" -Raw | ConvertFrom-Json).version }
  Remove-Item C:\t\look -Recurse -Force -ErrorAction SilentlyContinue
  npx --yes "@electron/asar@3" extract "$r\app.asar" C:\t\look | Out-Null
  (Get-Content C:\t\look\package.json -Raw | ConvertFrom-Json).version
}

# 1. Install and open. Employees get it over the version that is live now.
if (-not $main) {
  $was = Invoke-RestMethod "https://github.com/$env:GITHUB_REPOSITORY/releases/latest/download/employee.json" -Headers @{ Accept = '*/*' }
  if ($was -is [byte[]]) { $was = [Text.Encoding]::UTF8.GetString($was) }; if ($was -is [string]) { $was = $was | ConvertFrom-Json }
  if ($was.version -ne $Version) {
    curl.exe -sSfL --retry 3 -o C:\t\live.exe "https://github.com/$env:GITHUB_REPOSITORY/releases/download/$($was.file)"; if ($LASTEXITCODE) { throw "can't download the live version" }
    Run-Normal 'C:\t\live.exe' '/S'
    Wait-For "the live version $($was.version) installs first" 300 { (Find-Exe) -and -not (Get-Process -Name live -ErrorAction SilentlyContinue) } | Out-Null
    Start-Sleep 3
  }
}
$url = "https://github.com/$env:GITHUB_REPOSITORY/releases/download/v$Version/$setup"
curl.exe -sSfL --retry 3 -o "C:\t\$setup" $url; if ($LASTEXITCODE) { throw "can't download $url" }
Run-Normal "C:\t\$setup" '/S'
Start-Sleep 5
Wait-For 'installs' 400 {
  if (-not (Find-Exe) -or (Get-Process -Name ($setup -replace '\.exe$','') -ErrorAction SilentlyContinue)) { return $false }
  $r = Join-Path (Split-Path (Find-Exe)) 'resources'
  ((Test-Path "$r\app\package.json") -or (Test-Path "$r\app.asar")) -and (Installed-Version) -eq $Version
} | Out-Null
Start-Sleep 3
if ((Installed-Version) -ne $Version) { throw 'wrong version installed' }
# The program file carries the PREPP'D logo and name (desktop icon, taskbar, Task Manager), not Electron's
$i = [System.Drawing.Icon]::ExtractAssociatedIcon((Find-Exe)).ToBitmap(); $i.Save("$out\icon.png"); $c = $i.GetPixel(16, 2)
$label = (Get-Item (Find-Exe)).VersionInfo.FileDescription
if ([Math]::Abs($c.R - 214) + [Math]::Abs($c.G - 118) + [Math]::Abs($c.B - 127) -gt 40 -or $label -ne $name) { throw "FAIL  wrong logo or name: $c, $label" }; Ok "has the PREPP'D logo and name"
if (-not (Window)) { Run-Normal (Find-Exe) }
Wait-For 'opens a window' 120 { Window } | Out-Null
if ($main) {
  Wait-For 'server and database start, login page answers' 240 { Login-Page } | Out-Null
  Start-Sleep 15
  Db "create table update_test(v text)" | Out-Null
  Db "insert into update_test values ('kept — اردو')" | Out-Null
  $key = (Get-FileHash "$data\config.json").Hash
} else { Start-Sleep 10; Set-Content "$data\keep.txt" 'kept' }
Shot '1-first-start'; Keep '1-first-start'
Stop-App; Ok 'closes'
if ($main) { if (-not (Select-String -Path $log -Pattern 'stopped \(0\)' -Quiet)) { Get-Content $log -Tail 15; throw 'FAIL  the database was not stopped cleanly' }; Ok 'database stopped cleanly' }

function Find-Button($text) {
  $ids = (Get-Process -Name $name -ErrorAction SilentlyContinue).Id
  foreach ($w in [Windows.Automation.AutomationElement]::RootElement.FindAll('Children', [Windows.Automation.Condition]::TrueCondition)) {
    if ($w.Current.ProcessId -notin $ids) { continue }
    $b = $w.FindFirst('Descendants', (New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::NameProperty, $text)))
    if ($b) { return $b }
  }
}

# The employee's code: typed once, then never asked for again, however the app was closed
function Find-Edit {
  $id = (Window).Id; if (-not $id) { return }
  foreach ($w in [Windows.Automation.AutomationElement]::RootElement.FindAll('Children', [Windows.Automation.Condition]::TrueCondition)) {
    if ($w.Current.ProcessId -ne $id) { continue }
    $w.FindFirst('Descendants', (New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::Edit)))
  }
}
function Never-Asked($how) {
  Wait-For "knows the code after $how" 90 { Select-String -Path $log -Pattern 'saved code: ok' -Quiet } | Out-Null
  Start-Sleep 6; Shot "code-$($how -replace '\W','-')"; Keep "code-$($how -replace '\W','-')"
  if (Find-Button 'Link this computer') { throw "FAIL  asks for the code again after $how" }
}
function Copy-Db($sql) {
  $d = "$data\parcels"; $port = (Get-Content "$d\db\postmaster.pid")[3]
  $js = "const {Client}=require('pg');const c=JSON.parse(require('fs').readFileSync(process.argv[1],'utf8'));(async()=>{const d=new Client({host:'127.0.0.1',port:+process.argv[3],user:'preppd',password:c.pgPassword,database:'postex'});await d.connect();const r=await d.query(process.argv[2]);console.log(JSON.stringify(r.rows??[]));await d.end()})().catch(e=>{console.error(e.message);process.exit(1)})"
  Push-Location (Join-Path (Split-Path (Find-Exe)) 'resources\app'); try { $r = node -e $js "$d\config.json" $sql $port; if ($LASTEXITCODE) { throw 'database question failed' }; $r } finally { Pop-Location }
}
function Own-Copy($how) {
  Wait-For "own copy opens after $how" 180 { Select-String -Path $log -Pattern 'own copy: ready' -Quiet } | Out-Null
  Wait-For "parcels screens after $how" 90 { Find-Button 'Orders' } | Out-Null
  if ((Copy-Db 'select name from "City" where id = ''t1''') -notmatch 'Testpur') { throw "FAIL  the employee's data is gone after $how" }; Ok "data is there after $how"
}
if (-not $main -and $env:CODE) {
  Run-Normal (Find-Exe)
  Wait-For 'asks for the code the first time' 120 { Find-Button 'Link this computer' } | Out-Null
  $edit = Wait-For 'has a box for the code' 30 { Find-Edit }
  $edit.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($env:CODE); Start-Sleep 1
  (Find-Button 'Link this computer').GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
  $end = (Get-Date).AddSeconds(60)
  while (-not ((Test-Path "$data\code.bin") -and (Test-Path "$data\code.win")) -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 100 }
  Procs | Stop-Process -Force # like a laptop that is switched off right after typing the code
  if (-not (Test-Path "$data\code.win")) { Shot 'failed'; throw 'FAIL  the code was not saved' }
  foreach ($f in 'code.bin', 'code.win') { if ([Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes("$data\$f")).Contains($env:CODE.Split('-')[0])) { throw "FAIL  $f is readable" } }
  Start-Sleep 3; Run-Normal (Find-Exe); Never-Asked 'a sudden stop'
  Stop-App; Run-Normal (Find-Exe); Never-Asked 'a normal close'
  Stop-App; Remove-Item "$data\Local State" -Force; Run-Normal (Find-Exe); Never-Asked 'losing the key file'
  # The owner's computer is off (there is none here): work starts anyway, and goes on after closing
  $go = Wait-For 'offers to work without the owner' 120 { Find-Button 'Start working now' }
  Shot 'alone-offer'; $go.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
  Wait-For 'works without the owner' 240 { Select-String -Path $log -Pattern "own copy: started without the owner" -Quiet } | Out-Null
  Wait-For 'shows the parcels screens' 90 { Find-Button 'Orders' } | Out-Null
  Start-Sleep 5; Shot 'alone-open'; Keep 'alone-open'
  Copy-Db 'insert into "City" (id, name) values (''t1'', ''Testpur'')'
  Select-String -Path $log -Pattern 'second copy' | ForEach-Object { Write-Host $_.Line }
  Stop-App; Remove-Item "$data\code.win" -Force; Run-Normal (Find-Exe); Never-Asked 'losing the second copy'; Own-Copy 'a normal close'
  Wait-For 'makes the second copy again' 60 { Test-Path "$data\code.win" } | Out-Null
  Procs | Stop-Process -Force; Start-Sleep 3; Run-Normal (Find-Exe); Own-Copy 'a sudden stop'
  Stop-App
  if (-not (Select-String -Path $log -Pattern 'stopped \(0\)' -Quiet)) { Get-Content $log -Tail 15; throw 'FAIL  the database was not stopped cleanly' }; Ok 'database stopped cleanly'
}

# The app lock: opens locked when a password is set, and Windows Hello can be asked for (test machines have no fingerprint reader)
Copy-Item "$PSScriptRoot\app-lock.json" "$data\app-lock.json"
Run-Normal (Find-Exe)
Wait-For 'opens locked when a password is set' 120 { Find-Button 'Unlock' } | Out-Null
Wait-For 'Windows answers about fingerprint, face or PIN' 60 { Select-String -Path $log -Pattern 'Windows Hello (Available|DeviceNotPresent|NotConfiguredForUser|DisabledByPolicy|DeviceBusy)' -Quiet } | Out-Null
(Select-String -Path $log -Pattern 'Windows Hello').Line | Write-Host
Start-Sleep 5; Shot '1b-locked'; Keep '1b-locked'
Add-Type -Namespace T -Name W -MemberDefinition '[DllImport("user32.dll")]public static extern bool SetForegroundWindow(IntPtr h);[DllImport("user32.dll")]public static extern bool SetCursorPos(int x,int y);[DllImport("user32.dll")]public static extern void mouse_event(uint f,uint x,uint y,uint d,UIntPtr e);'
function Opened { Select-String -Path $log -Pattern 'lock: opened' -Quiet }
(New-Object -ComObject WScript.Shell).AppActivate((Window).Id) | Out-Null; [T.W]::SetForegroundWindow((Window).MainWindowHandle) | Out-Null; Start-Sleep 2
[System.Windows.Forms.SendKeys]::SendWait('wrong-pass{ENTER}'); Start-Sleep 3
if (Opened) { throw 'FAIL  a wrong password opened it' }; Shot '1c-wrong'
[System.Windows.Forms.SendKeys]::SendWait('^a'); [System.Windows.Forms.SendKeys]::SendWait('test-pass-1{ENTER}'); Start-Sleep 4
if (Opened) { Ok 'typing works without clicking the box first' } else {
  Shot '1d-noclick'; throw 'FAIL  typing needs a click in the box first'
}
Wait-For 'the password opens it' 30 { Opened } | Out-Null
Start-Sleep 3; Shot '1e-opened'
Stop-App; Remove-Item "$data\app-lock.json"

# Run as administrator (this test machine's own sign-in), which the database used to refuse
if ($main) {
  Start-Process (Find-Exe)
  Wait-For 'also works as administrator' 120 { Login-Page } | Out-Null
  Stop-App
}

# 2. Make it look older, so the new version counts as new. Staged: it isn't live yet, so the old copy looks at the hidden
#    release instead (staged.mjs). The version it installs has the normal address again.
$r = Join-Path (Split-Path (Find-Exe)) 'resources'
$p = "$r\app\package.json"
[IO.File]::WriteAllText($p, (Get-Content $p -Raw).Replace("`"$Version`"", '"0.0.1"'))
if ($Staged) {
  $s = if ($main) { "$r\app\desktop\update-source.json" } else { "$r\app\main.cjs" }
  $t = Get-Content $s -Raw -Encoding utf8; $real = "https://github.com/$env:GITHUB_REPOSITORY/releases"
  if (-not $t.Contains($real)) { throw 'update address not found' }
  [IO.File]::WriteAllText($s, $t.Replace($real, 'http://127.0.0.1:8099'))
  Start-Process node -ArgumentList "`"$PSScriptRoot\staged.mjs`"", $Version -WindowStyle Hidden
}
if ((Installed-Version) -ne '0.0.1') { throw 'could not make the old copy' }

# 3. Open the old copy; its own updater must find, download, check and offer the new version
Run-Normal (Find-Exe)
$button = Wait-For 'offers the update' 420 {
  $ids = (Get-Process -Name $name -ErrorAction SilentlyContinue).Id
  foreach ($w in [Windows.Automation.AutomationElement]::RootElement.FindAll('Children', [Windows.Automation.Condition]::TrueCondition)) {
    if ($w.Current.ProcessId -notin $ids) { continue }
    $b = $w.FindFirst('Descendants', (New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::NameProperty, 'Update now')))
    if ($b) { return $b }
  }
}
Shot '2-offer'; Keep '2-offer'
$button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()

# 4. It must install, open again by itself and still have everything
Wait-For 'installs the new version by itself' 300 { (Find-Exe) -and (Installed-Version) -eq $Version } | Out-Null
Wait-For 'opens again by itself' 180 { Window } | Out-Null
if ($main) {
  Wait-For 'works after the update' 240 { Login-Page } | Out-Null
  if ((Db 'select v from update_test') -notmatch 'kept') { throw 'FAIL  the data is gone' }; Ok 'data is still there'
  if ((Get-FileHash "$data\config.json").Hash -ne $key) { throw 'FAIL  the keys changed' }; Ok 'keys unchanged'
  if (-not (Get-ChildItem ([Environment]::GetFolderPath('MyDocuments')) -Recurse -Filter '*-before-update.tar.gz')) { throw 'FAIL  no backup before the update' }; Ok 'backup made before the update'
} else { if ($env:CODE) { Never-Asked 'the update'; Own-Copy 'the update' }; if ((Get-Content "$data\keep.txt") -ne 'kept') { throw 'FAIL  settings are gone' }; Ok 'settings are still there' }
Start-Sleep 45
Shot '3-after-update'; Keep '3-after-update'
if (-not (Window)) { throw 'FAIL  the app closed again' }
if ((Test-Path $log) -and (Select-String -Path $log -Pattern 'downloading' -Quiet)) { throw 'FAIL  it tries to update again' }; Ok 'does not update again'
Write-Host "`nAll checks passed for $name $Version"
