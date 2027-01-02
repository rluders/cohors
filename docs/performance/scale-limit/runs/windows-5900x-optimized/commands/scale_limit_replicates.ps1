$ErrorActionPreference='Stop'
$godot='C:\Program Files (x86)\Godot\Godot_v4.8-stable_mono_win64_console.exe'
$srcRoot=Join-Path $env:APPDATA 'Godot\app_userdata\Cohors\benchmarks'
$destRoot=Join-Path $env:LOCALAPPDATA 'Temp\opencode\cohors-bench\scale-limit-fullroute'
$matrix=@(
 @{scenario='crowd_3d';units=16000;frames=2800},@{scenario='crowd_3d';units=18000;frames=2800},@{scenario='crowd_3d';units=19000;frames=2800},@{scenario='crowd_3d';units=20000;frames=2800},
 @{scenario='simulation_demo_3d';units=16000;frames=1500},@{scenario='simulation_demo_3d';units=18000;frames=1500},@{scenario='simulation_demo_3d';units=19000;frames=1500},@{scenario='simulation_demo_3d';units=20000;frames=1500}
)
foreach($entry in $matrix){
 $scenario=$entry.scenario;$units=$entry.units;$frames=$entry.frames
 foreach($rep in @(2,3)){
  $key="${scenario}_${units}_run${rep}";$dir=Join-Path $destRoot "$scenario`_$units\run-$rep";New-Item -ItemType Directory -Force -Path $dir|Out-Null
  "RUN $key frames=$frames warmup=30 seed=1 optimize=true"
  $args=@('--headless','--path','godot','--script','res://benchmarks/benchmark_runner.gd','--','--scenario',$scenario,'--units',"$units",'--run-index',"$rep",'--seed','1','--warmup','30','--frames',"$frames",'--runs','1')
  if($scenario -eq 'crowd_3d'){$args+=@('--steering','native')}
  $output=& $godot @args 2>&1;$ec=$LASTEXITCODE;$output|Set-Content -Encoding UTF8 (Join-Path $dir 'run.log')
  if($ec -ne 0){throw "$key Godot exit=$ec"}
  Copy-Item (Join-Path $srcRoot "$scenario\report.json") (Join-Path $dir 'report.json') -Force
  $r=Get-Content (Join-Path $dir 'report.json') -Raw|ConvertFrom-Json
  if($r.status -ne 'ok'){throw "$key report failed: $($r.error)"}
  if($scenario -eq 'crowd_3d' -and ($r.manifest.steering -ne 'native' -or $r.manifest.neighbor_index -ne 'native')){throw "$key backend mismatch"}
  "{0}: p50={1} p95={2} p99={3} n={4}" -f $key,$r.tick_ms.p50,$r.tick_ms.p95,$r.tick_ms.p99,$r.tick_ms.samples
 }
}
