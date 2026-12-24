namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Reflection;
using GdUnit4;
using Cohors.Core;
using Cohors.Logistics;
using static GdUnit4.Assertions;

/// <summary>
/// M11-05: query cost. Always runs a small smoke case and the isolation check. Set COHORS_LOGISTICS_BENCH=1
/// (and optionally COHORS_LOGISTICS_BENCH_OUT=path) to run the graph-size x batch-size matrix.
/// </summary>
[TestSuite]
public class LogisticsBenchmarkTest
{
	/// <summary>A near-grid of n nodes: edges right and down (both directions), capacity 1..4, cost 1..3.</summary>
	private static LogisticsGraph Build(int nodes)
	{
		var g = new LogisticsGraph();
		var side = (int)Math.Ceiling(Math.Sqrt(nodes));
		var ids = new NodeId[nodes];
		for (var i = 0; i < nodes; i++) { ids[i] = g.AddNode(new NodeSpec(Enabled: true)); }
		for (var i = 0; i < nodes; i++)
		{
			foreach (var j in new[] { i % side + 1 < side ? i + 1 : -1, i + side })
			{
				if (j < 0 || j >= nodes) { continue; }
				g.AddEdge(new EdgeSpec(ids[i], ids[j], Capacity: 1 + (i + j) % 4, Cost: 1 + i % 3));
				g.AddEdge(new EdgeSpec(ids[j], ids[i], Capacity: 1 + (i + j) % 4, Cost: 1 + j % 3));
			}
		}
		g.Commit(1);
		return g;
	}

	private static string Run(string label, int nodes, int batch, int rounds, bool flow, bool print)
	{
		var g = Build(nodes);
		var rng = new Random(7);
		var cq = new List<ConnectivityQuery>(); var fq = new List<FlowQuery>();
		for (var i = 0; i < batch; i++)
		{
			var a = new NodeId((ulong)rng.Next(1, nodes + 1)); var b = new NodeId((ulong)rng.Next(1, nodes + 1));
			cq.Add(new ConnectivityQuery(a, b)); fq.Add(new FlowQuery(a, b, 4));
		}
		var s = g.Current;
		// Guard: a workload that is all blocked/unreachable would time nothing.
		var connected = s.ConnectivityBatch(cq).Count(r => r.Connected);
		if (connected < batch * 9 / 10) { throw new InvalidOperationException($"benchmark graph is not connected enough: {connected}/{batch}"); }
		for (var w = 0; w < 2; w++) { if (flow) { s.FlowBatch(fq); } else { s.ConnectivityBatch(cq); } }
		var samples = new double[rounds];
		for (var r = 0; r < rounds; r++)
		{
			var sw = Stopwatch.StartNew();
			if (flow) { s.FlowBatch(fq); } else { s.ConnectivityBatch(cq); }
			sw.Stop();
			samples[r] = sw.Elapsed.TotalMilliseconds;
		}
		Array.Sort(samples);
		double P(double q) => samples[Math.Min(rounds - 1, (int)(q * rounds))];
		var line = $"{label} nodes={nodes} edges={s.EdgeCount} batch={batch} rounds={rounds} " +
			$"p50={P(0.5):F3}ms p95={P(0.95):F3}ms max={samples[^1]:F3}ms per_query_p50={P(0.5) / batch * 1000:F1}us";
		if (print) { Console.WriteLine("LOGBENCH " + line); }
		return line;
	}

	[TestCase]
	public void SmokeCaseRuns()
	{
		AssertThat(Run("smoke_connectivity", 100, 10, 3, false, false).Length).IsGreater(0);
		AssertThat(Run("smoke_flow", 100, 10, 3, true, false).Length).IsGreater(0);
	}

	[TestCase]
	public void ModuleDoesNotReferenceEconomyOrNavigation()
	{
		var forbidden = new[] { "Cohors.Economy", "Cohors.Navigation" };
		var types = typeof(LogisticsGraph).Assembly.GetTypes().Where(t => t.Namespace == "Cohors.Logistics").ToList();
		AssertThat(types.Count).IsGreater(0);
		const BindingFlags all = BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.Static | BindingFlags.DeclaredOnly;
		foreach (var t in types)
		{
			var used = t.GetFields(all).Select(f => f.FieldType)
				.Concat(t.GetProperties(all).Select(p => p.PropertyType))
				.Concat(t.GetMethods(all).SelectMany(m => m.GetParameters().Select(p => p.ParameterType).Append(m.ReturnType)));
			foreach (var u in used)
			{
				AssertThat(forbidden.Any(f => (u.Namespace ?? "").StartsWith(f))).IsFalse();
			}
		}
	}

	[TestCase]
	public void FullBenchmarkWhenRequested()
	{
		if (Environment.GetEnvironmentVariable("COHORS_LOGISTICS_BENCH") != "1") { return; }
		var lines = new List<string>();
		foreach (var nodes in new[] { 100, 1000, 10000 })
		{
			foreach (var batch in new[] { 1, 16, 256 })
			{
				var rounds = nodes >= 10000 && batch >= 256 ? 5 : 20;
				lines.Add(Run("connectivity", nodes, batch, rounds, false, true));
				lines.Add(Run("flow_demand4", nodes, batch, rounds, true, true));
			}
		}
		var path = Environment.GetEnvironmentVariable("COHORS_LOGISTICS_BENCH_OUT");
		if (!string.IsNullOrEmpty(path)) { File.WriteAllLines(path, lines); }
	}
}
