namespace Cohors.Tests;

using System;
using System.Linq;
using System.Reflection;
using GdUnit4;
using Cohors.Core;
using Cohors.Movement;
using Cohors.Navigation.Grid;
using Cohors.Simulation;
using static GdUnit4.Assertions;

/// <summary>M4-01: the SimulationWorld facade, its fixed-step accumulator, the pipeline, and its isolation from the SceneTree.</summary>
[TestSuite]
public class SimulationWorldTest
{
	private static Vec2[] Grid(int count) =>
		Enumerable.Range(0, count).Select(i => new Vec2(i % 10 * 3f, i / 10 * 3f)).ToArray();

	private static SimCommand[] MoveAll(EntityId[] ids, Vec2 target) =>
		ids.Select(id => SimCommand.Move(id, target)).ToArray();

	[TestCase]
	public void UnitsStartInTeamZeroAndTheOwnerCanChange()
	{
		var world = new SimulationWorld();
		var ids = world.CreateUnits(Grid(2));
		AssertThat(world.TryGetTeam(ids[0], out var team) && team == 0).IsTrue();
		AssertThat(world.SetTeam(ids[0], 3)).IsTrue();
		AssertThat(world.SetTeam(ids[1], -1)).IsTrue();
		AssertThat(world.TryGetTeam(ids[0], out team) && team == 3).IsTrue();
		AssertThat(world.TryGetTeam(ids[1], out team) && team == -1).IsTrue();
	}

	[TestCase]
	public void AnInvalidOrStaleOwnerChangeWritesNothing()
	{
		var world = new SimulationWorld();
		var id = world.CreateUnits(Grid(1))[0];
		AssertThat(world.SetTeam(id, -2)).IsFalse();
		AssertThat(world.SetTeam(new EntityId(id.Index + 5, id.Generation), 4)).IsFalse();
		AssertThat(world.TryGetTeam(new EntityId(id.Index + 5, id.Generation), out _)).IsFalse();
		AssertThat(world.TryGetTeam(id, out var team) && team == 0).IsTrue();
	}

	[TestCase]
	public void TheOwnerSurvivesSteps()
	{
		var world = new SimulationWorld();
		var id = world.CreateUnits(Grid(1))[0];
		world.SetTeam(id, 2);
		world.Step();
		world.Step();
		AssertThat(world.TryGetTeam(id, out var team) && team == 2).IsTrue();
	}

	[TestCase]
	public void CreatedUnitsAppearInTheSnapshotInOrder()
	{
		var world = new SimulationWorld();
		var ids = world.CreateUnits(Grid(25));
		world.Step();
		var snapshot = world.GetSnapshot();
		AssertThat(ids.Length).IsEqual(25);
		AssertThat(snapshot.Count).IsEqual(25);
		AssertThat(snapshot.Tick).IsEqual(1UL);
		for (var i = 0; i < ids.Length; i++)
		{
			AssertThat(ids[i].IsValid).IsTrue();
			AssertThat(snapshot.Ids[i] == ids[i]).IsTrue();
			AssertThat(snapshot.Positions[i] == Grid(25)[i]).OverrideFailureMessage($"unit {i} moved without an order").IsTrue();
		}
	}

	[TestCase]
	public void OrderedUnitsMoveTowardTheTarget()
	{
		var world = new SimulationWorld();
		var ids = world.CreateUnits(new[] { new Vec2(0f, 0f), new Vec2(0f, 20f) });
		world.SubmitCommands(MoveAll(ids, new Vec2(30f, 10f)));
		for (var i = 0; i < 30; i++)
		{
			world.Step();
		}
		var snapshot = world.GetSnapshot();
		AssertThat(snapshot.Positions[0].X > 1f).IsTrue();
		AssertThat(snapshot.Positions[1].X > 1f).IsTrue();
		for (var i = 0; i < 400; i++)
		{
			world.Step();
		}
		foreach (var position in world.GetSnapshot().Positions)
		{
			AssertThat((position - new Vec2(30f, 10f)).Length < 2.5f).OverrideFailureMessage($"arrived at {position}").IsTrue();
		}
	}

