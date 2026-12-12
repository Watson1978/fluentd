# Temporary script for card 612: start and stop the service several times and
# record why Start-Service fails. The job stays green, so count the failures
# from winsvc-out/summary.txt.
param([int]$Iterations = 6)

$ErrorActionPreference = "Continue"
$ProgressPreference = "SilentlyContinue"

$root = (Get-Location).Path
$out = Join-Path $root "winsvc-out"
New-Item -ItemType Directory -Force -Path $out | Out-Null
$summary = Join-Path $out "summary.txt"
$conf = (Resolve-Path fluent.conf).Path
$log = Join-Path $root "fluentd.log"
$label = "ruby=$env:LOOP_RUBY variant=$env:LOOP_VARIANT attempt=$env:LOOP_ATTEMPT"

function Write-Diag([string]$name, [datetime]$since) {
  $f = Join-Path $out "diag-$name.txt"
  "time: $(Get-Date -Format o) since: $($since.ToString('o'))" | Out-File -Append $f
  "== sc queryex" | Out-File -Append $f
  sc.exe queryex fluentdwinsvc 2>&1 | Out-File -Append $f
  "== sc qc" | Out-File -Append $f
  sc.exe qc fluentdwinsvc 2>&1 | Out-File -Append $f
  "== ServicesPipeTimeout" | Out-File -Append $f
  Get-ItemProperty -Path HKLM:\SYSTEM\CurrentControlSet\Control -ErrorAction SilentlyContinue |
    Select-Object ServicesPipeTimeout, WaitToKillServiceTimeout | Format-List | Out-String | Out-File -Append $f
  "== Service Control Manager events" | Out-File -Append $f
  Get-WinEvent -FilterHashtable @{LogName = 'System'; ProviderName = 'Service Control Manager'; StartTime = $since.AddSeconds(-5)} -ErrorAction SilentlyContinue |
    Format-List TimeCreated, Id, LevelDisplayName, Message | Out-String -Width 400 | Out-File -Append $f
  "== Application errors" | Out-File -Append $f
  Get-WinEvent -FilterHashtable @{LogName = 'Application'; Level = 2; StartTime = $since.AddSeconds(-5)} -ErrorAction SilentlyContinue |
    Format-List TimeCreated, Id, ProviderName, Message | Out-String -Width 400 | Out-File -Append $f
  "== ruby processes" | Out-File -Append $f
  Get-CimInstance Win32_Process -Filter "Name='ruby.exe'" |
    Format-List ProcessId, ParentProcessId, CreationDate, CommandLine | Out-String -Width 400 | Out-File -Append $f
  "== CPU load" | Out-File -Append $f
  Get-CimInstance Win32_Processor | Select-Object LoadPercentage | Out-String | Out-File -Append $f
}

ruby bin/fluentd --reg-winsvc i --reg-winsvc-fluentdopt "-c '$conf' -o '$log'"

for ($i = 1; $i -le $Iterations; $i++) {
  $t0 = Get-Date
  $result = "ok"
  $detail = ""
  try {
    Start-Service fluentdwinsvc -ErrorAction Stop
  } catch {
    $result = "fail"
    $e = $_.Exception
    $inner = $e.InnerException
    $detail = "message=[$($e.Message)] inner=[$($inner.Message)] code=[$($inner.NativeErrorCode)]"
    Write-Diag "iter$i" $t0
  }
  $elapsed = [math]::Round(((Get-Date) - $t0).TotalSeconds, 1)
  "$label iter=$i result=$result start_sec=$elapsed $detail" | Tee-Object -Append -FilePath $summary

  Start-Sleep 10
  $status = (Get-Service fluentdwinsvc).Status
  "$label iter=$i status_after_10s=$status" | Tee-Object -Append -FilePath $summary

  Stop-Service fluentdwinsvc -ErrorAction SilentlyContinue
  Start-Sleep 10
  $left = @(Get-CimInstance Win32_Process -Filter "Name='ruby.exe'")
  if ($left.Count -gt 0) {
    "$label iter=$i leftover_ruby=$($left.Count)" | Tee-Object -Append -FilePath $summary
    Write-Diag "iter$i-leftover" $t0
    $left | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep 2
  }
}

ruby bin/fluentd --reg-winsvc u
exit 0
