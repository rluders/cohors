namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Movement;
using Cohors.Navigation.Grid;
using Cohors.Simulation.Hosting;
using Cohors.Simulation;
using static GdUnit4.Assertions;

/// <summary>
/// M4-08 follow-up: the world finds neighbours through its spatial index (no all-pairs loop), and runs
/// injected steering and path kernels (the C++ ones in production) with the C# code as the fallback.
/// </summary>
[TestSuite]
public class SimulationKernelsTest
{
	private static Vec2[] Cluster(int count) =>
		Enumerable.Range(0, count).Select(i => new Vec2(i % 12 * 0.4f, i / 12 * 0.4f)).ToArray();

	private static NavigationWorld Walled()
	{
		var nav = new NavigationWorld(64, 32, 1f, 16);
		for (var y = 0; y < 32; y++)
		{
			if (y < 12 || y > 20)
			{
				nav.SetBlocked(new CellCoord(32, y), true);
			}
		}
		return nav;
	}

	private static bool RequireNative() => Environment.GetEnvironmentVariable("COHORS_REQUIRE_NATIVE") == "1";

	/// <summary>The C# pipeline behind the kernel interface: the plumbing must not change a result.</summary>
	private sealed class ManagedSteeringKernel : ISteeringKernel
	{
		private readonly SteeringConfig _config;
		public int Calls;
		public readonly List<int[]> Rows = new();

		public ManagedSteeringKernel(SteeringConfig config)
		{
			_config = config;
		}

		public void Compute(ReadOnlySpan<Vec2> positions, ReadOnlySpan<Vec2> velocities, ReadOnlySpan<Vec2> targets,
			ReadOnlySpan<byte> modes, int[] offsets, ReadOnlySpan<int> indices, Span<Vec2> desired)
		{
			Calls++;
			Rows.Clear();
			var neighbors = new List<SteeringNeighbor>();
			for (var i = 0; i < positions.Length; i++)
			{
				neighbors.Clear();
				var row = new List<int>();
				for (var k = offsets[i]; k < offsets[i + 1]; k++)
				{
					neighbors.Add(new SteeringNeighbor(positions[indices[k]], indices[k]));
					row.Add(indices[k]);
				}
				Rows.Add(row.ToArray());
				desired[i] = SteeringPipeline.DesiredVelocity(positions[i], velocities[i], i, targets[i], (TargetMode)modes[i],
					neighbors.ToArray(), ReadOnlySpan<SteeringObstacle>.Empty, _config);
			}
		}
	}

	private sealed class ManagedPathKernel : IPathKernel
	{
		public int Queries;

		public GridPathResult[] FindMany(NavigationWorld world, ReadOnlySpan<(CellCoord Start, CellCoord Goal)> queries, int maxExpansions)
		{
			var finder = new GridPathfinder();
			var results = new GridPathResult[queries.Length];
			for (var i = 0; i < results.Length; i++)
			{
				Queries++;
				results[i] = finder.Find(world, queries[i].Start, queries[i].Goal, GridSearchAlgorithm.AStar, DiagonalPolicy.NoCornerCutting, maxExpansions);
			}
			return results;
		}
	}

	private static ulong[] Run(SimulationConfig config, Vec2[] units, int ticks, Vec2 target)
	{
		var world = new SimulationWorld(config);
		var ids = world.CreateUnits(units);
		world.SubmitCommands(ids.Select(id => SimCommand.Move(id, target)).ToArray());
		var hashes = new ulong[ticks];
		for (var t = 0; t < ticks; t++)
		{
			world.Step();
			hashes[t] = world.ComputeStateHash();
		}
		return hashes;
	}

	[TestCase]
	public void SteeringKernelRowsAreTheBruteForceNeighboursEvenPastTheQueryCap()
	{
		var steering = SteeringConfig.Default;
		var kernel = new ManagedSteeringKernel(steering);
		// A tiny index cap: a capped row would drop neighbours of this dense cluster.
		var world = new SimulationWorld(new SimulationConfig { SteeringKernel = kernel, MaxQueryResults = 2 });
		var units = Cluster(60);
		world.CreateUnits(units);
		world.Step();
		AssertThat(kernel.Calls).IsEqual(1);
		var radius = steering.SeparationRadius;
		var anyDense = false;
		for (var i = 0; i < units.Length; i++)
		{
			var expected = Enumerable.Range(0, units.Length)
				.Where(j => j != i && (double)(units[j] - units[i]).Length <= radius).OrderBy(j => j).ToArray();
			var actual = kernel.Rows[i].OrderBy(j => j).ToArray();
			AssertThat(actual.SequenceEqual(expected)).OverrideFailureMessage($"unit {i}: neighbours {string.Join(",", actual)} != {string.Join(",", expected)}").IsTrue();
			anyDense |= expected.Length > 2;
		}
		AssertThat(anyDense).OverrideFailureMessage("the cluster must exceed the cap").IsTrue();
		AssertThat(world.MaxQueryResults).IsEqual(2);
	}

