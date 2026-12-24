namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using System.Diagnostics;
using GdUnit4;
using Cohors.Core;
using Cohors.Movement;
using Cohors.Simulation;
using static GdUnit4.Assertions;

/// <summary>
/// M8-02: tick cost and allocation of the order queues at 1k / 5k / 10k units, with empty and non-empty queues.
/// It prints one line per case (see docs/orders.md for a recorded run). Timings are not asserted: they depend
/// on the machine. The test only fails if the workload does not run to completion.
/// </summary>
[TestSuite]
public class OrderQueueBenchmarkTest
{
	private const int Ticks = 120;
	private const int Warmup = 20;

	private static (double P95Ms, double MeanMs, double BytesPerTick) Measure(int count, int queued)
	{
		var world = new SimulationWorld(new SimulationConfig { Seed = 1 });
		var positions = new Vec2[count];
		for (var i = 0; i < count; i++)
		{
			positions[i] = new Vec2(i % 100 * 2f, i / 100 * 2f);
		}
		var ids = world.CreateUnits(positions);
		if (queued > 0)
		{
			// One far move, then `queued` far appends, so units keep a full queue for the whole run.
			var commands = new List<SimCommand> { SimCommand.Move(ids, new Vec2(5000f, 5000f)) };
			for (var k = 0; k < queued; k++)
			{
				commands.Add(SimCommand.Move(ids, new Vec2(5000f + k, 5000f), OrderPolicy.Append));
			}
			world.SubmitCommands(commands.ToArray());
		}
		var drained = new List<OrderEvent>();
		var samples = new double[Ticks];
		long allocated = 0;
		for (var t = 0; t < Warmup + Ticks; t++)
		{
			var before = GC.GetAllocatedBytesForCurrentThread();
			var start = Stopwatch.GetTimestamp();
			world.Step();
			var ms = (Stopwatch.GetTimestamp() - start) * 1000.0 / Stopwatch.Frequency;
			world.DrainOrderEvents(drained);
			drained.Clear();
			if (t >= Warmup)
			{
				samples[t - Warmup] = ms;
				allocated += GC.GetAllocatedBytesForCurrentThread() - before;
			}
		}
		Array.Sort(samples);
		var sum = 0.0;
		foreach (var s in samples)
		{
			sum += s;
		}
		return (samples[(int)(Ticks * 0.95) - 1], sum / Ticks, (double)allocated / Ticks);
	}

	[TestCase]
	public void TickCostWithEmptyAndFullQueues()
	{
		foreach (var count in new[] { 1_000, 5_000, 10_000 })
		{
			foreach (var queued in new[] { 0, 4 })
			{
				var (p95, mean, bytes) = Measure(count, queued);
				Console.WriteLine($"order-queue-bench units={count} pending={queued} p95_ms={p95:F3} mean_ms={mean:F3} alloc_bytes_per_tick={bytes:F0}");
				AssertThat(p95 >= 0.0).IsTrue();
			}
		}
	}
}
