$ErrorActionPreference='Stop'
$godot='C:\Program Files (x86)\Godot\Godot_v4.8-stable_mono_win64_console.exe'
$srcRoot=Join-Path $env:APPDATA 'Godot\app_userdata\Cohors\benchmarks\scale_limit_coverage'
$destRoot=Join-Path $env:LOCALAPPDATA 'Temp\opencode\cohors-bench\scale-limit-coverage'
foreach($scenario in @('crowd_3d','simulation_demo_3d')){
 foreach($units in @(16000,18000,19000,20000)){
  $frames=if($scenario -eq 'crowd_3d'){2800}else{1500};$key="${scenario}_${units}"
  $dir=Join-Path $destRoot $key;New-Item -ItemType Directory -Force -Path $dir|Out-Null
  "COVERAGE $key warmup=30 frames=$frames build=optimized-debug"
  $args=@('--headless','--path','godot','--script','res://benchmarks/scale_limit_coverage.gd','--','--scenario',$scenario,'--units',"$units",'--seed','1','--warmup','30','--frames',"$frames",'--build','optimized-debug')
  if($scenario -eq 'crowd_3d'){$args+=@('--steering','native')}
  $output=& $godot @args 2>&1;$ec=$LASTEXITCODE;$output|Set-Content -Encoding UTF8 (Join-Path $dir 'run.log')
  if($ec -ne 0){throw "$key coverage exit=$ec; see $dir\run.log"}
  Copy-Item (Join-Path $srcRoot "${key}.json") (Join-Path $dir 'coverage.json') -Force
  $r=Get-Content (Join-Path $dir 'coverage.json') -Raw|ConvertFrom-Json
  if($r.population_mismatch_ticks -ne 0 -or $r.population_accounted_ticks -ne $frames){throw "$key population coverage mismatch: $($r.population_accounted_ticks)/$frames"}
  if($r.build_configuration -ne 'optimized-debug' -or -not $r.git_commit -or $r.engine.version -notlike '4.8*'){throw "$key provenance missing"}
  "{0}: commit={1} engine={2}; accounted={3}/{4}, mean moving={5:P1}, p50/p95={6:P1}/{7:P1}, full={8}, >=90%={9}" -f $key,$r.git_commit,$r.engine.version,$r.population_accounted_ticks,$frames,($r.moving_fraction.p50),$r.moving_fraction.p50,$r.moving_fraction.p95,$r.all_units_moving_ticks,$r.at_least_90pct_moving_no_path_pending_ticks
 }
}
