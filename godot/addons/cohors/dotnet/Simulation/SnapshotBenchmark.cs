namespace Cohors.Simulation;

using System;
using System.Diagnostics;
using Cohors.Core;

/// <summary>Result of <see cref="SnapshotBenchmark.Run"/>. Times are milliseconds per tick.</summary>
public readonly record struct SnapshotBenchmarkResult(
	int Units, int Ticks, double TickMs, double BeginCopyMs, double CommitMs, long AllocatedBytes, long BufferBytes);

/// <summary>
/// Simulation-only benchmark (M4-03): no scene tree and no rendering. Every tick moves a share of the units,
/// and the buffer measures the whole tick, the begin-of-tick copy (the snapshot copy cost) and the commit.
/// </summary>
public static class SnapshotBenchmark
{
	public static SnapshotBenchmarkResult Run(int units, int ticks, double movingShare = 0.1, int warmup = 20)
	{
		var buffer = new SnapshotBuffer(units);
		var ids = new EntityId[units];
		for (var i = 0; i < units; i++) ids[i] = new EntityId((uint)i, 1);
		buffer.BeginTick();
		for (var i = 0; i < units; i++) buffer.Set(ids[i], new SnapshotEntity(i, 0, 0, (ushort)(i & 1), 0.5f, 0));
		buffer.Commit();

		var moving = Math.Max(1, (int)(units * movingShare));
		double begin = 0, commit = 0, total = 0;
		long allocStart = 0;
		for (var t = -warmup; t < ticks; t++)
		{
			if (t == 0) allocStart = GC.GetAllocatedBytesForCurrentThread();
			var start = Stopwatch.GetTimestamp();
			buffer.BeginTick();
			var afterBegin = Stopwatch.GetTimestamp();
			for (var i = 0; i < moving; i++)
			{
				var u = (i * 7 + (t + warmup) * 13) % units;
				buffer.Set(ids[u], new SnapshotEntity(u + t * 0.1f, t * 0.05f, t * 0.01f, (ushort)(u & 1), 0.5f, 0, t * 0.02f));
			}
			var beforeCommit = Stopwatch.GetTimestamp();
			buffer.Commit();
			var end = Stopwatch.GetTimestamp();
			if (t < 0) continue;
			begin += Stopwatch.GetElapsedTime(start, afterBegin).TotalMilliseconds;
			commit += Stopwatch.GetElapsedTime(beforeCommit, end).TotalMilliseconds;
			total += Stopwatch.GetElapsedTime(start, end).TotalMilliseconds;
		}
		var allocated = GC.GetAllocatedBytesForCurrentThread() - allocStart;
		// two buffers: 8 + 4*8 floats + 2 + 1 bytes per slot
		var bufferBytes = 2L * buffer.Capacity * (8 + 4 * 8 + 2 + 1);
		return new SnapshotBenchmarkResult(units, ticks, total / ticks, begin / ticks, commit / ticks, allocated, bufferBytes);
	}
}
