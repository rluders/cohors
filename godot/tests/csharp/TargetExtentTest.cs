namespace Cohors.Tests;

using System.Collections.Generic;
using GdUnit4;
using Godot;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Movement;
using Cohors.Spatial;
using static GdUnit4.Assertions;

/// <summary>
/// #380: attack range, target acquisition, the leash and the line of fire are measured to the nearest point of a
/// target's extent (a circle, a rectangle, both, or none), and the Node path (<see cref="AttackBridge"/>) and the
/// simulation path (<see cref="AttackSystem"/>) agree.
/// </summary>
[TestSuite]
[RequireGodotRuntime]
public class TargetExtentTest
{
	// #528: keep the C# scripts loaded so the finalizer never tears one down while a test registers it.
	[Before]
	public void KeepCSharpScripts() => CSharpScriptPins.KeepAll();

	private static readonly EntityId Attacker = new(1, 1);
	private static readonly EntityId Building = new(2, 1);

	// A building four cells wide at (10, 0): its west wall is at x = 8.
	private static readonly Vec2 BuildingCenter = new(10f, 0f);
	private static readonly TargetExtent Footprint = TargetExtent.Rectangle(new Vec2(4f, 4f));

	private sealed class Targets : ITargetSource
	{
		public readonly Dictionary<EntityId, TargetState> States = new();
		public bool TryGetTarget(EntityId id, out TargetState state) => States.TryGetValue(id, out state);
	}

	private static TargetState Target(TargetExtent extent, Vec2? ground = null) =>
		new(ground ?? BuildingCenter, 0f, 1, true, true, TargetLayer.Structure, extent);

	private static AttackerState At(float x, float y) => new(new Vec2(x, y), 0f, 0);

	private static AttackFailure Check(float x, float y, TargetExtent extent, float range = 1.5f) =>
		AttackRules.Check(At(x, y), new AttackProfile(range, 1, 0f), Target(extent), 0f);

	[TestCase]
	public void NoExtentMeasuresToThePositionAsBefore()
	{
		AssertThat(TargetExtent.None.IsPoint).IsTrue();
		AssertThat(Check(7.5f, 0f, TargetExtent.None)).IsEqual(AttackFailure.OutOfRange);
		AssertThat(Check(8.5f, 0f, TargetExtent.None)).IsEqual(AttackFailure.None);
		AssertThat(Target(TargetExtent.None).NearestPoint(new Vec2(0f, 3f))).IsEqual(BuildingCenter);
		// Bad sizes count as 0: a point.
		var bad = new TargetExtent(float.NaN, new Vec2(-2f, float.PositiveInfinity));
		AssertThat(bad.IsPoint).IsTrue();
		AssertThat(bad.BoundingRadius).IsEqual(0f);
		AssertThat(Check(7.5f, 0f, bad)).IsEqual(AttackFailure.OutOfRange);
	}

	[TestCase]
	public void RectangleFacesAreInRangeEdgeInclusive()
	{
		AssertThat(Check(7.5f, 0f, Footprint)).IsEqual(AttackFailure.None);
		AssertThat(Check(6.5f, 0f, Footprint)).IsEqual(AttackFailure.None);
		AssertThat(Check(6.49f, 0f, Footprint)).IsEqual(AttackFailure.OutOfRange);
		AssertThat(Check(10f, 3.5f, Footprint)).IsEqual(AttackFailure.None);
		AssertThat(Check(13.5f, -1f, Footprint)).IsEqual(AttackFailure.None);
		AssertThat(Target(Footprint).NearestPoint(new Vec2(7f, 1f))).IsEqual(new Vec2(8f, 1f));
	}

	[TestCase]
	public void RectangleCornersUseTheDiagonal()
	{
		// Corner (8, -2): sqrt(2) ~ 1.414 is in, sqrt(2.44) ~ 1.562 is out.
		AssertThat(Check(7f, -3f, Footprint)).IsEqual(AttackFailure.None);
		AssertThat(Check(7f, -3.2f, Footprint)).IsEqual(AttackFailure.OutOfRange);
		AssertThat(Target(Footprint).NearestPoint(new Vec2(0f, -9f))).IsEqual(new Vec2(8f, -2f));
		AssertThat(Footprint.BoundingRadius).IsEqualApprox(2.828427f, 1e-5f);
	}

