namespace Cohors.Tests;

using System;
using System.IO;
using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Movement;
using Cohors.Simulation;
using static GdUnit4.Assertions;

/// <summary>M4-07: seeded RNG, state hash, command log and replay.</summary>
[TestSuite]
public class SimulationDeterminismTest
{
	private static Vec2[] Units(int n) => Enumerable.Range(0, n).Select(i => new Vec2(i % 8 * 2f, i / 8 * 2f)).ToArray();

	private static EntityId Id(int i) => new((uint)i, EntityId.FirstGeneration);

	private static CommandLog Scenario(int n)
	{
		var log = new CommandLog();
		log.Record(0, Enumerable.Range(0, n).Select(i => SimCommand.Wander(Id(i), new Vec2(40f, 40f), 20f)).ToArray());
		log.Record(10, new[] { SimCommand.Move(Id(0), new Vec2(5f, 5f)), SimCommand.Stop(Id(1)) });
		log.Record(10, new[] { SimCommand.Wander(Id(2), new Vec2(0f, 0f), 8f) });
		return log;
	}

	[TestCase]
	public void ReplayOfTheSameLogGivesTheSameHashPerTick()
	{
		var a = SimulationReplay.Run(new SimulationConfig { Seed = 42 }, Units(24), Scenario(24), 60, out _);
		var b = SimulationReplay.Run(new SimulationConfig { Seed = 42 }, Units(24), Scenario(24), 60, out _);
		AssertThat(a.SequenceEqual(b)).IsTrue();
		AssertThat(a.Distinct().Count() > 30).OverrideFailureMessage("hash should change as units move").IsTrue();
	}

	[TestCase]
	public void ReplayFromASerializedLogMatches()
	{
		var original = Scenario(24);
		var text = original.Serialize();
		var parsed = CommandLog.Parse(text);
		AssertThat(parsed.Serialize()).IsEqual(text);
		AssertThat(parsed.Batches.Count).IsEqual(3);
		AssertThat(parsed.Batches[1].Tick).IsEqual(10UL);
		AssertThat(parsed.Batches[2].Commands.Length).IsEqual(1);
		var a = SimulationReplay.Run(new SimulationConfig { Seed = 7 }, Units(24), original, 40, out _);
		var b = SimulationReplay.Run(new SimulationConfig { Seed = 7 }, Units(24), parsed, 40, out _);
		AssertThat(a.SequenceEqual(b)).IsTrue();
	}

	[TestCase]
	public void RecordedLiveRunReplaysToTheSameHashes()
	{
		var world = new SimulationWorld(new SimulationConfig { Seed = 9 }) { Log = new CommandLog() };
		var ids = world.CreateUnits(Units(16));
		var live = new ulong[30];
		for (var t = 0; t < 30; t++)
		{
			if (t % 7 == 0)
			{
				world.SubmitCommands(ids.Select(id => SimCommand.Wander(id, new Vec2(30f, 30f), 15f)).ToArray());
			}
			world.Step();
			live[t] = world.ComputeStateHash();
		}
		var replayed = SimulationReplay.Run(new SimulationConfig { Seed = 9 }, Units(16), world.Log!, 30, out _);
		AssertThat(live.SequenceEqual(replayed)).IsTrue();
	}

	/// <summary>A grid whose elevation rises with x (0.5 per column), so ground heights change as units wander.</summary>
	private static SimulationConfig Terrain(ulong seed)
	{
		var nav = new Navigation.Grid.NavigationWorld(64, 64, 1f, 16);
		for (var y = 0; y < 64; y++)
		{
			for (var x = 0; x < 64; x++)
			{
				nav.SetElevation(new Navigation.Grid.CellCoord(x, y), x * 0.5f);
			}
		}
		return new SimulationConfig { Seed = seed, Navigation = nav };
	}

	/// <summary>Every third unit flies (altitude 9 + its index), the others are ground or water.</summary>
	private static SimUnitProfile[] Profiles(int n) => Enumerable.Range(0, n)
		.Select(i => i % 3 == 0 ? SimUnitProfile.Air(9f + i) : i % 3 == 1 ? SimUnitProfile.Ground : SimUnitProfile.Water).ToArray();

