# Installs a newer version over an older one that is still running. Mode normal: opened by double-click. Mode admin: "Run as administrator".
# Mode locked: not running, but another program (antivirus, a stuck helper) holds one of its files open, which can't be stopped.
param([string]$From, [string]$To, [ValidateSet('normal','admin','locked')][string]$Mode)
$ErrorActionPreference = 'Stop'
foreach ($v in $From, $To) { if ($v -notmatch '^\d+\.\d+\.\d+$') { throw 'bad version' } }
New-Item -ItemType Directory -Force C:\t | Out-Null
$name = "PREPP'D Parcels"; $dir = "$env:LOCALAPPDATA\Programs\preppd-parcels"; $exe = "$dir\$name.exe"
function Run-Normal($file, $arguments = '') {
  $cmd = "C:\t\run-$([guid]::NewGuid().ToString('N')).cmd"
  Set-Content $cmd "@start `"`" `"$file`" $arguments" -Encoding ascii
  runas /trustlevel:0x20000 /machine:amd64 $cmd | Out-Null
}
function Install-Dir { $k = Get-ChildItem HKCU:\Software -ErrorAction SilentlyContinue | Where-Object { $_.GetValue('ShortcutName') -eq $name } | Select-Object -First 1; if ($k) { $k.GetValue('InstallLocation') } else { $dir } }
function Version { try { (Get-Content "$(Install-Dir)\resources\app\package.json" -Raw | ConvertFrom-Json).version } catch { 'none' } }
function Install($v) {
  $n = "PREPPD-Parcels-Setup-$v"
  curl.exe -sSfL --retry 3 -o "C:\t\$n.exe" "https://github.com/$env:GITHUB_REPOSITORY/releases/download/v$v/$n.exe"; if ($LASTEXITCODE) { throw "can't download $v" }
  Run-Normal "C:\t\$n.exe" '/S'; Start-Sleep 5
  $end = (Get-Date).AddSeconds(240); while ((Get-Process -Name $n -ErrorAction SilentlyContinue) -and (Get-Date) -lt $end) { Start-Sleep 2 }
  Start-Sleep 3; Write-Host "after installing ${v}: version on disk is $(Version)"
}
Install $From
if ((Version) -ne $From) { throw "couldn't install $From" }
if ($Mode -eq 'locked') { $lock = [IO.File]::Open("$dir\resources\app\server\server.js", 'Open', 'Read', 'None') }
else { if ($Mode -eq 'admin') { Start-Process $exe } else { Run-Normal $exe }; Start-Sleep 60 }
Write-Host "running before: $((Get-Process | Where-Object { $_.Path -like "$dir\*" } | Group-Object Name | ForEach-Object { "$($_.Name) x$($_.Count)" }) -join ', ')"
Install $To
Write-Host "running after: $((Get-Process | Where-Object { $_.Path -like "$dir\*" } | Group-Object Name | ForEach-Object { "$($_.Name) x$($_.Count)" }) -join ', ')"
Write-Host "installed in: $(Install-Dir)"; Get-ChildItem (Split-Path $dir) | ForEach-Object { Write-Host "folder: $($_.Name)" }
if ((Version) -ne $To) { throw "FAIL  $Mode - $To did not replace $From" }
Write-Host "PASS  $Mode - $To replaced $From"
# It must open, and the desktop icon must lead to the new copy
$link = (New-Object -ComObject WScript.Shell).CreateShortcut("$([Environment]::GetFolderPath('Desktop'))\$name.lnk").TargetPath
if ($link -ne "$(Install-Dir)\$name.exe") { throw "FAIL  the desktop icon leads to $link" }; Write-Host 'PASS  the desktop icon leads to the new version'
Run-Normal $link; $end = (Get-Date).AddSeconds(120); $log = "$env:APPDATA\PREPPD Parcels\app.log"
while (-not (Select-String -Path $log -Pattern 'Ready in' -Quiet -ErrorAction SilentlyContinue)) { if ((Get-Date) -gt $end) { Get-Content $log -Tail 20; throw 'FAIL  it does not open' }; Start-Sleep 2 }
Write-Host 'PASS  it opens'
if ($lock) { # when the file is free again, the next install must work too and clear the left-over folder
  $lock.Close(); Install $To
  Get-ChildItem (Split-Path $dir) | ForEach-Object { Write-Host "folder at the end: $($_.Name)" }
  if ((Version) -ne $To) { throw 'FAIL  installing again' }; Write-Host 'PASS  installs again afterwards'
}
