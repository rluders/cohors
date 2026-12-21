namespace RTSFramework.Tests;

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using GdUnit4;
using RTSFramework.Combat;
using RTSFramework.Environment;
using RTSFramework.Movement;
using RTSFramework.Navigation.Grid;
using static GdUnit4.Assertions;

/// <summary>
/// M8-08: cost of one batched direct-fire query over a committed geometry snapshot. Always runs a small smoke
/// case. Set COHORS_LOF_BENCH=1 (and optionally COHORS_LOF_BENCH_OUT=path) to run 100, 500 and 1,000 pairs and
/// print p50/p95/p99, allocations per batch and the snapshot generation.
/// </summary>
[TestSuite]
public class LineOfFireBenchmarkTest
{
	private const int Size = 256;
	private const int Chunk = 16;

	private static string Run(int pairs, int iterations, bool diagonal = false)
	{
		var world = new NavigationWorld(Size, Size, 1f, Chunk);
		var publisher = new EnvironmentGeometryPublisher(world);
		// Deterministic scatter of walls (about 5% of cells) with known heights.
		var rng = new Random(4321);
		for (var i = 0; i < Size * Size / 20; i++)
		{
			publisher.StageOcclusion(new CellCoord(rng.Next(Size), rng.Next(Size)), OcclusionState.Occluder, 1f + (float)rng.NextDouble() * 2f);
		}
		var snapshot = publisher.Commit();
		var queries = new LineOfFireQuery[pairs];
		for (var i = 0; i < pairs; i++)
		{
			if (diagonal)
			{
				// Exact 45-degree shots between cell centres: every step is a corner tie.
				var cx = 32 + rng.Next(Size - 96) + 0.5f;
				var cy = 32 + rng.Next(Size - 96) + 0.5f;
				var n = 5 + rng.Next(25);
				queries[i] = LineOfFireQuery.From2D(new Vec2(cx, cy), new Vec2(cx + n, cy + n), 1f);
				continue;
			}
			// Attackers shoot at targets up to ~30 cells away at height 1.
			var x = 32f + (float)rng.NextDouble() * (Size - 64);
			var y = 32f + (float)rng.NextDouble() * (Size - 64);
			var a = (float)(rng.NextDouble() * Math.PI * 2);
			var r = 5f + (float)rng.NextDouble() * 25f;
			queries[i] = LineOfFireQuery.From2D(new Vec2(x, y), new Vec2(x + MathF.Cos(a) * r, y + MathF.Sin(a) * r), 1f);
		}
		var results = new LineOfFireResult[pairs];
		for (var w = 0; w < 20; w++) { LineOfFire.QueryBatch(snapshot, queries, results, LineOfFirePolicy.Default); }
		var samples = new double[iterations];
		var alloc0 = GC.GetAllocatedBytesForCurrentThread();
		for (var i = 0; i < iterations; i++)
		{
			var sw = Stopwatch.StartNew();
			LineOfFire.QueryBatch(snapshot, queries, results, LineOfFirePolicy.Default);
			sw.Stop();
			samples[i] = sw.Elapsed.TotalMilliseconds;
		}
		var allocated = GC.GetAllocatedBytesForCurrentThread() - alloc0;
		var blocked = 0;
		foreach (var r in results) { if (r.Outcome == LineOfFireOutcome.Blocked) { blocked++; } }
		Array.Sort(samples);
		double P(double q) => samples[Math.Min(samples.Length - 1, (int)(q * samples.Length))];
		return $"query_batch {(diagonal ? "diagonal" : "random")} pairs={pairs} grid={Size}x{Size} chunk={Chunk} generation={snapshot.Generation} blocked={blocked} iterations={iterations} " +
			$"p50={P(0.5):F4}ms p95={P(0.95):F4}ms p99={P(0.99):F4}ms alloc_per_batch={allocated / iterations}B";
	}

	[TestCase]
	public void SmokeCaseRuns() => AssertThat(Run(100, 5).Length).IsGreater(0);

	[TestCase]
	public void FullBenchmarkWhenRequested()
	{
		if (Environment.GetEnvironmentVariable("COHORS_LOF_BENCH") != "1") { return; }
		var lines = new List<string>();
		foreach (var diagonal in new[] { false, true })
		{
			foreach (var pairs in new[] { 100, 500, 1000 }) { lines.Add(Run(pairs, 500, diagonal)); }
		}
		foreach (var line in lines) { Console.WriteLine("LOFBENCH " + line); }
		var path = Environment.GetEnvironmentVariable("COHORS_LOF_BENCH_OUT");
		if (!string.IsNullOrEmpty(path)) { File.WriteAllLines(path, lines); }
	}
}