	[TestCase]
	public void AnAttackerInsideTheExtentIsAtDistanceZero()
	{
		AssertThat(Check(11f, 1f, Footprint, range: 0f)).IsEqual(AttackFailure.None);
		AssertThat(AttackRules.DistanceSquared(new Vec2(11f, 1f), Target(Footprint))).IsEqual(0f);
		AssertThat(AttackRules.DistanceSquared(new Vec2(10.5f, 0f), Target(TargetExtent.Circle(1f)))).IsEqual(0f);
	}

	[TestCase]
	public void CircleExtentMeasuresToItsRim()
	{
		var circle = TargetExtent.Circle(2f);
		AssertThat(Check(6.5f, 0f, circle)).IsEqual(AttackFailure.None);
		AssertThat(Check(6.49f, 0f, circle)).IsEqual(AttackFailure.OutOfRange);
		// Off-axis: the rim point toward (7, 4) is at distance 5 - 2 = 3 from it.
		AssertThat(AttackRules.DistanceSquared(new Vec2(7f, 4f), Target(circle))).IsEqualApprox(9f, 1e-4f);
		// Exactly 3 away: the boundary is inclusive, with no rounding of a world-space nearest point.
		AssertThat(AttackRules.InRange(new Vec2(7f, 4f), Target(circle), 3f)).IsTrue();
		AssertThat(Check(7f, 4f, circle, range: 3f)).IsEqual(AttackFailure.None);
		AssertThat(AttackRules.InRange(new Vec2(7f, 4f), Target(circle), 2.99f)).IsFalse();
	}

	[TestCase]
	public void RadiusAndRectangleTogetherGrowTheRectangle()
	{
		var rounded = new TargetExtent(1f, new Vec2(2f, 2f));
		AssertThat(Check(5.5f, 0f, rounded)).IsEqual(AttackFailure.None);
		AssertThat(Check(5.49f, 0f, rounded)).IsEqual(AttackFailure.OutOfRange);
		// Corner (8, -2) grown by 1 along the diagonal toward (5, -5): sqrt(18) - 1.
		float d = Mathf.Sqrt(AttackRules.DistanceSquared(new Vec2(5f, -5f), Target(rounded)));
		AssertThat(d).IsEqualApprox(Mathf.Sqrt(18f) - 1f, 1e-4f);
	}

	[TestCase]
	public void AttackSystemHitsABuildingFromBesideItsWall()
	{
		var targets = new Targets();
		targets.States[Building] = Target(Footprint);
		var damage = new DamageSystem();
		damage.Register(Building, 20);
		var attacks = new AttackSystem(damage, targets);
		var model = new AttackModel(new AttackProfile(1.5f, 4, 1f));
		AssertThat(attacks.TryAttack(Attacker, At(7.5f, 0f), model, AttackTarget.ForEntity(Building))).IsEqual(AttackFailure.None);
		damage.TryGetModel(Building, out var health);
		AssertThat(health.CurrentHealth).IsEqual(16);
		targets.States[Building] = Target(TargetExtent.None);
		model.Tick(1f);
		AssertThat(attacks.TryAttack(Attacker, At(7.5f, 0f), model, AttackTarget.ForEntity(Building))).IsEqual(AttackFailure.OutOfRange);
	}

	[TestCase]
	public void ABuildingDoesNotBlockShotsAtItself()
	{
		var walls = new LineOfFireBridge();
		walls.configure(16, 16, Vector2.Zero, 1f);
		// The building at (10, 5.5), four cells wide, is an occluder 3 m tall.
		for (int x = 8; x < 12; x++)
		{
			for (int y = 4; y < 8; y++)
			{
				walls.set_occluder(x, y, 3f);
			}
		}
		walls.commit();
		var center = new Vec2(10f, 5.5f);
		var targets = new Targets();
		targets.States[Building] = Target(Footprint, center);
		var damage = new DamageSystem();
		damage.Register(Building, 20);
		var attacks = new AttackSystem(damage, targets) { Geometry = walls.Snapshot };
		var model = new AttackModel(new AttackProfile(20f, 4, 1f, RequiresLineOfFire: true));
		var from = At(0.5f, 5.5f);
		var segment = AttackRules.LineOfFireSegment(from, Target(Footprint, center));
		AssertThat(segment.EndGround).IsEqual(new Vec2(8f, 5.5f));
		AssertThat(attacks.TryAttack(Attacker, from, model, AttackTarget.ForEntity(Building))).IsEqual(AttackFailure.None);
		// Aimed at the centre, the shot crosses the building's own walls.
		targets.States[Building] = Target(TargetExtent.None, center);
		model.Tick(1f);
		AssertThat(attacks.TryAttack(Attacker, from, model, AttackTarget.ForEntity(Building))).IsEqual(AttackFailure.LineOfFireBlocked);
		walls.Free();
	}

