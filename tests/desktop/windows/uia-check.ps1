# The accessibility check of the desktop platform on Windows (milestone M7; written on
# Linux, not run yet): the counter and windows examples read and acted on over UI
# Automation (AccessKit's Windows adapter), as tests/desktop/a11y/check.py does over
# AT-SPI on Linux.
#
#   powershell -ExecutionPolicy Bypass -File uia-check.ps1 -Bin <dir with counter.exe and windows.exe>
#
# Exit 0 pass, 1 fail. Every wait has a time limit; the apps close themselves
# (--shp-exit-after) and are killed at the end.
param([Parameter(Mandatory = $true)][string]$Bin)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
$AE = [System.Windows.Automation.AutomationElement]
$Fails = New-Object System.Collections.Generic.List[string]
function Fail($m) { $Fails.Add($m); Write-Host "[uia] FAIL: $m" }

function Start-App($exe, $argv) {
	$p = Start-Process -FilePath (Join-Path $Bin $exe) -ArgumentList ($argv + @('--shp-exit-after', '40000')) -PassThru -WindowStyle Normal
	return $p
}

# The top-level windows of process $p (UIA elements), waiting up to $limit s for $n of them.
function Windows-Of($p, $n, $limit) {
	$cond = New-Object System.Windows.Automation.PropertyCondition($AE::ProcessIdProperty, $p.Id)
	$deadline = (Get-Date).AddSeconds($limit)
	do {
		$all = $AE::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $cond)
		if ($all.Count -ge $n) { return $all }
		Start-Sleep -Milliseconds 200
	} while ((Get-Date) -lt $deadline)
	return $all
}

function Find-Named($root, $type, $name, $limit) {
	$c1 = New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $type)
	$c2 = New-Object System.Windows.Automation.PropertyCondition($AE::NameProperty, $name)
	$cond = New-Object System.Windows.Automation.AndCondition($c1, $c2)
	$deadline = (Get-Date).AddSeconds($limit)
	do {
		$e = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $cond)
		if ($e) { return $e }
		Start-Sleep -Milliseconds 200
	} while ((Get-Date) -lt $deadline)
	return $null
}

function Text-Of($root) {
	$texts = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, (New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, [System.Windows.Automation.ControlType]::Text)))
	return ($texts | ForEach-Object { $_.Current.Name }) -join ' '
}

function Press($e) {
	$e.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
}

# Counter: a window "Shpadoinkle" with buttons + and -; two presses of + make the count 2.
$p = Start-App 'counter.exe' @()
try {
	$w = Windows-Of $p 1 15
	if ($w.Count -lt 1) { Fail 'counter: no window in 15 s' }
	else {
		$win = $w[0]
		if ($win.Current.Name -ne 'Shpadoinkle') { Fail "counter: window named '$($win.Current.Name)', want Shpadoinkle" }
		$plus = Find-Named $win ([System.Windows.Automation.ControlType]::Button) '+' 10
		$minus = Find-Named $win ([System.Windows.Automation.ControlType]::Button) '-' 2
		if (-not $plus) { Fail 'counter: no button +' }
		if (-not $minus) { Fail 'counter: no button -' }
		if ($plus) {
			Press $plus; Start-Sleep -Milliseconds 150; Press $plus
			$deadline = (Get-Date).AddSeconds(8); $ok = $false
			do { if ((Text-Of $win) -match '(^| )2( |$)') { $ok = $true; break }; Start-Sleep -Milliseconds 200 } while ((Get-Date) -lt $deadline)
			if (-not $ok) { Fail "counter: two presses of + over UIA: text '$(Text-Of $win)', want 2" }
		}
	}
} finally { if (-not $p.HasExited) { $p.Kill() } }

# Windows: three top-level windows with their titles; Done closes Preferences.
$p = Start-App 'windows.exe' @('prefs', 'bare')
try {
	$w = Windows-Of $p 3 15
	$names = @($w | ForEach-Object { $_.Current.Name } | Sort-Object)
	if (($names -join '|') -ne 'Bare|Preferences|Windows (prefs open)') { Fail "windows: windows [$($names -join ', ')], want Bare, Preferences, Windows (prefs open)" }
	$prefs = $w | Where-Object { $_.Current.Name -eq 'Preferences' } | Select-Object -First 1
	if ($prefs) {
		$done = Find-Named $prefs ([System.Windows.Automation.ControlType]::Button) 'Done' 5
		if (-not $done) { Fail 'windows: no button Done in Preferences' }
		else {
			Press $done
			$deadline = (Get-Date).AddSeconds(8); $ok = $false
			do { $left = @(Windows-Of $p 0 0 | ForEach-Object { $_.Current.Name }); if ($left -notcontains 'Preferences') { $ok = $true; break }; Start-Sleep -Milliseconds 200 } while ((Get-Date) -lt $deadline)
			if (-not $ok) { Fail 'windows: Done over UIA did not close Preferences' }
		}
	}
} finally { if (-not $p.HasExited) { $p.Kill() } }

if ($Fails.Count -gt 0) { Write-Host "[uia] $($Fails.Count) failure(s)"; exit 1 }
Write-Host '[uia] UI Automation: counter (window name, buttons + and -, Invoke twice, text 2), windows (three windows by title, Done closes Preferences)'
exit 0
