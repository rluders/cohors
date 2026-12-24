namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Tasks;
using static GdUnit4.Assertions;

/// <summary>
/// M8-01: scheduler cost. Always runs a small smoke case. Set COHORS_TASK_BENCH=1 (and optionally
/// COHORS_TASK_BENCH_OUT=path) to run 100/1k/10k tasks and owners and print raw per-tick samples' percentiles.
/// </summary>
[TestSuite]
public class TaskSchedulerBenchmarkTest
{
	private sealed class Work : ITaskHandler
	{
		public int Checks;
		public int EligibleModulo = 1; // owner index % modulo == 0 is eligible; a large modulo makes most tasks ineligible

		public bool IsEligible(EntityId owner, in TaskContext task) { Checks++; return owner.Index % EligibleModulo == 0; }

		public TaskOutcome Update(in TaskContext task) => task.TicksRunning >= 2 ? TaskOutcome.Completed() : TaskOutcome.Running;
	}

	private static string Run(string label, int n, int eligibleModulo, int budget, int ticks, bool print)
	{
		var work = new Work { EligibleModulo = eligibleModulo };
		var s = new TaskScheduler(null, null, new TaskPolicy { MaxEligibilityChecksPerStep = budget });
		s.RegisterHandler("w", work);
		for (uint i = 1; i <= n; i++) { s.AddOwner(new EntityId(i, 1)); }
		for (var i = 0; i < n; i++) { s.Submit(new TaskRequest("w", 0, i % 4)); }
		var samples = new double[ticks];
		var checks = new long[ticks];
		var alloc0 = GC.GetAllocatedBytesForCurrentThread();
		for (var t = 0; t < ticks; t++)
		{
			work.Checks = 0;
			var sw = Stopwatch.StartNew();
			s.Step((ulong)t + 1, 1.0 / 30.0);
			sw.Stop();
			samples[t] = sw.Elapsed.TotalMilliseconds;
			checks[t] = work.Checks;
		}
		var allocated = GC.GetAllocatedBytesForCurrentThread() - alloc0;
		Array.Sort(samples);
		double P(double q) => samples[Math.Min(ticks - 1, (int)(q * ticks))];
		var line = $"{label} tasks={n} owners={n} eligible=1/{eligibleModulo} budget={budget} ticks={ticks} " +
			$"p50={P(0.5):F3}ms p95={P(0.95):F3}ms p99={P(0.99):F3}ms max_checks_per_tick={checks.Max()} " +
			$"alloc_per_tick={allocated / ticks}B live_after={s.LiveCount}";
		if (print) { Console.WriteLine("TASKBENCH " + line); }
		return line;
	}

	[TestCase]
	public void SmokeCaseRuns()
	{
		AssertThat(Run("smoke", 100, 50, 1000, 10, false).Length).IsGreater(0);
	}

	[TestCase]
	public void FullBenchmarkWhenRequested()
	{
		if (Environment.GetEnvironmentVariable("COHORS_TASK_BENCH") != "1") { return; }
		var lines = new List<string>();
		foreach (var n in new[] { 100, 1000, 10000 })
		{
			Run("warmup", n, 1, 10_000, 5, false);
			lines.Add(Run("all_eligible", n, 1, 10_000, 30, true));
			lines.Add(Run("mostly_ineligible_budget_10000", n, 1_000_000, 10_000, 30, true)); // no owner is eligible: the worst case for the scan
			lines.Add(Run("mostly_ineligible_unbounded", n, 1_000_000, 0, 30, true));
		}
		var path = Environment.GetEnvironmentVariable("COHORS_TASK_BENCH_OUT");
		if (!string.IsNullOrEmpty(path)) { File.WriteAllLines(path, lines); }
	}
}
