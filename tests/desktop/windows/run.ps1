# The desktop platform's tests on Windows (milestone M7; written on Linux, not run yet).
# Unzip boink-desktop-windows-tests.zip (made on Linux by `scripts/desktop.sh windows-bundle`)
# and, in that folder:
#
#   powershell -ExecutionPolicy Bypass -File run.ps1            all steps
#   powershell -ExecutionPolicy Bypass -File run.ps1 -Step ui   one of: sched, ui, window, uia
#
# sched   the scheduler's unit tests (fibers, the stack guard: bin\boink-sched-tests.exe)
# ui      the headless harness scripts (Blitz with synthetic input, no window) against
#         their expected outputs and goldens, as `scripts/desktop.sh ui` on Linux; a
#         failing script leaves its output in out\
# window  the window smoke checks: todos opens, paints and closes itself after 3 s; the
#         windows app opens its three OS windows with their titles and sizes
# uia     uia-check.ps1: the counter and windows apps over UI Automation
#
# Every app runs with a time limit. Exit 0 when every step passed.
param([string]$Step = 'all')
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
New-Item -ItemType Directory -Force -Path out | Out-Null
$failed = 0

# Run $exe with $argv, at most $limit s; returns @(exit code, stdout, stderr).
function Run-Limited($exe, $argv, $limit) {
	$o = Join-Path out ([IO.Path]::GetRandomFileName())
	$p = Start-Process -FilePath $exe -ArgumentList $argv -NoNewWindow -PassThru -RedirectStandardOutput "$o.out" -RedirectStandardError "$o.err"
	if (-not $p.WaitForExit($limit * 1000)) { $p.Kill(); return @(-1, '', "timed out after $limit s") }
	return @($p.ExitCode, (Get-Content -Raw "$o.out"), (Get-Content -Raw "$o.err"))
}

function Norm($s) { if ($null -eq $s) { return '' }; return ($s -replace "`r`n", "`n") }

if ($Step -in 'all', 'sched') {
	$r = Run-Limited 'bin\boink-sched-tests.exe' @('--test-threads=1') 300
	if ($r[0] -ne 0) { Write-Host "FAIL sched (exit $($r[0]))"; Write-Host $r[1]; Write-Host $r[2]; $failed++ }
	else { Write-Host "sched: $((Norm $r[1]).Split("`n") | Where-Object { $_ -match '^test result' })" }
}

if ($Step -in 'all', 'ui') {
	$env:BOINK_ACTUAL_DIR = (Join-Path $PSScriptRoot 'out\actual')
	$pass = 0; $fail = 0
	foreach ($line in Get-Content ui.list) {
		$name, $app = $line.Split(' ')
		$script = "tests\desktop\$name.txt"
		$r = Run-Limited "bin\$app.exe" @('--boink-check', '--boink-ui', $script) 120
		$want = Norm (Get-Content -Raw "tests\desktop\$name.expected")
		$got = Norm $r[1]
		if ($r[0] -eq 0 -and $got -eq $want) { $pass++ }
		else {
			$fail++
			$f = Join-Path out (($name -replace '/', '-') + '.out')
			Set-Content -NoNewline -Path $f -Value $got
			Set-Content -NoNewline -Path "$f.err" -Value $r[2]
			Write-Host "FAIL ui $name (exit $($r[0])): output in $f"
		}
	}
	Write-Host "ui: $pass passed, $fail failed"
	if ($fail -gt 0) { $failed++ }
}

if ($Step -in 'all', 'window') {
	$r = Run-Limited 'bin\todos.exe' @('--boink-check', '--boink-exit-after', '3000') 60
	if ($r[0] -ne 0 -or $r[2] -notmatch 'first frame') { Write-Host "FAIL window todos (exit $($r[0]))"; Write-Host $r[2]; $failed++ }
	else { Write-Host 'window: todos opened, painted and closed itself' }
	$r = Run-Limited 'bin\windows.exe' @('prefs', 'bare', '--boink-check', '--boink-exit-after', '1500') 60
	$ok = $r[0] -eq 0
	foreach ($want in 'window 0: "Windows (prefs open)" 420x320', 'window 1: "Preferences" 300x200', 'window 2: "Bare" 240x120') {
		if (-not $r[2].Contains($want)) { $ok = $false; Write-Host "windows: no line with $want" }
	}
	if (-not $ok) { Write-Host "FAIL windows (exit $($r[0]))"; Write-Host $r[2]; $failed++ }
	else { Write-Host 'windows: three OS windows with their titles and sizes' }
}

if ($Step -in 'all', 'uia') {
	& powershell -ExecutionPolicy Bypass -File uia-check.ps1 -Bin (Join-Path $PSScriptRoot 'bin')
	if ($LASTEXITCODE -ne 0) { $failed++ }
}

if ($failed -gt 0) { Write-Host "$failed step(s) failed"; exit 1 }
Write-Host 'all steps passed'
exit 0
