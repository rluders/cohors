namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using GdUnit4;
using Cohors.Construction;
using Cohors.Core;
using static GdUnit4.Assertions;

/// <summary>
/// M8-04: cost of placement batches and of 1,000 construction sites taking work, measured on the C# core with a
/// flat-array cell adapter. Always runs a small smoke case. Set COHORS_CONSTRUCTION_BENCH=1 (and optionally
/// COHORS_CONSTRUCTION_BENCH_OUT=path) to run the full workloads and print p50/p95/p99 and allocations. Local only:
/// not part of CI.
/// </summary>
[TestSuite]
public class ConstructionBenchmarkTest
{
	private const int Size = 256;
	private const int Seed = 2178;

	/// <summary>Cells in one flat array; a footprint covers every cell its bounds touch.</summary>
	private sealed class FlatGridWorld : IPlacementWorld
	{
		private readonly long[] _cells = new long[Size * Size];
		private readonly Dictionary<long, (int X0, int Y0, int X1, int Y1)> _tokens = new();
		private long _next = 1;

		public long Revision { get; private set; }

		private static (int X0, int Y0, int X1, int Y1) Cover(PlacementShape s) =>
			((int)Math.Floor(s.BoundsMin.X + 1e-9), (int)Math.Floor(s.BoundsMin.Y + 1e-9),
				(int)Math.Ceiling(s.BoundsMax.X - 1e-9), (int)Math.Ceiling(s.BoundsMax.Y - 1e-9));

		public FootprintStatus Query(PlacementShape shape)
		{
			var (x0, y0, x1, y1) = Cover(shape);
			if (x0 < 0 || y0 < 0 || x1 > Size || y1 > Size)
			{
				return FootprintStatus.OutOfBounds;
			}
			for (var y = y0; y < y1; y++)
			{
				for (var x = x0; x < x1; x++)
				{
					if (_cells[y * Size + x] != 0) { return FootprintStatus.Blocked; }
				}
			}
			return FootprintStatus.Free;
		}

		public bool TryReserve(PlacementShape shape, out ReservationToken token)
		{
			token = ReservationToken.None;
			if (Query(shape) != FootprintStatus.Free) { return false; }
			var area = Cover(shape);
			var id = _next++;
			for (var y = area.Y0; y < area.Y1; y++)
			{
				for (var x = area.X0; x < area.X1; x++) { _cells[y * Size + x] = id; }
			}
			_tokens[id] = area;
			Revision++;
			token = new ReservationToken(id);
			return true;
		}

		public bool Release(ReservationToken token)
		{
			if (!_tokens.Remove(token.Value, out var area)) { return false; }
			for (var y = area.Y0; y < area.Y1; y++)
			{
				for (var x = area.X0; x < area.X1; x++) { _cells[y * Size + x] = 0; }
			}
			Revision++;
			return true;
		}

		public bool IsReserved(ReservationToken token) => _tokens.ContainsKey(token.Value);
	}

	private static readonly Footprint Box = Footprint.Rectangle(2, 2);

	/// <summary>2x2 footprints at random cell corners, so batches overlap each other and earlier sites.</summary>
	private static PlacementRequest[] Requests(Random rng, int count, long firstId)
	{
		var requests = new PlacementRequest[count];
		for (var i = 0; i < count; i++)
		{
			requests[i] = new PlacementRequest
			{
				RequestId = firstId + i,
				Owner = new EntityId(1, 1),
				DefinitionKey = "house",
				Footprint = Box,
				Position = new PlacementPoint(1 + rng.Next(Size - 2), 1 + rng.Next(Size - 2)),
				RotationRadians = rng.Next(4) * Math.PI / 2,
				RequiredWork = 1_000_000,
			};
		}
		return requests;
	}

	private static (ConstructionSystem System, FlatGridWorld World) NewSystem(Random rng, int existingSites)
	{
		var world = new FlatGridWorld();
		var validator = new PlacementValidator(world);
		// One pure constraint, so the benchmark covers the rule path too.
		validator.AddConstraint(new DelegatePlacementConstraint("no_edge", (_, s) => s.BoundsMin.X < 1 ? "edge" : null));
		var system = new ConstructionSystem(validator);
		system.CommitBatch(Requests(rng, existingSites, 1_000_000));
		return (system, world);
	}

	private static string Summary(string name, double[] samples, long allocated, string extra)
	{
		Array.Sort(samples);
		double P(double q) => samples[Math.Min(samples.Length - 1, (int)(q * samples.Length))];
		return $"{name} {extra} iterations={samples.Length} p50={P(0.5):F4}ms p95={P(0.95):F4}ms p99={P(0.99):F4}ms alloc_per_iteration={allocated / samples.Length}B";
	}

	/// <summary>Read-only previews of a batch against a world that already holds 2,000 sites.</summary>
	private static string PreviewBatch(int count, int iterations)
	{
		var rng = new Random(Seed);
		var (system, _) = NewSystem(rng, 2000);
		var requests = Requests(rng, count, 1);
		var accepted = 0;
		foreach (var r in requests) { if (system.Preview(r).Accepted) { accepted++; } }
		for (var w = 0; w < 20; w++) { foreach (var r in requests) { system.Preview(r); } }
		var samples = new double[iterations];
		var alloc0 = GC.GetAllocatedBytesForCurrentThread();
		for (var i = 0; i < iterations; i++)
		{
			var sw = Stopwatch.StartNew();
			foreach (var r in requests) { system.Preview(r); }
			sw.Stop();
			samples[i] = sw.Elapsed.TotalMilliseconds;
		}
		var allocated = GC.GetAllocatedBytesForCurrentThread() - alloc0;
		return Summary("preview_batch", samples, allocated, $"requests={count} existing_sites=2000 accepted={accepted}");
	}