	[TestCase]
	public void NodeAndSimulationPathsAgree()
	{
		var walls = new LineOfFireBridge();
		walls.configure(24, 24, new Vector2(-4f, -12f), 1f);
		walls.set_occluder(5, 12, 2f); // a wall at (1.5, 0.5) in world space, west of the building
		for (int x = 12; x < 16; x++)
		{
			for (int y = 10; y < 14; y++)
			{
				walls.set_occluder(x, y, 3f); // the building itself
			}
		}
		walls.commit();
		var extents = new (float Radius, Vector2 Size)[]
		{
			(0f, Vector2.Zero), (2f, Vector2.Zero), (0f, new Vector2(4f, 4f)), (0.5f, new Vector2(4f, 2f)),
		};
		var node = new AttackBridge();
		foreach (bool lineOfFire in new[] { false, true })
		{
			node.configure(3f, 1, 0f, -1f, -1, lineOfFire);
			var profile = new AttackProfile(3f, 1, 0f, RequiresLineOfFire: lineOfFire);
			foreach (var (radius, size) in extents)
			{
				var extent = new TargetExtent(radius, new Vec2(size.X * 0.5f, size.Y * 0.5f));
				var targets = new Targets();
				targets.States[Building] = Target(extent);
				var damage = new DamageSystem();
				damage.Register(Building, 1_000_000);
				var attacks = new AttackSystem(damage, targets) { Geometry = walls.Snapshot };
				for (float x = 2f; x <= 18f; x += 0.5f)
				{
					for (float y = -6f; y <= 6f; y += 0.5f)
					{
						var simulation = AttackRules.Reason(attacks.TryAttack(Attacker, At(x, y), new AttackModel(profile),
							AttackTarget.ForEntity(Building)));
						var nodePath = node.check(new Vector2(x, y), 0f, 0, new Vector2(BuildingCenter.X, BuildingCenter.Y), 0f, 1, true,
							true, TargetLayer.Structure.Id, walls, radius, size);
						AssertThat(nodePath).OverrideFailureMessage($"({x}, {y}) r={radius} size={size} lof={lineOfFire}").IsEqual(simulation);
						AssertThat(node.in_range(new Vector2(x, y), new Vector2(BuildingCenter.X, BuildingCenter.Y), radius, size))
							.IsEqual(AttackRules.InRange(new Vec2(x, y), targets.States[Building], 3f));
					}
				}
			}
		}
		walls.Free();
	}

	// ---- target acquisition ----

	private sealed class World
	{
		public readonly SpatialHash Index = new(4f);
		public readonly AreaTargetTable Targets = new();
		public readonly TargetAcquisition Acquisition;

		public World()
		{
			Acquisition = new TargetAcquisition(Index, Targets, TeamVisibility.All) { ScanIntervalTicks = 1 };
		}

		public void Add(EntityId id, Vec2 at, int team, TargetExtent extent = default)
		{
			Targets.Set(id, new TargetState(at, 0f, team, true, true, TargetLayer.Ground, extent));
			Index.Set(id.ToGodot(), at.X, at.Y);
		}
	}

	[TestCase]
	public void TheScanAgreesWithTheRangeRuleAtTheQueryEdge()
	{
		// The padded query radius (0.6 + 0.7) must not round below the centre distance (about 1.3000000).
		var world = new World();
		world.Add(Attacker, Vec2.Zero, 0);
		var target = new EntityId(3, 1);
		world.Add(target, new Vec2(1.3f, 0.0003f), 1, TargetExtent.Circle(0.7f));
		world.Acquisition.MaxTargetExtent = 0.7f;
		var weapon = new AttackProfile(0.6f, 1, 0f);
		world.Targets.TryGetTarget(target, out var state);
		bool inRange = AttackRules.InRange(Vec2.Zero, state, 0.6f);
		AssertThat(inRange).IsTrue();
		AssertThat(world.Acquisition.Acquire(Attacker, At(0f, 0f), weapon, 0.6f)).IsEqual(target);
	}

