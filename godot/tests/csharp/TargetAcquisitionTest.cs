namespace Cohors.Tests;

using System.Collections.Generic;
using GdUnit4;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Movement;
using Cohors.Navigation.Grid;
using Cohors.Spatial;
using Cohors.Vision;
using static GdUnit4.Assertions;

/// <summary>
/// #339: target acquisition and unit stances. Nearest priority with EntityId ties, the team, liveness, layer and
/// visibility filters (no acquisition through fog or walls), a pluggable priority, capped spatial queries, the
/// retarget rule (keep a valid target, scan on scan ticks only), the four stances, and determinism.
/// </summary>
[TestSuite]
[RequireGodotRuntime]
public class TargetAcquisitionTest
{
	private const int Blue = 0;
	private const int Red = 1;
	private static readonly EntityId Unit = new(1, 1);
	private static readonly AttackProfile Rifle = new(5f, 10, 1f);

	private sealed class World
	{
		public readonly SpatialHash Index = new(4f);
		public readonly AreaTargetTable Targets = new();
		public readonly TargetAcquisition Acquisition;

		public World(ITeamVisibility? visibility = null, ITargetPriority? priority = null)
		{
			Acquisition = new TargetAcquisition(Index, Targets, visibility ?? TeamVisibility.All, priority);
			Acquisition.ScanIntervalTicks = 1;
		}

		public EntityId Add(uint index, float x, float y, int team = Red, bool alive = true, TargetLayer layer = default)
		{
			var id = new EntityId(index, 1);
			Targets.Set(id, new TargetState(new Vec2(x, y), 0f, team, alive, true, layer));
			Index.Set(id.ToGodot(), x, y);
			return id;
		}

		public void Move(EntityId id, float x, float y)
		{
			Targets.TryGetTarget(id, out var state);
			Targets.Set(id, state with { Ground = new Vec2(x, y) });
			Index.Set(id.ToGodot(), x, y);
		}

		public void Kill(EntityId id)
		{
			Targets.TryGetTarget(id, out var state);
			Targets.Set(id, state with { Alive = false });
		}

		public AttackerState Attacker(EntityId id)
		{
			Targets.TryGetTarget(id, out var state);
			return new AttackerState(state.Ground, 0f, state.Team);
		}

		public EntityId Acquire(float radius, AttackProfile? profile = null) =>
			Acquisition.Acquire(Unit, Attacker(Unit), profile ?? Rifle, radius);
	}

	/// <summary>Prefers the farthest target (a stand-in for "highest threat" and similar game rules).</summary>
	private sealed class FarthestPriority : ITargetPriority
	{
		public int Compare(in TargetCandidate a, in TargetCandidate b)
		{
			int byDistance = b.DistanceSquared.CompareTo(a.DistanceSquared);
			return byDistance != 0 ? byDistance : a.Id.Packed.CompareTo(b.Id.Packed);
		}
	}

	[TestCase]
	public void AcquiresTheNearestEnemyWithTiesByEntityId()
	{
		var world = new World();
		world.Add(1, 0f, 0f, Blue);
		world.Add(9, 3f, 0f);
		var low = world.Add(5, 0f, 3f);
		world.Add(2, 4f, 0f);
		AssertThat(world.Acquire(10f)).IsEqual(low);
		// Out of the radius (the edge is inside) means nothing.
		var none = new World();
		none.Add(1, 0f, 0f, Blue);
		var edge = none.Add(2, 6f, 0f);
		AssertThat(none.Acquire(5.9f)).IsEqual(EntityId.Invalid);
		AssertThat(none.Acquire(6f)).IsEqual(edge);
	}

	[TestCase]
	public void SkipsFriendlyDeadAndUnknownEntities()
	{
		var world = new World();
		world.Add(1, 0f, 0f, Blue);
		world.Add(2, 1f, 0f, Blue);
		var dead = world.Add(3, 1.5f, 0f);
		world.Kill(dead);
		world.Index.Set(new EntityId(4, 1).ToGodot(), 2f, 0f); // indexed but unknown to the source
		var enemy = world.Add(5, 4f, 0f);
		AssertThat(world.Acquire(10f)).IsEqual(enemy);
	}

