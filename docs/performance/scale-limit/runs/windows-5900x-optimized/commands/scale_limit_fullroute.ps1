$ErrorActionPreference = 'Stop'
$godot = 'C:\Program Files (x86)\Godot\Godot_v4.8-stable_mono_win64_console.exe'
$srcRoot = Join-Path $env:APPDATA 'Godot\app_userdata\Cohors\benchmarks'
$destRoot = Join-Path $env:LOCALAPPDATA 'Temp\opencode\cohors-bench\scale-limit-fullroute'
New-Item -ItemType Directory -Force -Path $destRoot | Out-Null
$counts = @(6720,10000,16000,20000,24000)
foreach ($scenario in @('crowd_3d','simulation_demo_3d')) {
    foreach ($units in $counts) {
        $key = "${scenario}_${units}"
        $dir = Join-Path $destRoot $key
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $frames = if ($scenario -eq 'crowd_3d') { 2800 } else { 1500 }
        "RUN $key, frames=$frames, warmup=30, runs=1"
        $args = @('--headless','--path','godot','--script','res://benchmarks/benchmark_runner.gd','--','--scenario',$scenario,'--units',"$units",'--seed','1','--warmup','30','--frames',"$frames",'--runs','1')
        if ($scenario -eq 'crowd_3d') { $args += @('--steering','native') }
        $output = & $godot @args 2>&1
        $exitCode = $LASTEXITCODE
        $output | Set-Content -Encoding UTF8 (Join-Path $dir 'run.log')
        if ($exitCode -ne 0) { throw "$key Godot exit $exitCode; see $dir\run.log" }
        $reportPath = Join-Path $srcRoot "$scenario\report.json"
        Copy-Item $reportPath (Join-Path $dir 'report.json') -Force
        $r=Get-Content (Join-Path $dir 'report.json') -Raw | ConvertFrom-Json
        if ($r.status -ne 'ok' -or $r.scenario.unit_count -ne $units) { throw "$key invalid report status/count $($r.status)/$($r.scenario.unit_count): $($r.error)" }
        if ($scenario -eq 'crowd_3d' -and ($r.manifest.steering -ne 'native' -or $r.manifest.neighbor_index -ne 'native')) { throw "$key native backends did not run" }
        $states=if($scenario -eq 'crowd_3d'){$r.manifest.movement_states}else{$null}
        $stateText=if($states){"idle=$($states.idle) pending=$($states.pending) moving=$($states.moving)"}else{"moved=$($r.manifest.moved_units)"}
        $startup=if($scenario -eq 'crowd_3d'){$r.load_ms}else{$r.manifest.first_step_ms}
        "{0}: p50={1} p95={2} p99={3} n={4}; init/firstStep={5}ms; current_leg={6}; state={7}; static_peak={8}MiB" -f $key,$r.tick_ms.p50,$r.tick_ms.p95,$r.tick_ms.p99,$r.tick_ms.samples,$startup,($r.manifest.current_leg|ConvertTo-Json -Compress),$stateText,[math]::Round($r.memory.static_peak_bytes/1MB,1)
    }
}
