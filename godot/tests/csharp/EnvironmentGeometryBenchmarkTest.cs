namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using GdUnit4;
using Cohors.Environment;
using Cohors.Navigation.Grid;
using static GdUnit4.Assertions;

/// <summary>
/// M8-10: cost of publishing and reading the environment geometry. Always runs a small smoke case. Set
/// COHORS_ENV_BENCH=1 (and optionally COHORS_ENV_BENCH_OUT=path) to run 64x64, 256x256 and 1024x1024
/// grids and print p50/p95/p99 and allocations per iteration.
/// </summary>
[TestSuite]
public class EnvironmentGeometryBenchmarkTest
{
	private const int Chunk = 16;

	private static string Summarize(string label, int size, double[] samples, long allocated, string extra)
	{
		Array.Sort(samples);
		double P(double q) => samples[Math.Min(samples.Length - 1, (int)(q * samples.Length))];
		return $"{label} grid={size}x{size} chunk={Chunk} {extra} iterations={samples.Length} " +
			$"p50={P(0.5):F4}ms p95={P(0.95):F4}ms p99={P(0.99):F4}ms alloc_per_iteration={allocated / samples.Length}B";
	}

	private static string Commit(int size, int changedChunks, int iterations)
	{
		var world = new NavigationWorld(size, size, 1f, Chunk);
		var publisher = new EnvironmentGeometryPublisher(world);
		var chunksX = world.ChunksX;
		var samples = new double[iterations];
		var alloc0 = GC.GetAllocatedBytesForCurrentThread();
		for (var i = 0; i < iterations; i++)
		{
			// Edit one cell in each of `changedChunks` distinct chunks, with a height unique to the iteration so the edit is never a no-op.
			for (var c = 0; c < changedChunks; c++)
			{
				var chunk = (i * 7 + c * 13) % (world.ChunksX * world.ChunksY);
				var cell = new CellCoord(chunk % chunksX * Chunk, chunk / chunksX * Chunk);
				publisher.StageOcclusion(cell, OcclusionState.Occluder, i + 1f);
			}
			var sw = Stopwatch.StartNew();
			publisher.Commit();
			sw.Stop();
			samples[i] = sw.Elapsed.TotalMilliseconds;
		}
		return Summarize("commit", size, samples, GC.GetAllocatedBytesForCurrentThread() - alloc0, $"changed_chunks={changedChunks}");
	}

	private static string Reads(int size, string kind, int count, int iterations)
	{
		var world = new NavigationWorld(size, size, 1f, Chunk);
		var snapshot = new EnvironmentGeometryPublisher(world).Current;
		var results = new EnvironmentCell[count];
		var xs = new float[count];
		var ys = new float[count];
		var rng = new Random(1234);
		for (var i = 0; i < count; i++)
		{
			xs[i] = (float)rng.NextDouble() * size;
			ys[i] = (float)rng.NextDouble() * size;
		}
		var side = (int)Math.Sqrt(count);
		var samples = new double[iterations];
		var alloc0 = GC.GetAllocatedBytesForCurrentThread();
		for (var i = 0; i < iterations; i++)
		{
			var sw = Stopwatch.StartNew();
			if (kind == "read_rect")
			{
				snapshot.ReadRect(new CellCoord(i % 8, i % 8), side, side, results);
			}
			else
			{
				snapshot.ReadPlanePoints(xs, ys, results);
			}
			sw.Stop();
			samples[i] = sw.Elapsed.TotalMilliseconds;
		}
		return Summarize(kind, size, samples, GC.GetAllocatedBytesForCurrentThread() - alloc0, $"cells={side * side}");
	}

	[TestCase]
	public void SmokeCaseRuns()
	{
		AssertThat(Commit(64, 2, 5).Length).IsGreater(0);
		AssertThat(Reads(64, "read_rect", 256, 5).Length).IsGreater(0);
	}

	[TestCase]
	public void FullBenchmarkWhenRequested()
	{
		if (Environment.GetEnvironmentVariable("COHORS_ENV_BENCH") != "1") { return; }
		var lines = new List<string>();
		foreach (var size in new[] { 64, 256, 1024 })
		{
			Commit(size, 1, 20);
			Reads(size, "read_rect", 1024, 20);
			foreach (var changed in new[] { 0, 1, 4 })
			{
				lines.Add(Commit(size, changed, 200));
			}
			lines.Add(Reads(size, "read_rect", 1024, 500));
			lines.Add(Reads(size, "read_rect", 16384, 500));
			lines.Add(Reads(size, "read_plane_points", 1024, 500));
			lines.Add(Reads(size, "read_plane_points", 16384, 500));
		}
		foreach (var line in lines) { Console.WriteLine("ENVBENCH " + line); }
		var path = Environment.GetEnvironmentVariable("COHORS_ENV_BENCH_OUT");
		if (!string.IsNullOrEmpty(path)) { File.WriteAllLines(path, lines); }
	}
}
