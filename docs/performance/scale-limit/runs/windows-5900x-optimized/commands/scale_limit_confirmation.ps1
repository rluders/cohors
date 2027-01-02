$ErrorActionPreference = 'Stop'
$godot = 'C:\Program Files (x86)\Godot\Godot_v4.8-stable_mono_win64_console.exe'
$srcRoot = Join-Path $env:APPDATA 'Godot\app_userdata\Cohors\benchmarks'
$destRoot = Join-Path $env:LOCALAPPDATA 'Temp\opencode\cohors-bench\scale-limit-confirmation'
New-Item -ItemType Directory -Force -Path $destRoot | Out-Null
$matrix=@(
    @{scenario='crowd_3d';units=19000;frames=2800},
    @{scenario='crowd_3d';units=20000;frames=2800},
    @{scenario='simulation_demo_3d';units=18000;frames=1500},
    @{scenario='simulation_demo_3d';units=19000;frames=1500}
)
foreach($entry in $matrix){
    $scenario=$entry.scenario; $units=$entry.units; $frames=$entry.frames; $key="${scenario}_${units}"
    $dir=Join-Path $destRoot $key; New-Item -ItemType Directory -Force -Path $dir | Out-Null
    "CONFIRM $key runs=3 frames=$frames"
    $args=@('--headless','--path','godot','--script','res://benchmarks/benchmark_runner.gd','--','--scenario',$scenario,'--units',"$units",'--seed','1','--warmup','30','--frames',"$frames",'--runs','3')
    if($scenario -eq 'crowd_3d'){$args+=@('--steering','native')}
    $output=& $godot @args 2>&1; $ec=$LASTEXITCODE
    $output | Set-Content -Encoding UTF8 (Join-Path $dir 'run.log')
    if($ec -ne 0){throw "$key Godot exit $ec; see $dir\run.log"}
    Copy-Item (Join-Path $srcRoot "$scenario\report.json") (Join-Path $dir 'report.json') -Force
    $r=Get-Content (Join-Path $dir 'report.json') -Raw|ConvertFrom-Json
    if($r.status -ne 'ok'){throw "$key report failed: $($r.error)"}
    if($scenario -eq 'crowd_3d' -and ($r.manifest.steering -ne 'native' -or $r.manifest.neighbor_index -ne 'native')){throw "$key did not use native kernels"}
    $st=if($scenario -eq 'crowd_3d'){$r.manifest.movement_states}else{$null}
    $state=if($st){"idle=$($st.idle),pending=$($st.pending),moving=$($st.moving)"}else{"moved=$($r.manifest.moved_units),arrived=$($r.manifest.current_leg.arrived)"}
    $init=if($scenario -eq 'crowd_3d'){$r.load_ms}else{$r.manifest.first_step_ms}
    "{0}: p50={1} p95={2} p99={3} max={4} n={5}; init/first={6}ms; {7}; memStatic={8}MiB" -f $key,$r.tick_ms.p50,$r.tick_ms.p95,$r.tick_ms.p99,$r.tick_ms.max,$r.tick_ms.samples,$init,$state,[math]::Round($r.memory.static_peak_bytes/1MB,1)
}