	[TestCase]
	public void AScanFindsABuildingWhoseEdgeIsInReach()
	{
		var world = new World();
		world.Add(Attacker, new Vec2(7.5f, 0f), 0);
		world.Add(Building, BuildingCenter, 1, Footprint);
		var melee = new AttackProfile(1.5f, 1, 0f);
		// Without padding the index answers by centre (2.5 away) and misses it.
		AssertThat(world.Acquisition.Acquire(Attacker, At(7.5f, 0f), melee, 1.5f)).IsEqual(EntityId.Invalid);
		world.Acquisition.MaxTargetExtent = Footprint.BoundingRadius;
		AssertThat(world.Acquisition.Acquire(Attacker, At(7.5f, 0f), melee, 1.5f)).IsEqual(Building);
		var unit = new UnitStanceState(Attacker, UnitStance.Hold);
		var decision = world.Acquisition.Update(unit, At(7.5f, 0f), melee, 0);
		AssertThat(decision.Target).IsEqual(Building);
		AssertThat(decision.Action).IsEqual(StanceAction.Attack);
	}

	[TestCase]
	public void AChaseMovesToTheNearestPointAndTheLeashReachesTheEdge()
	{
		var world = new World();
		world.Add(Attacker, Vec2.Zero, 0);
		world.Add(Building, BuildingCenter, 1, Footprint);
		world.Acquisition.MaxTargetExtent = Footprint.BoundingRadius;
		var melee = new AttackProfile(1.5f, 1, 0f);
		// Aggressive: scan 8, reach 7 + 1.5 from the anchor. The wall at x = 8 is in both; the centre (10) is in neither.
		var unit = new UnitStanceState(Attacker) { AcquisitionRadius = 8f, Leash = 7f };
		var decision = world.Acquisition.Update(unit, At(0f, 0f), melee, 0);
		AssertThat(decision.Target).IsEqual(Building);
		AssertThat(decision.Action).IsEqual(StanceAction.Chase);
		AssertThat(decision.MoveTo).IsEqual(new Vec2(8f, 0f));
		// The leash is measured to the edge as well: a reach of 7.9 from the anchor (0, 0) falls short of the wall.
		unit.Leash = 6.4f;
		decision = world.Acquisition.Update(unit, At(1f, 0f), melee, 1);
		AssertThat(decision.Target).IsEqual(EntityId.Invalid);
		unit.Leash = 7f;
		decision = world.Acquisition.Update(unit, At(6.5f, 0f), melee, 2);
		AssertThat(decision.Target).IsEqual(Building);
		AssertThat(decision.Action).IsEqual(StanceAction.Attack);
	}

	[TestCase]
	public void TheAcquisitionBridgeTakesExtentsAfterTheTable()
	{
		var bridge = new TargetAcquisitionBridge();
		bridge.reveal_all();
		bridge.scan_interval = 1;
		var settings = new Godot.Collections.Dictionary { ["stance"] = (int)UnitStance.Hold, ["range"] = 1.5f };
		AssertThat(bridge.set_unit(Attacker.ToGodot(), settings)).IsTrue();
		long[] ids = { Attacker.ToGodot(), Building.ToGodot() };
		Vector2[] ground = { new(7.5f, 0f), new(10f, 0f) };
		int[] teams = { 0, 1 };
		int[] layers = { 0, 3 };
		bridge.set_targets(ids, ground, teams, layers);
		var decisions = bridge.step(0);
		AssertThat(((long[])decisions["targets"])[0]).IsEqual(EntityId.Invalid.ToGodot());
		bridge.set_targets(ids, ground, teams, layers);
		bridge.set_target_extents(new[] { 0f, 0f }, new[] { Vector2.Zero, new Vector2(4f, 4f) });
		decisions = bridge.step(1);
		AssertThat(((long[])decisions["targets"])[0]).IsEqual(Building.ToGodot());
		AssertThat(((int[])decisions["actions"])[0]).IsEqual((int)StanceAction.Attack);
	}
}