	[TestCase]
	public void TheWeaponsTargetLayersFilterCandidates()
	{
		var world = new World();
		world.Add(1, 0f, 0f, Blue);
		var plane = world.Add(2, 1f, 0f, layer: TargetLayer.Air);
		var tank = world.Add(3, 3f, 0f, layer: TargetLayer.Ground);
		var rifle = Rifle with { TargetLayers = TargetLayerMask.Ground | TargetLayerMask.Water };
		var flak = Rifle with { TargetLayers = TargetLayerMask.Air };
		AssertThat(world.Acquire(10f, rifle)).IsEqual(tank);
		AssertThat(world.Acquire(10f, flak)).IsEqual(plane);
		AssertThat(world.Acquire(10f, Rifle with { TargetLayers = TargetLayerMask.Structure })).IsEqual(EntityId.Invalid);
	}

	[TestCase]
	public void NoAcquisitionThroughFogOrWalls()
	{
		// 16 x 16 cells of 1 unit. Blue sees 4 units around itself; a wall at x = 2 hides what is behind it.
		var grid = new NavigationWorld(16, 16, 1f, 16);
		var vision = new GridVisionBackend();
		vision.Configure(grid, 2);
		var world = new World(new VisionBackendVisibility(vision));
		world.Add(1, 0.5f, 8.5f, Blue);
		var behindWall = world.Add(2, 3.5f, 8.5f);
		var inFog = world.Add(3, 0.5f, 14.5f);
		for (int y = 6; y <= 10; y++)
		{
			grid.SetBlocked(new CellCoord(2, y), true);
		}
		vision.SyncBlockers(grid);
		vision.UpdateViewers(new[] { new VisionViewer(Unit, Blue, 0.5f, 8.5f, 4f) });
		vision.UpdateTargets(new[] { new VisionTarget(behindWall, 3.5f, 8.5f), new VisionTarget(inFog, 0.5f, 14.5f) });
		vision.Compute(1);
		AssertThat(world.Acquire(10f)).IsEqual(EntityId.Invalid);
		// The wall falls: the enemy behind it is visible and acquired; the one in the fog still is not.
		for (int y = 6; y <= 10; y++)
		{
			grid.SetBlocked(new CellCoord(2, y), false);
		}
		vision.SyncBlockers(grid);
		vision.Compute(2);
		AssertThat(world.Acquire(10f)).IsEqual(behindWall);
		world.Kill(behindWall);
		AssertThat(world.Acquire(10f)).IsEqual(EntityId.Invalid);
		// Without a vision source nothing is visible at all.
		var blind = new World(TeamVisibility.None);
		blind.Add(1, 0f, 0f, Blue);
		blind.Add(2, 1f, 0f);
		AssertThat(blind.Acquire(10f)).IsEqual(EntityId.Invalid);
	}

	[TestCase]
	public void ThePriorityIsPluggable()
	{
		var world = new World(priority: new FarthestPriority());
		world.Add(1, 0f, 0f, Blue);
		world.Add(2, 1f, 0f);
		var far = world.Add(3, 4f, 0f);
		AssertThat(world.Acquire(10f)).IsEqual(far);
	}

	[TestCase]
	public void ACappedSpatialQueryDoesNotHideEnemies()
	{
		var world = new World();
		world.Index.MaxResults = 2;
		world.Add(1, 0f, 0f, Blue);
		for (uint i = 0; i < 6; i++)
		{
			world.Add(10 + i, 0.5f + i * 0.1f, 0f, Blue);
		}
		var enemy = world.Add(30, 4f, 0f);
		AssertThat(world.Acquire(10f)).IsEqual(enemy);
		AssertThat(world.Index.MaxResults).IsEqual(2);
	}