	[TestCase]
	public void ReplayWithHeightsGivesTheSameHashesAndHeights()
	{
		var world = new SimulationWorld(Terrain(11)) { Log = new CommandLog() };
		var ids = world.CreateUnits(Units(24), Profiles(24));
		var live = new ulong[40];
		for (var t = 0; t < 40; t++)
		{
			if (t % 9 == 0)
			{
				world.SubmitCommands(ids.Select(id => SimCommand.Wander(id, new Vec2(30f, 30f), 20f)).ToArray());
			}
			world.Step();
			live[t] = world.ComputeStateHash();
		}
		var parsed = CommandLog.Parse(world.Log!.Serialize());
		var replayed = SimulationReplay.Run(Terrain(11), Units(24), Profiles(24), parsed, 40, out var again);
		AssertThat(live.SequenceEqual(replayed)).IsTrue();
		AssertThat(again.GetSnapshot().Heights.ToArray()).IsEqual(world.GetSnapshot().Heights.ToArray());
		var heights = world.GetSnapshot().Heights;
		var positions = world.GetSnapshot().Positions;
		for (var i = 0; i < 24; i++)
		{
			var expected = i % 3 == 0 ? 9f + i : (int)MathF.Floor(positions[i].X) * 0.5f;
			AssertThat(heights[i]).OverrideFailureMessage($"unit {i}").IsEqual(expected);
		}
		// The same run with ground units only differs: the hash covers height.
		var flat = SimulationReplay.Run(Terrain(11), Units(24), parsed, 40, out _);
		AssertThat(flat[^1] != live[^1]).OverrideFailureMessage("height is not in the replay hash").IsTrue();
	}

	[TestCase]
	public void ADifferentSeedChangesARandomScenario()
	{
		var a = SimulationReplay.Run(new SimulationConfig { Seed = 1 }, Units(24), Scenario(24), 30, out _);
		var b = SimulationReplay.Run(new SimulationConfig { Seed = 2 }, Units(24), Scenario(24), 30, out _);
		AssertThat(a[^1] != b[^1]).IsTrue();
	}

	[TestCase]
	public void ASeedDoesNotChangeAScenarioWithoutRandomness()
	{
		var log = new CommandLog();
		log.Record(0, new[] { SimCommand.Move(Id(0), new Vec2(20f, 20f)) });
		var a = SimulationReplay.Run(new SimulationConfig { Seed = 1 }, Units(8), log, 30, out _);
		var b = SimulationReplay.Run(new SimulationConfig { Seed = 2 }, Units(8), log, 30, out _);
		AssertThat(a.SequenceEqual(b)).IsTrue();
	}

	[TestCase]
	public void RngSequenceIsFixedForASeed()
	{
		var r = new SimRandom(123);
		var first = new[] { r.NextUInt64(), r.NextUInt64(), r.NextUInt64() };
		var again = new SimRandom(123);
		AssertThat(first[0]).IsEqual(again.NextUInt64());
		AssertThat(first[1]).IsEqual(again.NextUInt64());
		AssertThat(first[2]).IsEqual(again.NextUInt64());
		// SplitMix64 reference value for seed 0.
		AssertThat(new SimRandom(0).NextUInt64()).IsEqual(0xE220A8397B1DCDAFUL);
		for (var i = 0; i < 1000; i++)
		{
			var f = r.NextFloat();
			AssertThat(f >= 0f && f < 1f).IsTrue();
		}
	}

	[TestCase]
	public void CommandBatchesApplyInSubmissionOrder()
	{
		// Two Move orders for one unit in one tick: the later one wins, on every run.
		for (var run = 0; run < 3; run++)
		{
			var world = new SimulationWorld();
			var ids = world.CreateUnits(new[] { new Vec2(0f, 0f) });
			world.SubmitCommands(new[] { SimCommand.Move(ids[0], new Vec2(50f, 0f)) });
			world.SubmitCommands(new[] { SimCommand.Move(ids[0], new Vec2(-50f, 0f)) });
			for (var i = 0; i < 20; i++)
			{
				world.Step();
			}
			AssertThat(world.GetSnapshot().Positions[0].X < 0f).IsTrue();
		}
		// Swapping the batches swaps the outcome, so the hash depends on order.
		ulong Hash(bool swap)
		{
			var world = new SimulationWorld();
			var ids = world.CreateUnits(Units(4));
			var one = new[] { SimCommand.Move(ids[0], new Vec2(30f, 0f)) };
			var two = new[] { SimCommand.Move(ids[0], new Vec2(0f, 30f)) };
			world.SubmitCommands(swap ? two : one);
			world.SubmitCommands(swap ? one : two);
			for (var i = 0; i < 20; i++)
			{
				world.Step();
			}
			return world.ComputeStateHash();
		}
		AssertThat(Hash(false) == Hash(false)).IsTrue();
		AssertThat(Hash(false) != Hash(true)).IsTrue();
	}