	[TestCase]
	public void ABatchIsVisibleInTheNextStepNotMidStep()
	{
		var world = new SimulationWorld();
		var ids = world.CreateUnits(new[] { new Vec2(0f, 0f) });
		world.Step();
		world.SubmitCommands(MoveAll(ids, new Vec2(50f, 0f)));
		// Submitting does not touch the world.
		AssertThat(world.GetSnapshot().Velocities[0] == Vec2.Zero).IsTrue();
		world.Step();
		// One tick of latency at most: the very next step already moved the unit.
		AssertThat(world.GetSnapshot().Positions[0].X > 0f).IsTrue();
	}

	[TestCase]
	public void ANonexistentOrStaleUnitIsRejectedAndCounted()
	{
		var world = new SimulationWorld();
		world.CreateUnits(Grid(1));
		world.SubmitCommands(new[]
		{
			SimCommand.Move(new EntityId(5, 1), new Vec2(1f, 1f)),
			SimCommand.Move(new EntityId(0, 9), new Vec2(1f, 1f)),
			SimCommand.Move(EntityId.Invalid, new Vec2(1f, 1f)),
		});
		world.Step();
		AssertThat(world.RejectedCommands).IsEqual(3L);
	}

	[TestCase]
	public void StopDropsTheOrder()
	{
		var world = new SimulationWorld();
		var ids = world.CreateUnits(new[] { new Vec2(0f, 0f) });
		world.SubmitCommands(MoveAll(ids, new Vec2(100f, 0f)));
		for (var i = 0; i < 10; i++)
		{
			world.Step();
		}
		world.SubmitCommands(new[] { SimCommand.Stop(ids[0]) });
		for (var i = 0; i < 60; i++)
		{
			world.Step();
		}
		var snapshot = world.GetSnapshot();
		AssertThat(snapshot.Velocities[0].Length < 1e-3f).IsTrue();
		AssertThat(snapshot.Positions[0].X < 50f).IsTrue();
	}

	[TestCase]
	public void NavigationIsInjectedAndRoutesAroundWalls()
	{
		var nav = new NavigationWorld(20, 20, 1f, 8);
		for (var y = 0; y < 15; y++)
		{
			nav.SetBlocked(new CellCoord(10, y), true);
		}
		var world = new SimulationWorld(new SimulationConfig { Navigation = nav });
		var ids = world.CreateUnits(new[] { new Vec2(2.5f, 5.5f) });
		world.SubmitCommands(MoveAll(ids, new Vec2(17.5f, 5.5f)));
		var wentAround = false;
		for (var i = 0; i < 600; i++)
		{
			world.Step();
			wentAround |= world.GetSnapshot().Positions[0].Y > 14f;
		}
		AssertThat(wentAround).OverrideFailureMessage("the unit walked through the wall").IsTrue();
		AssertThat((world.GetSnapshot().Positions[0] - new Vec2(17.5f, 5.5f)).Length < 1f).IsTrue();
	}

	/// <summary>A 20 x 20 grid with a ridge (elevation 4) on columns 8-11 and a hollow (elevation -1) on columns 0-1.</summary>
	private static NavigationWorld Ridge()
	{
		var nav = new NavigationWorld(20, 20, 1f, 8);
		for (var y = 0; y < 20; y++)
		{
			for (var x = 8; x < 12; x++)
			{
				nav.SetElevation(new CellCoord(x, y), 4f);
			}
			nav.SetElevation(new CellCoord(0, y), -1f);
			nav.SetElevation(new CellCoord(1, y), -1f);
		}
		return nav;
	}

