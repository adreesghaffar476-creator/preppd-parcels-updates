# Installs a newer version over an older one that is still running. Mode normal: opened by double-click. Mode admin: "Run as administrator".
param([string]$From, [string]$To, [ValidateSet('normal','admin')][string]$Mode)
$ErrorActionPreference = 'Stop'
foreach ($v in $From, $To) { if ($v -notmatch '^\d+\.\d+\.\d+$') { throw 'bad version' } }
New-Item -ItemType Directory -Force C:\t | Out-Null
$name = "PREPP'D Parcels"; $dir = "$env:LOCALAPPDATA\Programs\preppd-parcels"; $exe = "$dir\$name.exe"
function Run-Normal($file, $arguments = '') {
  $cmd = "C:\t\run-$([guid]::NewGuid().ToString('N')).cmd"
  Set-Content $cmd "@start `"`" `"$file`" $arguments" -Encoding ascii
  runas /trustlevel:0x20000 /machine:amd64 $cmd | Out-Null
}
function Version { try { (Get-Content "$dir\resources\app\package.json" -Raw | ConvertFrom-Json).version } catch { 'none' } }
function Install($v) {
  $n = "PREPPD-Parcels-Setup-$v"
  curl.exe -sSfL --retry 3 -o "C:\t\$n.exe" "https://github.com/$env:GITHUB_REPOSITORY/releases/download/v$v/$n.exe"; if ($LASTEXITCODE) { throw "can't download $v" }
  Run-Normal "C:\t\$n.exe" '/S'; Start-Sleep 5
  $end = (Get-Date).AddSeconds(240); while ((Get-Process -Name $n -ErrorAction SilentlyContinue) -and (Get-Date) -lt $end) { Start-Sleep 2 }
  Start-Sleep 3; Write-Host "after installing ${v}: version on disk is $(Version)"
}
Install $From
if ((Version) -ne $From) { throw "couldn't install $From" }
if ($Mode -eq 'admin') { Start-Process $exe } else { Run-Normal $exe }
Start-Sleep 60
Write-Host "running before: $((Get-Process | Where-Object { $_.Path -like "$dir\*" } | Group-Object Name | ForEach-Object { "$($_.Name) x$($_.Count)" }) -join ', ')"
Install $To
Write-Host "running after: $((Get-Process | Where-Object { $_.Path -like "$dir\*" } | Group-Object Name | ForEach-Object { "$($_.Name) x$($_.Count)" }) -join ', ')"
if ((Version) -ne $To) { throw "FAIL  $Mode - $To did not replace $From" }
Write-Host "PASS  $Mode - $To replaced $From while it was running"
