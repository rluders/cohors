$ErrorActionPreference = 'Stop'
$godot = 'C:\Program Files (x86)\Godot\Godot_v4.8-stable_mono_win64_console.exe'
$srcRoot = Join-Path $env:APPDATA 'Godot\app_userdata\Cohors\benchmarks'
$destRoot = Join-Path $env:LOCALAPPDATA 'Temp\opencode\cohors-bench\scale-limit-optimized'
New-Item -ItemType Directory -Force -Path $destRoot | Out-Null
$counts = @(6720, 10000, 16000, 20000, 24000)
foreach ($scenario in @('crowd_3d', 'simulation_demo_3d')) {
    foreach ($units in $counts) {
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
        $systems = $report.systems
        "{0}: p50={1} p95={2} p99={3} n={4}; init={5} ms; steering={6}/{7} ms; nav={8}/{9} ms; memory={10} MiB" -f $key,$p.p50,$p.p95,$p.p99,$p.samples,$report.load_ms,$systems.steering.p50,$systems.steering.p95,$systems.navigation_intent.p50,$systems.navigation_intent.p95,[math]::Round($report.memory.static_peak_bytes/1MB,1)
    }
}
