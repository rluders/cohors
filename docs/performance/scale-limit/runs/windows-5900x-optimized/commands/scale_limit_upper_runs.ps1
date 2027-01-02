$ErrorActionPreference = 'Stop'
$godot = 'C:\Program Files (x86)\Godot\Godot_v4.8-stable_mono_win64_console.exe'
$srcRoot = Join-Path $env:APPDATA 'Godot\app_userdata\Cohors\benchmarks'
$destRoot = Join-Path $env:LOCALAPPDATA 'Temp\opencode\cohors-bench\scale-limit-optimized'
$matrix = @(
    @{ scenario = 'crowd_3d'; counts = @(18000, 19000, 32768) },
    @{ scenario = 'simulation_demo_3d'; counts = @(32768, 40000, 48000, 60480) }
)
foreach ($entry in $matrix) {
    $scenario = $entry.scenario
    foreach ($units in $entry.counts) {
        $key = "${scenario}_${units}"
        $dir = Join-Path $destRoot $key
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        "RUN $key"
        $args = @('--headless','--path','godot','--script','res://benchmarks/benchmark_runner.gd','--','--scenario',$scenario,'--units',"$units",'--seed','1','--warmup','30','--frames','300','--runs','3')
        if ($scenario -eq 'crowd_3d') { $args += @('--steering','native') }
        $output = & $godot @args 2>&1
        $exitCode = $LASTEXITCODE
        $output | Set-Content -Encoding UTF8 (Join-Path $dir 'run.log')
        if ($exitCode -ne 0) { throw "$key Godot exit $exitCode; see $dir\run.log" }
        $reportPath = Join-Path $srcRoot "$scenario\report.json"
        if (-not (Test-Path $reportPath)) { throw "$key did not produce $reportPath" }
        Copy-Item $reportPath (Join-Path $dir 'report.json') -Force
        $report = Get-Content (Join-Path $dir 'report.json') -Raw | ConvertFrom-Json
        if ($report.status -ne 'ok') { throw "$key report status=$($report.status): $($report.error)" }
        if ($report.scenario.unit_count -ne $units) { throw "$key report count mismatch: $($report.scenario.unit_count)" }
        if ($scenario -eq 'crowd_3d' -and ($report.manifest.steering -ne 'native' -or $report.manifest.neighbor_index -ne 'native')) { throw "$key native backend mismatch: $($report.manifest | ConvertTo-Json -Compress)" }
        $p = $report.tick_ms
        $phase = if ($scenario -eq 'crowd_3d') { $report.systems.apply.p95 } else { $report.systems.stage_steering.p95 }
        $steady = $report.manifest.ticks
        $init = if ($scenario -eq 'crowd_3d') { $report.load_ms } else { $report.manifest.first_step_ms }
        "{0}: p50={1} p95={2} p99={3} n={4}; init/first-step={5} ms; phase_p95={6} ms; ticks={7}; moved={8}; memory_static_peak={9} MiB" -f $key,$p.p50,$p.p95,$p.p99,$p.samples,$init,$phase,$steady,$report.manifest.moved_units,[math]::Round($report.memory.static_peak_bytes/1MB,1)
    }
}