	[TestCase]
	public void AirUnitsKeepTheirAltitudeAndSurfaceUnitsFollowTheGround()
	{
		var world = new SimulationWorld(new SimulationConfig { Navigation = Ridge() });
		var ids = world.CreateUnits(new[] { new Vec2(2.5f, 5.5f), new Vec2(2.5f, 10.5f), new Vec2(2.5f, 15.5f) },
			new[] { SimUnitProfile.Ground, SimUnitProfile.Water, SimUnitProfile.Air(12f) });
		AssertThat(world.GetSnapshot().Heights.ToArray()).IsEqual(new[] { 0f, 0f, 12f });
		world.SubmitCommands(new[]
		{
			SimCommand.Move(ids[0], new Vec2(17.5f, 5.5f)),
			SimCommand.Move(ids[1], new Vec2(0.5f, 10.5f)),
			SimCommand.Move(ids[2], new Vec2(17.5f, 15.5f)),
		});
		var groundOnRidge = false;
		for (var i = 0; i < 400; i++)
		{
			world.Step();
			var snapshot = world.GetSnapshot();
			var ground = snapshot.Positions[0];
			var onRidge = ground.X >= 8f && ground.X < 12f;
			groundOnRidge |= onRidge;
			AssertThat(snapshot.Heights[0]).OverrideFailureMessage($"ground height at x={ground.X}").IsEqual(onRidge ? 4f : 0f);
			AssertThat(snapshot.Heights[2]).OverrideFailureMessage("air altitude").IsEqual(12f);
		}
		AssertThat(groundOnRidge).OverrideFailureMessage("the ground unit never crossed the ridge").IsTrue();
		AssertThat(world.TryGetPosition(ids[2], out var air) && air.X > 17f).OverrideFailureMessage("the aircraft did not arrive").IsTrue();
		AssertThat(world.TryGetHeight(ids[1], out var water)).IsTrue();
		AssertThat(water).OverrideFailureMessage("water unit in the hollow").IsEqual(-1f);
		AssertThat(world.TryGetHeight(ids[2], out var altitude) && altitude == 12f).IsTrue();
		AssertThat(world.TryGetHeight(new EntityId(99, EntityId.FirstGeneration), out _)).IsFalse();
	}

	[TestCase]
	public void UnitsWithoutAProfileAreGroundAndWithoutAGridStayAtZero()
	{
		var world = new SimulationWorld();
		var ids = world.CreateUnits(Grid(3));
		world.SubmitCommands(MoveAll(ids, new Vec2(30f, 30f)));
		for (var i = 0; i < 10; i++)
		{
			world.Step();
		}
		AssertThat(world.GetSnapshot().Heights.ToArray()).IsEqual(new[] { 0f, 0f, 0f });
	}

	[TestCase]
	public void AnInvalidProfileBatchIsRejectedWhole()
	{
		var world = new SimulationWorld();
		AssertThrown(() => world.CreateUnits(Grid(2), new[] { SimUnitProfile.Air(5f) })).IsInstanceOf<ArgumentException>();
		AssertThrown(() => world.CreateUnits(Grid(2), new[] { SimUnitProfile.Ground, SimUnitProfile.Air(float.NaN) }))
			.IsInstanceOf<ArgumentException>();
		AssertThrown(() => world.CreateUnits(Grid(1), new[] { new SimUnitProfile((SimDomain)7) })).IsInstanceOf<ArgumentException>();
		AssertThat(world.UnitCount).IsEqual(0);
		AssertThat(SimUnitProfile.DomainOf("air")).IsEqual(SimDomain.Air);
		AssertThat(SimUnitProfile.DomainOf("water")).IsEqual(SimDomain.Water);
		AssertThat(SimUnitProfile.DomainOf("hover")).IsEqual(SimDomain.Ground);
	}

	[TestCase]
	public void CrowdAgainstAWallStaysOnWalkableGround()
	{
		var nav = new NavigationWorld(20, 20, 1f, 8);
		for (var y = 0; y < 20; y++)
		{
			nav.SetBlocked(new CellCoord(10, y), true);
		}
		var world = new SimulationWorld(new SimulationConfig { Navigation = nav });
		var starts = new Vec2[25];
		for (var i = 0; i < starts.Length; i++)
		{
			starts[i] = new Vec2(5.5f + i % 5 * 0.8f, 3.5f + i / 5 * 0.8f);
		}
		var ids = world.CreateUnits(starts);
		world.SubmitCommands(MoveAll(ids, new Vec2(9.5f, 5.5f)));
		for (var step = 0; step < 400; step++)
		{
			world.Step();
			foreach (var p in world.GetSnapshot().Positions)
			{
				AssertThat(nav.IsWalkable(nav.WorldToCell(p.X, p.Y))).OverrideFailureMessage($"unit in blocked cell at {p}").IsTrue();
			}
		}
	}

