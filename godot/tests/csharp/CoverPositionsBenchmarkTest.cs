namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using GdUnit4;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Environment;
using Cohors.Movement;
using Cohors.Navigation.Grid;
using static GdUnit4.Assertions;

/// <summary>
/// #452: cost of cover searches for N units against T threats on a 128 × 128 grid with short walls. One sample is
/// one <see cref="CoverPositionScheduler.Process"/> of all N searches (every unit claims its best cell), then one
/// <see cref="CoverPositionFinder.CheckClaim"/> per unit. Always runs a small smoke case. Set COHORS_COVER_BENCH=1
/// (and optionally COHORS_COVER_BENCH_OUT=path) to time 200 units and 20 threats.
/// </summary>
[TestSuite]
public class CoverPositionsBenchmarkTest
{
	private const int Size = 128;

	private static string Run(int units, int threats, float radius, int iterations, int warmup, bool print)
	{
		var rng = new Random(452);
		var world = new NavigationWorld(Size, Size, 1f, 16);
		// Short walls, 1 × 4 or 4 × 1 cells, about 6% of the cells: plenty of cover, none of it everywhere.
		for (var i = 0; i < Size * Size / 64; i++)
		{
			var x = rng.Next(Size - 4);
			var y = rng.Next(Size - 4);
			var horizontal = rng.Next(2) == 0;
			for (var k = 0; k < 4; k++) world.SetBlocked(new CellCoord(horizontal ? x + k : x, horizontal ? y : y + k), true);
		}
		var geometry = new SnapshotCoverGeometry(new EnvironmentGeometryPublisher(world).Current);
		// Units in the west half, threats in the east third; the fronts are 20-60 cells apart.
		var starts = new Vec2[units];
		for (var i = 0; i < units; i++)
		{
			Vec2 p;
			do p = new Vec2(8f + (float)rng.NextDouble() * 48f, 8f + (float)rng.NextDouble() * (Size - 16f));
			while (!world.IsWalkable(world.WorldToCell(p.X, p.Y)));
			starts[i] = p;
		}
		var threatList = new CoverThreat[threats];
		for (var i = 0; i < threats; i++)
		{
			threatList[i] = new CoverThreat(new Vec2(80f + (float)rng.NextDouble() * 40f, 8f + (float)rng.NextDouble() * (Size - 16f)), 1.5f);
		}

		var scheduler = new CoverPositionScheduler();
		var reservations = new CoverReservations();
		var output = new List<CoverAssignment>(units);
		var searchSamples = new double[iterations];
		var checkSamples = new double[iterations];
		long evaluated = 0, claimed = 0, protecting = 0, allocated = 0;
		for (var step = 0; step < warmup + iterations; step++)
		{
			reservations.Clear();
			output.Clear();
			for (var i = 0; i < units; i++)
			{
				var request = new CoverPositionRequest(new EntityId((uint)i, 1), starts[i], radius, 1f, 1.5f, 0.3f,
					false, default, 0f, float.PositiveInfinity, 1, new CoverPositionWeights(10f, 0.1f, 0f));
				scheduler.Enqueue(request, world);
			}
			var alloc0 = GC.GetAllocatedBytesForCurrentThread();
			var t0 = Stopwatch.GetTimestamp();
			scheduler.Process(geometry, reservations, threatList, units, output);
			var searchMs = Stopwatch.GetElapsedTime(t0).TotalMilliseconds;
			var held = 0;
			var t1 = Stopwatch.GetTimestamp();
			foreach (var a in output)
			{
				if (!a.Claimed || !reservations.TryGetClaim(a.Unit, out var claim)) continue;
				if (CoverPositionFinder.CheckClaim(geometry, world, claim, threatList, 0.25f).Protects) held++;
			}
			var checkMs = Stopwatch.GetElapsedTime(t1).TotalMilliseconds;
			var alloc = GC.GetAllocatedBytesForCurrentThread() - alloc0;
			if (step >= warmup)
			{
				searchSamples[step - warmup] = searchMs;
				checkSamples[step - warmup] = checkMs;
				evaluated += scheduler.LastEvaluated;
				foreach (var a in output) if (a.Claimed) claimed++;
				protecting += held;
				allocated += alloc;
			}
		}
		Array.Sort(searchSamples);
		Array.Sort(checkSamples);
		double P(double[] s, double q) => s[Math.Min(s.Length - 1, (int)(q * s.Length))];
		var line = $"cover_positions units={units} threats={threats} grid={Size}x{Size} radius={radius} iterations={iterations} " +
			$"claimed_per_tick={claimed / iterations} protected_per_tick={protecting / iterations} " +
			$"evaluated_per_search={evaluated / (double)(iterations * units):F1} " +
			$"batch_p50={P(searchSamples, 0.5):F3}ms batch_p95={P(searchSamples, 0.95):F3}ms batch_p99={P(searchSamples, 0.99):F3}ms " +
			$"per_search_p50={P(searchSamples, 0.5) / units:F4}ms " +
			$"check_all_p50={P(checkSamples, 0.5):F3}ms check_all_p95={P(checkSamples, 0.95):F3}ms " +
			$"alloc_per_batch={allocated / iterations}B";
		if (print)
		{
			Console.WriteLine("COVERBENCH " + line);
		}
		return line;
	}

	[TestCase]
	public void SmokeCaseRuns() => AssertThat(Run(20, 4, 6f, 3, 1, false).Length).IsGreater(0);

	[TestCase]
	public void FullBenchmarkWhenRequested()
	{
		if (System.Environment.GetEnvironmentVariable("COHORS_COVER_BENCH") != "1")
		{
			return;
		}
		var lines = new List<string>();
		foreach (var radius in new[] { 6f, 10f })
		{
			lines.Add(Run(200, 20, radius, 50, 5, true));
		}
		var path = System.Environment.GetEnvironmentVariable("COHORS_COVER_BENCH_OUT");
		if (!string.IsNullOrEmpty(path))
		{
			File.WriteAllLines(path, lines);
		}
	}
}