	/// <summary>CommitBatch on a fresh world with 2,000 sites per sample; only the batch call is timed and counted.</summary>
	private static string CommitBatch(int count, int iterations)
	{
		var samples = new double[iterations];
		long allocated = 0;
		var accepted = 0;
		for (var i = -10; i < iterations; i++)
		{
			var rng = new Random(Seed + Math.Max(i, 0));
			var (system, _) = NewSystem(rng, 2000);
			var requests = Requests(rng, count, 1);
			var alloc0 = GC.GetAllocatedBytesForCurrentThread();
			var sw = Stopwatch.StartNew();
			var results = system.CommitBatch(requests);
			sw.Stop();
			var bytes = GC.GetAllocatedBytesForCurrentThread() - alloc0;
			if (i < 0) { continue; } // warm-up
			samples[i] = sw.Elapsed.TotalMilliseconds;
			allocated += bytes;
			if (i == 0) { foreach (var r in results) { if (r.Accepted) { accepted++; } } }
		}
		return Summary("commit_batch", samples, allocated, $"requests={count} existing_sites=2000 accepted_first={accepted}");
	}

	/// <summary>1,000 live sites, one builder each, one Contribute per site per tick. Sites never complete.</summary>
	private static (ConstructionSystem System, ConstructionSiteId[] Sites) ThousandSites(long passive)
	{
		var system = new ConstructionSystem(new PlacementValidator(new FlatGridWorld()));
		var sites = new ConstructionSiteId[1000];
		for (var i = 0; i < sites.Length; i++)
		{
			// 2x2 footprints on a 4-unit lattice: no overlap, all accepted.
			var result = system.Commit(new PlacementRequest
			{
				RequestId = i + 1, Owner = new EntityId(1, 1), DefinitionKey = "house", Footprint = Box,
				Position = new PlacementPoint(2 + (i % 50) * 4, 2 + (i / 50) * 4), RequiredWork = long.MaxValue / 2,
				PassiveWorkPerTick = passive,
			});
			sites[i] = result.Site;
		}
		return (system, sites);
	}

	private static string Contributions(int iterations)
	{
		var (system, sites) = ThousandSites(0);
		ulong tick = 0;
		void OneTick()
		{
			for (var i = 0; i < sites.Length; i++)
			{
				system.Contribute(sites[i], new EntityId((uint)(i + 10), 1), 3, tick);
			}
			tick++;
		}
		for (var w = 0; w < 20; w++) { OneTick(); }
		var samples = new double[iterations];
		var alloc0 = GC.GetAllocatedBytesForCurrentThread();
		for (var i = 0; i < iterations; i++)
		{
			var sw = Stopwatch.StartNew();
			OneTick();
			sw.Stop();
			samples[i] = sw.Elapsed.TotalMilliseconds;
		}
		var allocated = GC.GetAllocatedBytesForCurrentThread() - alloc0;
		system.TryGetSite(sites[0], out var first);
		return Summary("contribute_tick", samples, allocated, $"sites={sites.Length} contributions_per_tick={sites.Length} work_on_site1={first.CompletedWork}");
	}

	private static string PassiveStep(int iterations)
	{
		var (system, _) = ThousandSites(1);
		for (var w = 0; w < 20; w++) { system.Step(); }
		var samples = new double[iterations];
		var alloc0 = GC.GetAllocatedBytesForCurrentThread();
		for (var i = 0; i < iterations; i++)
		{
			var sw = Stopwatch.StartNew();
			system.Step();
			sw.Stop();
			samples[i] = sw.Elapsed.TotalMilliseconds;
		}
		var allocated = GC.GetAllocatedBytesForCurrentThread() - alloc0;
		return Summary("passive_step", samples, allocated, $"sites={system.ActiveSiteCount}");
	}

	[TestCase]
	public void SmokeCaseRuns()
	{
		AssertThat(PreviewBatch(50, 3)).Contains("accepted=");
		AssertThat(CommitBatch(50, 3)).Contains("accepted_first=");
		AssertThat(Contributions(3)).Contains("sites=1000");
		AssertThat(PassiveStep(3)).Contains("sites=1000");
	}

	[TestCase]
	public void FullBenchmarkWhenRequested()
	{
		if (System.Environment.GetEnvironmentVariable("COHORS_CONSTRUCTION_BENCH") != "1") { return; }
		var lines = new List<string>();
		foreach (var count in new[] { 100, 500, 1000 }) { lines.Add(PreviewBatch(count, 500)); }
		foreach (var count in new[] { 100, 500, 1000 }) { lines.Add(CommitBatch(count, 200)); }
		lines.Add(Contributions(500));
		lines.Add(PassiveStep(500));
		foreach (var line in lines) { Console.WriteLine("CONSTRUCTIONBENCH " + line); }
		var path = System.Environment.GetEnvironmentVariable("COHORS_CONSTRUCTION_BENCH_OUT");
		if (!string.IsNullOrEmpty(path)) { File.WriteAllLines(path, lines); }
	}
}