	[TestCase]
	public void MoveOrderWithoutAPathIsCounted()
	{
		var nav = new NavigationWorld(20, 20, 1f, 8);
		nav.SetBlocked(new CellCoord(15, 5), true);
		var world = new SimulationWorld(new SimulationConfig { Navigation = nav });
		var ids = world.CreateUnits(new[] { new Vec2(2.5f, 5.5f) });
		world.SubmitCommands(MoveAll(ids, new Vec2(15.5f, 5.5f)));
		world.Step();
		AssertThat(world.UnroutableCommands).IsEqual(1L);
	}

	[TestCase]
	public void StepTimeIsMeasuredPerStage()
	{
		var world = new SimulationWorld();
		var ids = world.CreateUnits(Grid(200));
		world.SubmitCommands(MoveAll(ids, new Vec2(100f, 100f)));
		for (var i = 0; i < 5; i++)
		{
			world.Step();
		}
		AssertThat(world.LastTimings[SimStage.Steering] > 0).IsTrue();
		AssertThat(world.LastTimings.Total >= world.LastTimings[SimStage.Steering]).IsTrue();
		AssertThat(world.TotalTimings.Total >= world.LastTimings.Total).IsTrue();
		AssertThat(world.LastTimings.Milliseconds(SimStage.Movement) >= 0.0).IsTrue();
	}

	[TestCase]
	public void ThousandStepsRunWithoutGrowingMemory()
	{
		var world = new SimulationWorld();
		var ids = world.CreateUnits(Grid(100));
		var flip = false;
		for (var i = 0; i < 200; i++)
		{
			world.SubmitCommands(MoveAll(ids, new Vec2(flip ? 0f : 40f, 20f)));
			flip = !flip;
			world.Step();
		}
		GC.Collect();
		var before = GC.GetTotalMemory(true);
		for (var i = 0; i < 1000; i++)
		{
			if (i % 100 == 0)
			{
				world.SubmitCommands(MoveAll(ids, new Vec2(flip ? 0f : 40f, 20f)));
				flip = !flip;
			}
			world.Step();
		}
		var after = GC.GetTotalMemory(true);
		AssertThat(world.Tick).IsEqual(1200UL);
		AssertThat(after - before < 1_000_000).OverrideFailureMessage($"heap grew by {after - before} bytes").IsTrue();
	}

	// --- Fixed-step accumulator ---

	[TestCase]
	public void TheAccumulatorYieldsWholeFixedSteps()
	{
		var accumulator = new FixedStepAccumulator(30.0, 5);
		AssertThat(accumulator.Advance(0.016)).IsEqual(0);
		AssertThat(accumulator.Advance(0.018)).IsEqual(1);
		var total = 0;
		for (var i = 0; i < 300; i++)
		{
			total += accumulator.Advance(1.0 / 60.0);
		}
		AssertThat(total).IsEqual(150);
		AssertThat(accumulator.TotalDroppedSteps).IsEqual(0L);
	}

	[TestCase]
	public void CatchUpIsCappedAndReported()
	{
		var accumulator = new FixedStepAccumulator(30.0, 5);
		var steps = accumulator.Advance(2.0);
		AssertThat(steps).IsEqual(5);
		AssertThat(accumulator.LastDroppedSteps).IsEqual(55);
		AssertThat(accumulator.TotalDroppedSteps).IsEqual(55L);
		// The excess is dropped, not carried over: the next frame owes nothing.
		AssertThat(accumulator.Advance(0.0)).IsEqual(0);
		AssertThat(accumulator.LastDroppedSteps).IsEqual(0);
	}