	[TestCase]
	public void KeepsAValidTargetAndScansOnlyOnScanTicks()
	{
		var world = new World();
		world.Acquisition.ScanIntervalTicks = 5;
		world.Add(1, 0f, 0f, Blue);
		var first = world.Add(2, 4f, 0f);
		var unit = new UnitStanceState(Unit, UnitStance.Hold);
		// Unit index 1: its scan ticks are 4, 9, 14, ...
		for (ulong tick = 0; tick < 4; tick++)
		{
			AssertThat(world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, tick).Action).IsEqual(StanceAction.Idle);
		}
		AssertThat(world.Acquisition.ScanCount).IsEqual(0);
		var decision = world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, 4);
		AssertThat(decision.Target).IsEqual(first);
		AssertThat(decision.Action).IsEqual(StanceAction.Attack);
		// A nearer enemy arrives: the unit keeps its valid target and does not scan again.
		world.Add(3, 1f, 0f);
		for (ulong tick = 5; tick < 20; tick++)
		{
			AssertThat(world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, tick).Target).IsEqual(first);
		}
		AssertThat(world.Acquisition.ScanCount).IsEqual(1);
		// The target dies: dropped at once, the next scan tick (24) picks the other one.
		world.Kill(first);
		for (ulong tick = 20; tick < 24; tick++)
		{
			AssertThat(world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, tick).Target).IsEqual(EntityId.Invalid);
		}
		AssertThat(world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, 24).Target).IsEqual(new EntityId(3, 1));
	}

	[TestCase]
	public void AggressiveChasesWithinTheLeashThenReturns()
	{
		var world = new World();
		world.Add(1, 0f, 0f, Blue);
		var enemy = world.Add(2, 9f, 0f);
		var unit = new UnitStanceState(Unit, UnitStance.Aggressive) { AcquisitionRadius = 10f, Leash = 6f };
		var decision = world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, 0);
		AssertThat(decision.Target).IsEqual(enemy);
		AssertThat(decision.Action).IsEqual(StanceAction.Chase);
		AssertThat(decision.MoveTo).IsEqual(new Vec2(9f, 0f));
		AssertThat(unit.Anchor).IsEqual(new Vec2(0f, 0f));
		// In weapon range: attack.
		world.Move(Unit, 4f, 0f);
		AssertThat(world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, 1).Action).IsEqual(StanceAction.Attack);
		// The enemy runs past leash + range (11) from the anchor: dropped, and the unit walks home.
		world.Move(enemy, 11.5f, 0f);
		decision = world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, 2);
		AssertThat(decision.Target).IsEqual(EntityId.Invalid);
		AssertThat(decision.Action).IsEqual(StanceAction.Return);
		AssertThat(decision.MoveTo).IsEqual(new Vec2(0f, 0f));
		world.Move(Unit, 0.2f, 0f);
		AssertThat(world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, 3).Action).IsEqual(StanceAction.Idle);
	}

	[TestCase]
	public void DefensiveReturnsFireWithAShortChase()
	{
		var world = new World();
		world.Add(1, 0f, 0f, Blue);
		var sniper = world.Add(2, 7f, 0f);
		var unit = new UnitStanceState(Unit, UnitStance.Defensive) { AcquisitionRadius = 20f, Leash = 20f, DefensiveLeash = 3f };
		// It scans its weapon range only, so the sniper at 7 is not acquired...
		AssertThat(world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, 0).Target).IsEqual(EntityId.Invalid);
		// ...until the sniper hits it: it returns fire and chases (7 <= defensive leash 3 + range 5).
		unit.NotifyAttacked(sniper);
		var decision = world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, 1);
		AssertThat(decision.Target).IsEqual(sniper);
		AssertThat(decision.Action).IsEqual(StanceAction.Chase);
		// An attacker beyond the short leash is ignored.
		var far = new World();
		far.Add(1, 0f, 0f, Blue);
		var artillery = far.Add(2, 9f, 0f);
		var other = new UnitStanceState(Unit, UnitStance.Defensive) { DefensiveLeash = 3f };
		other.NotifyAttacked(artillery);
		AssertThat(far.Acquisition.Update(other, far.Attacker(Unit), Rifle, 0).Target).IsEqual(EntityId.Invalid);
	}

	[TestCase]
	public void HoldFiresOnlyInRangeAndNeverMoves()
	{
		var world = new World();
		world.Add(1, 0f, 0f, Blue);
		var enemy = world.Add(2, 4f, 0f);
		var unit = new UnitStanceState(Unit, UnitStance.Hold) { AcquisitionRadius = 20f, Leash = 20f };
		var decision = world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, 0);
		AssertThat(decision.Action).IsEqual(StanceAction.Attack);
		world.Move(enemy, 6f, 0f);
		decision = world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, 1);
		AssertThat(decision.Target).IsEqual(EntityId.Invalid);
		AssertThat(decision.Action).IsEqual(StanceAction.Idle);
		unit.NotifyAttacked(enemy); // out of range: no chase
		for (ulong tick = 2; tick < 10; tick++)
		{
			AssertThat(world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, tick).Action).IsEqual(StanceAction.Idle);
		}
	}

	[TestCase]
	public void PassiveNeverAcquires()
	{
		var world = new World();
		world.Add(1, 0f, 0f, Blue);
		var enemy = world.Add(2, 1f, 0f);
		var unit = new UnitStanceState(Unit, UnitStance.Passive);
		unit.NotifyAttacked(enemy);
		var decision = world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, 0);
		AssertThat(decision.Target).IsEqual(EntityId.Invalid);
		AssertThat(decision.Action).IsEqual(StanceAction.Idle);
		AssertThat(world.Acquisition.ScanCount).IsEqual(0);
		// Switching to aggressive acquires on the next scan tick.
		unit.Stance = UnitStance.Aggressive;
		AssertThat(world.Acquisition.Update(unit, world.Attacker(Unit), Rifle, 1).Target).IsEqual(enemy);
	}

	[TestCase]
	public void TheSameWorldPicksTheSameTargetsWhateverTheInsertionOrder()
	{
		var forward = Run(reverse: false);
		var backward = Run(reverse: true);
		AssertThat(backward.Count).IsEqual(forward.Count);
		for (int i = 0; i < forward.Count; i++)
		{
			AssertThat(backward[i]).IsEqual(forward[i]);
		}
	}

	// Four blue units against a ring of red units at equal distances; every unit dies in turn.
	private static List<StanceDecision> Run(bool reverse)
	{
		var world = new World();
		world.Acquisition.ScanIntervalTicks = 3;
		var blue = new List<EntityId>();
		var spawns = new List<(uint, float, float, int)>();
		for (uint i = 0; i < 4; i++)
		{
			spawns.Add((1 + i, i * 0.5f, 0f, Blue));
		}
		for (uint i = 0; i < 12; i++)
		{
			float angle = i * System.MathF.PI / 6f;
			spawns.Add((100 + i, 4f * System.MathF.Cos(angle), 4f * System.MathF.Sin(angle), Red));
		}
		if (reverse)
		{
			spawns.Reverse();
		}
		foreach (var (index, x, y, team) in spawns)
		{
			var id = world.Add(index, x, y, team);
			if (team == Blue)
			{
				blue.Add(id);
			}
		}
		blue.Sort((a, b) => a.Packed.CompareTo(b.Packed));
		var states = new List<UnitStanceState>();
		foreach (var id in blue)
		{
			states.Add(new UnitStanceState(id, UnitStance.Aggressive) { AcquisitionRadius = 6f, Leash = 2f });
		}
		var decisions = new List<StanceDecision>();
		for (ulong tick = 0; tick < 40; tick++)
		{
			foreach (var state in states)
			{
				var decision = world.Acquisition.Update(state, world.Attacker(state.Unit), Rifle, tick);
				decisions.Add(decision);
				if (decision.Action == StanceAction.Attack && tick % 4 == 0)
				{
					world.Kill(decision.Target);
				}
			}
		}
		return decisions;
	}
}
