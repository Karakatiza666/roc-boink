# Registers the URL scheme notes:// for app.exe, next to this script, for the current user
# (HKCU\Software\Classes\notes); `-Remove` takes it away. The app is started with
# `--route=notes://...` and maps it to its route.
param([switch]$Remove)
$key = 'HKCU:\Software\Classes\notes'
if ($Remove) {
    Remove-Item -Path $key -Recurse -Force -ErrorAction SilentlyContinue
    return
}
$exe = Join-Path $PSScriptRoot 'app.exe'
New-Item -Path $key -Force | Out-Null
Set-ItemProperty -Path $key -Name '(Default)' -Value 'URL:notes'
Set-ItemProperty -Path $key -Name 'URL Protocol' -Value ''
New-Item -Path "$key\shell\open\command" -Force | Out-Null
Set-ItemProperty -Path "$key\shell\open\command" -Name '(Default)' -Value ('"' + $exe + '" "--route=%1"')