	[TestCase]
	public void BadFrameTimesAddNothing()
	{
		var accumulator = new FixedStepAccumulator();
		AssertThat(accumulator.Advance(-1.0)).IsEqual(0);
		AssertThat(accumulator.Advance(double.NaN)).IsEqual(0);
		AssertThat(accumulator.Advance(double.PositiveInfinity)).IsEqual(0);
	}

	[TestCase]
	public void TheWorldOnlySeesTheFixedStep()
	{
		var world = new SimulationWorld(new SimulationConfig { TickRate = 30.0 });
		AssertThat(Math.Abs(world.StepSeconds - 1.0 / 30.0) < 1e-12).IsTrue();
		var accumulator = new FixedStepAccumulator(30.0, 5);
		foreach (var frame in new[] { 0.010, 0.050, 0.007, 0.120 })
		{
			for (var i = accumulator.Advance(frame); i > 0; i--)
			{
				world.Step();
			}
		}
		// 0.187 s of frames at 30 Hz is 5 whole steps (0.1667 s), the rest still accumulated.
		AssertThat(world.Tick).IsEqual(5UL);
	}

	// --- Isolation ---

	private static readonly string[] ForbiddenNamespaces = { "Godot" };

	private static Type Outermost(Type type)
	{
		while (type.DeclaringType != null)
		{
			type = type.DeclaringType;
		}
		return type;
	}

	[TestCase]
	public void TheWorldTypesReferenceNoGodotTypes()
	{
		var types = typeof(SimulationWorld).Assembly.GetTypes()
			.Where(t => t.Namespace == "Cohors.Simulation" && (t.BaseType == null || !IsGodot(t.BaseType)) && t.Name != "GodotInternal" && !t.Name.StartsWith("<", StringComparison.Ordinal)) // Godot-derived hosts and generated glue are allowed
			.ToArray();
		AssertThat(types.Length > 0).IsTrue();
		const BindingFlags all = BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.Static | BindingFlags.DeclaredOnly;
		foreach (var type in types)
		{
			var used = type.GetFields(all).Select(f => f.FieldType)
				.Concat(type.GetProperties(all).Select(p => p.PropertyType))
				.Concat(type.GetMethods(all).SelectMany(m => m.GetParameters().Select(p => p.ParameterType).Append(m.ReturnType)))
				.Concat(type.GetConstructors(all).SelectMany(c => c.GetParameters().Select(p => p.ParameterType)))
				.Concat(type.BaseType == null ? Array.Empty<Type>() : new[] { type.BaseType }); // interfaces have no base type
			foreach (var used1 in used)
			{
				AssertThat(IsGodot(used1)).OverrideFailureMessage($"{type.Name} references {used1}").IsFalse();
			}
		}
	}

	[TestCase]
	public void TheWorldSourcesDoNotUseGodot()
	{
		var directory = System.IO.Path.GetFullPath(System.IO.Path.Combine(ThisFile(), "..", "..", "..", "addons", "cohors", "dotnet", "Simulation", "World"));
		var files = System.IO.Directory.GetFiles(directory, "*.cs");
		AssertThat(files.Length > 0).IsTrue();
		foreach (var file in files)
		{
			var text = string.Join("\n", System.IO.File.ReadAllLines(file).Where(l => !l.TrimStart().StartsWith("//", StringComparison.Ordinal)));
			AssertThat(text.Contains("using Godot")).OverrideFailureMessage($"{file} uses Godot").IsFalse();
			AssertThat(text.Contains("GetTree") || text.Contains("SceneTree")).OverrideFailureMessage($"{file} reaches the SceneTree").IsFalse();
		}
	}

	private static string ThisFile([System.Runtime.CompilerServices.CallerFilePath] string path = "") => path;

	private static bool IsGodot(Type type)
	{
		while (type.HasElementType)
		{
			type = type.GetElementType()!;
		}
		if (type.IsGenericType && type.GetGenericArguments().Any(IsGodot))
		{
			return true;
		}
		return ForbiddenNamespaces.Any(n => type.Namespace == n || (type.Namespace?.StartsWith(n + ".", StringComparison.Ordinal) ?? false));
	}
}