	[TestCase]
	public void SteeringKernelGivesTheSameRunAsTheBuiltInPipeline()
	{
		var units = Cluster(48);
		var plain = Run(new SimulationConfig(), units, 40, new Vec2(30f, 5f));
		var kernel = Run(new SimulationConfig { SteeringKernel = new ManagedSteeringKernel(SteeringConfig.Default) }, units, 40, new Vec2(30f, 5f));
		AssertThat(plain.SequenceEqual(kernel)).IsTrue();
	}

	[TestCase]
	public void PathKernelGivesTheSameRunAsTheBuiltInSearchAndBatchesTheOrders()
	{
		var units = Enumerable.Range(0, 20).Select(i => new Vec2(4f + i % 5, 4f + i / 5 * 2f)).ToArray();
		var path = new ManagedPathKernel();
		var plain = Run(new SimulationConfig { Navigation = Walled() }, units, 60, new Vec2(55f, 16f));
		var kernel = Run(new SimulationConfig { Navigation = Walled(), PathKernel = path }, units, 60, new Vec2(55f, 16f));
		AssertThat(plain.SequenceEqual(kernel)).IsTrue();
		AssertThat(path.Queries).IsEqual(20);
	}

	[TestCase]
	public void UnroutableOrdersAreCountedThroughThePathKernel()
	{
		var nav = Walled();
		nav.SetBlocked(new CellCoord(50, 10), true);
		var world = new SimulationWorld(new SimulationConfig { Navigation = nav, PathKernel = new ManagedPathKernel() });
		var ids = world.CreateUnits(new[] { new Vec2(4f, 4f) });
		world.SubmitCommands(new[] { SimCommand.Move(ids[0], new Vec2(50.5f, 10.5f)) });
		world.Step();
		AssertThat(world.UnroutableCommands).IsEqual(1L);
	}

	[TestCase]
	[RequireGodotRuntime]
	public void NativeKernelsMatchTheManagedCodeOverAWholeRun()
	{
		if (!NativeSimulationKernels.Available)
		{
			AssertThat(RequireNative()).OverrideFailureMessage("cohors_native is not loaded (COHORS_REQUIRE_NATIVE=1)").IsFalse();
			return;
		}
		var units = Enumerable.Range(0, 120).Select(i => new Vec2(4f + i % 12 * 0.9f, 4f + i / 12 * 0.9f)).ToArray();
		var target = new Vec2(55f, 16f);
		var managed = new SimulationWorld(new SimulationConfig { Navigation = Walled() });
		var native = new SimulationWorld(NativeSimulationKernels.Apply(new SimulationConfig { Navigation = Walled() }));
		AssertThat(native.UsesSteeringKernel && native.UsesPathKernel).IsTrue();
		AssertThat(managed.UsesSteeringKernel || managed.UsesPathKernel).IsFalse();
		var a = managed.CreateUnits(units);
		var b = native.CreateUnits(units);
		managed.SubmitCommands(a.Select(id => SimCommand.Move(id, target)).ToArray());
		native.SubmitCommands(b.Select(id => SimCommand.Move(id, target)).ToArray());
		for (var t = 0; t < 120; t++)
		{
			managed.Step();
			native.Step();
		}
		AssertThat(native.UnroutableCommands).IsEqual(managed.UnroutableCommands);
		var pm = managed.GetSnapshot().Positions;
		var pn = native.GetSnapshot().Positions;
		var worst = 0f;
		for (var i = 0; i < units.Length; i++)
		{
			worst = Math.Max(worst, (pm[i] - pn[i]).Length);
		}
		AssertThat(worst < 0.5f).OverrideFailureMessage($"native and managed positions differ by {worst}").IsTrue();
	}

	[TestCase]
	[RequireGodotRuntime]
	public void NativePathCostsEqualTheManagedCosts()
	{
		if (!NativeSimulationKernels.Available)
		{
			AssertThat(RequireNative()).OverrideFailureMessage("cohors_native is not loaded (COHORS_REQUIRE_NATIVE=1)").IsFalse();
			return;
		}
		var nav = Walled();
		var native = NativeSimulationKernels.CreatePathfinder()!;
		var queries = new[]
		{
			(new CellCoord(3, 3), new CellCoord(60, 25)),
			(new CellCoord(10, 30), new CellCoord(50, 2)),
			(new CellCoord(3, 3), new CellCoord(20, 20)),
			(new CellCoord(3, 3), new CellCoord(32, 5)),
		};
		var fromNative = native.FindMany(nav, queries, 20_000);
		var finder = new GridPathfinder();
		for (var i = 0; i < queries.Length; i++)
		{
			var expected = finder.Find(nav, queries[i].Item1, queries[i].Item2, GridSearchAlgorithm.AStar, DiagonalPolicy.NoCornerCutting, 20_000);
			AssertThat(fromNative[i].Status).IsEqual(expected.Status);
			AssertThat(fromNative[i].Cost).IsEqual(expected.Cost);
		}
	}
}