	[TestCase]
	public void HashCoversPositionHeightFacingAndLiveIds()
	{
		var baseline = new SimulationWorld();
		baseline.CreateUnits(Units(3));
		var h = baseline.ComputeStateHash();

		var moved = new SimulationWorld();
		var movedPositions = Units(3);
		movedPositions[1] = new Vec2(99f, 99f);
		moved.CreateUnits(movedPositions);
		AssertThat(moved.ComputeStateHash() != h).OverrideFailureMessage("position").IsTrue();

		var fewer = new SimulationWorld();
		fewer.CreateUnits(Units(2));
		AssertThat(fewer.ComputeStateHash() != h).OverrideFailureMessage("live count").IsTrue();

		// Packed ids: same count, tick and positions, different generation.
		var a = new SimulationWorld();
		a.CreateUnits(Units(2));
		var b = new SimulationWorld();
		b.CreateUnits(Units(2));
		AssertThat(a.ComputeStateHash()).IsEqual(b.ComputeStateHash());
		AssertThat(WithId(a, 1, EntityId.FirstGeneration + 1)).OverrideFailureMessage("packed ids").IsNotEqual(b.ComputeStateHash());

		// Facing: same tick and position, different facing.
		var c = new SimulationWorld();
		c.CreateUnits(Units(2));
		var d = new SimulationWorld();
		d.CreateUnits(Units(2));
		AssertThat(WithFacing(c, new Vec2(0f, 1f))).OverrideFailureMessage("facing").IsNotEqual(WithFacing(d, new Vec2(1f, 0f)));

		// Height: same tick, position and facing, one unit at altitude.
		var ground = new SimulationWorld();
		ground.CreateUnits(Units(2));
		var air = new SimulationWorld();
		air.CreateUnits(Units(2), new[] { SimUnitProfile.Ground, SimUnitProfile.Air(10f) });
		AssertThat(air.ComputeStateHash()).OverrideFailureMessage("height").IsNotEqual(ground.ComputeStateHash());
	}

	private static ulong WithId(SimulationWorld world, int index, uint generation)
	{
		var ids = (EntityId[])typeof(SimulationWorld).GetField("_ids", BF)!.GetValue(world)!;
		ids[index] = new EntityId((uint)index, generation);
		return world.ComputeStateHash();
	}

	private static ulong WithFacing(SimulationWorld world, Vec2 facing)
	{
		var units = (Array)typeof(SimulationWorld).GetField("_units", BF)!.GetValue(world)!;
		var unit = units.GetValue(0)!;
		unit.GetType().GetField("Facing")!.SetValue(unit, facing);
		units.SetValue(unit, 0);
		return world.ComputeStateHash();
	}

	private const System.Reflection.BindingFlags BF = System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance;

	[TestCase]
	public void CommandLogRejectsDecreasingTicksAndHugeCounts()
	{
		var log = new CommandLog();
		log.Record(5, new[] { SimCommand.Stop(Id(0)) });
		try { log.Record(4, new[] { SimCommand.Stop(Id(0)) }); AssertThat(false).OverrideFailureMessage("Record accepted a lower tick").IsTrue(); }
		catch (ArgumentException) { }
		try { CommandLog.Parse("cohors-command-log 2\nbatch 5 0\nbatch 4 0\n"); AssertThat(false).OverrideFailureMessage("Parse accepted a lower tick").IsTrue(); }
		catch (FormatException) { }
		try { CommandLog.Parse("cohors-command-log 2\nbatch 0 2147483647\n"); AssertThat(false).OverrideFailureMessage("Parse accepted a huge count").IsTrue(); }
		catch (FormatException) { }
	}

	[TestCase]
	public void SimulationSourceUsesNoGlobalRandom()
	{
		var root = ProjectRoot();
		var banned = new[] { "GD.Rand", "Random.Shared", "new Random(", "System.Random", "RandomNumberGenerator", "Guid.NewGuid", "DateTime.Now", "DateTime.UtcNow" };
		var files = Directory.GetFiles(Path.Combine(root, "addons", "cohors", "dotnet", "Simulation"), "*.cs", SearchOption.AllDirectories)
			.Where(f => !f.Contains("Hosting") && !f.EndsWith("Benchmark.cs") && !f.EndsWith("SimRandom.cs")).ToArray();
		AssertThat(files.Length > 0).IsTrue();
		foreach (var file in files)
		{
			var text = File.ReadAllText(file);
			foreach (var word in banned)
			{
				AssertThat(text.Contains(word)).OverrideFailureMessage($"{file} uses {word}").IsFalse();
			}
		}
	}

	private static string ProjectRoot()
	{
		var dir = new DirectoryInfo(AppContext.BaseDirectory);
		while (dir != null && !Directory.Exists(Path.Combine(dir.FullName, "addons", "cohors", "dotnet", "Simulation")))
		{
			dir = dir.Parent;
		}
		if (dir != null)
		{
			return dir.FullName;
		}
		return Godot.ProjectSettings.GlobalizePath("res://");
	}
}
