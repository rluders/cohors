$ErrorActionPreference = 'Stop'
$godot = 'C:\Program Files (x86)\Godot\Godot_v4.8-stable_mono_win64_console.exe'
$srcRoot = Join-Path $env:APPDATA 'Godot\app_userdata\Cohors\benchmarks'
$destRoot = Join-Path $env:LOCALAPPDATA 'Temp\opencode\cohors-bench\scale-limit-fullroute'
foreach ($scenario in @('crowd_3d','simulation_demo_3d')) {
    foreach ($units in @(17500,18000,19000)) {
        $key = "${scenario}_${units}"
        $dir = Join-Path $destRoot $key
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $frames = if ($scenario -eq 'crowd_3d') { 2800 } else { 1500 }
        "RUN $key, frames=$frames"
        $args=@('--headless','--path','godot','--script','res://benchmarks/benchmark_runner.gd','--','--scenario',$scenario,'--units',"$units",'--seed','1','--warmup','30','--frames',"$frames",'--runs','1')
        if($scenario -eq 'crowd_3d'){$args+=@('--steering','native')}
        $output=& $godot @args 2>&1; $exitCode=$LASTEXITCODE
        $output | Set-Content -Encoding UTF8 (Join-Path $dir 'run.log')
        if($exitCode -ne 0){throw "$key Godot exit $exitCode; see $dir\run.log"}
        Copy-Item (Join-Path $srcRoot "$scenario\report.json") (Join-Path $dir 'report.json') -Force
        $r=Get-Content (Join-Path $dir 'report.json') -Raw | ConvertFrom-Json
        if($r.status -ne 'ok'){throw "$key failed report: $($r.error)"}
        if($scenario -eq 'crowd_3d' -and ($r.manifest.steering -ne 'native' -or $r.manifest.neighbor_index -ne 'native')){throw "$key native backends did not run"}
        $startup=if($scenario -eq 'crowd_3d'){$r.load_ms}else{$r.manifest.first_step_ms}
        "{0}: p50={1} p95={2} p99={3} n={4}; init/firstStep={5}ms; static_peak={6}MiB" -f $key,$r.tick_ms.p50,$r.tick_ms.p95,$r.tick_ms.p99,$r.tick_ms.samples,$startup,[math]::Round($r.memory.static_peak_bytes/1MB,1)
    }
}
