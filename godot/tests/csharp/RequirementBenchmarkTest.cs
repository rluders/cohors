namespace RTSFramework.Tests;

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using GdUnit4;
using RTSFramework.Requirements;
using static GdUnit4.Assertions;

/// <summary>
/// M8-05: requirement evaluation cost. Always runs a small smoke case. Set COHORS_REQ_BENCH=1 (and optionally
/// COHORS_REQ_BENCH_OUT=path) to run 100/1k/10k evaluations of a shallow and a deep tree in short-circuit and
/// diagnostic mode and print p50/p95/p99 per evaluation and allocations per evaluation.
/// </summary>
[TestSuite]
public class RequirementBenchmarkTest
{
	private static RequirementNode Shallow()
	{
		var kids = new List<RequirementNode>();
		for (var i = 0; i < 8; i++) { kids.Add(new RequirementPredicate(RequirementTypes.IntegerAtLeast, "r" + i, 10)); }
		return new RequirementAll(kids);
	}

	/// <summary>Alternating All/Any/Not nesting, 24 levels, one predicate per level (about 70 nodes).</summary>
	private static RequirementNode Deep()
	{
		RequirementNode node = new RequirementPredicate(RequirementTypes.FlagSet, "leaf");
		for (var i = 0; i < 24; i++)
		{
			var side = new RequirementPredicate(RequirementTypes.IntegerAtLeast, "r" + (i % 8), 10);
			node = (i % 3) switch
			{
				0 => new RequirementAll(new[] { side, node }),
				1 => new RequirementAny(new[] { side, node }),
				_ => new RequirementNot(new RequirementNot(node)),
			};
		}
		return node;
	}

	private static RequirementContext Context()
	{
		var values = new Dictionary<string, long>();
		for (var i = 0; i < 8; i++) { values["r" + i] = 100; }
		return new RequirementContext(1, new[] { "leaf" }, values);
	}

	private static string Run(string label, RequirementNode tree, int n, bool diagnostic, bool print)
	{
		var evaluator = new RequirementEvaluator();
		var ctx = Context();
		for (var i = 0; i < 200; i++) { evaluator.Evaluate(tree, ctx, diagnostic); }
		var samples = new double[n];
		var alloc0 = GC.GetAllocatedBytesForCurrentThread();
		for (var i = 0; i < n; i++)
		{
			var t0 = Stopwatch.GetTimestamp();
			evaluator.Evaluate(tree, ctx, diagnostic);
			samples[i] = Stopwatch.GetElapsedTime(t0).TotalMilliseconds * 1000.0;
		}
		var allocated = GC.GetAllocatedBytesForCurrentThread() - alloc0;
		Array.Sort(samples);
		double P(double q) => samples[Math.Min(n - 1, (int)(q * n))];
		var line = $"{label} evals={n} mode={(diagnostic ? "diagnostic" : "short_circuit")} " +
			$"p50={P(0.5):F2}us p95={P(0.95):F2}us p99={P(0.99):F2}us alloc_per_eval={allocated / n}B";
		if (print) { Console.WriteLine("REQBENCH " + line); }
		return line;
	}

	[TestCase]
	public void SmokeCaseRuns() => AssertThat(Run("smoke", Deep(), 50, true, false).Length).IsGreater(0);

	[TestCase]
	public void FullBenchmarkWhenRequested()
	{
		if (Environment.GetEnvironmentVariable("COHORS_REQ_BENCH") != "1") { return; }
		var lines = new List<string>();
		foreach (var n in new[] { 100, 1000, 10000 })
		{
			foreach (var diagnostic in new[] { false, true })
			{
				lines.Add(Run("shallow", Shallow(), n, diagnostic, true));
				lines.Add(Run("deep", Deep(), n, diagnostic, true));
			}
		}
		var path = Environment.GetEnvironmentVariable("COHORS_REQ_BENCH_OUT");
		if (!string.IsNullOrEmpty(path)) { File.WriteAllLines(path, lines); }
	}
}
