namespace RTSFramework.Tests;

using System.Collections.Generic;
using GdUnit4;
using RTSFramework.Combat;
using RTSFramework.Core;
using RTSFramework.Gameplay;
using RTSFramework.Movement;
using static GdUnit4.Assertions;
using NumVector3 = System.Numerics.Vector3;

/// <summary>
/// #341: area damage. Radius edge, falloff (linear and curve), the friendly-fire filter, target layers, the
/// target cap, determinism (EntityId order whatever the broad phase reports), one resolver call per target,
/// projectile blasts on impact and the ability effect. #353: heights (an air burst reaches aircraft, a ground blast
/// does not, a projectile blast at altitude).
/// </summary>
[TestSuite]
[RequireGodotRuntime]
public class AreaDamageTest
{
	private const int Blue = 0;
	private const int Red = 1;
	private static readonly EntityId Attacker = new(1, 1);

	/// <summary>Records every request and passes the amount through, so each resolution shows once.</summary>
	private sealed class RecordingResolver : IDamageResolver
	{
		public readonly List<DamageRequest> Calls = new();

		public int Resolve(in DamageRequest request)
		{
			Calls.Add(request);
			return request.Amount;
		}
	}

	/// <summary>A broad phase that reports every target, reversed and twice, like a coarse spatial hash could.</summary>
	private sealed class SloppySource : IAreaTargetSource
	{
		public readonly AreaTargetTable Table = new();
		public readonly List<EntityId> Order = new();

		public void Add(EntityId id, TargetState state)
		{
			Table.Set(id, state);
			Order.Add(id);
		}

		public bool TryGetTarget(EntityId id, out TargetState state) => Table.TryGetTarget(id, out state);

		public void CollectInCircle(Vec2 center, float radius, List<EntityId> found)
		{
			for (int i = Order.Count - 1; i >= 0; i--)
			{
				found.Add(Order[i]);
			}
			found.AddRange(Order);
		}
	}

	private sealed class World
	{
		public readonly SloppySource Targets = new();
		public readonly DamageSystem Damage = new();
		public readonly RecordingResolver Resolver = new();
		public readonly AreaDamage Area;

		public World()
		{
			Damage.Resolver = Resolver;
			Area = new AreaDamage(Targets, Damage);
		}

		public EntityId Unit(uint index, float x, float y, int team = Red, int health = 1000, TargetLayer layer = default,
			float height = 0f)
		{
			var id = new EntityId(index, 1);
			Targets.Add(id, new TargetState(new Vec2(x, y), height, team, true, true, layer));
			Damage.Register(id, health);
			return id;
		}

		public int Health(EntityId id) => Damage.TryGetModel(id, out var model) ? model.CurrentHealth : -1;
	}

	private static AreaDamageRequest Blast(int damage, AreaEffect area, float x = 0f, float y = 0f, int team = Blue,
		float height = 0f) =>
		new(Attacker, team, new Vec2(x, y), damage, DamageTypeId.Untyped, area, height);

	[TestCase]
	public void GroundBlastDoesNotReachAnAircraftAboveIt()
	{
		var w = new World();
		var tank = w.Unit(2, 1f, 0f);
		var aircraft = w.Unit(3, 0f, 0f, layer: TargetLayer.Air, height: 8f);
		var result = w.Area.Apply(Blast(10, new AreaEffect(5f)));
		AssertThat(result.Hits).IsEqual(1);
		AssertThat(w.Health(tank)).IsEqual(990);
		AssertThat(w.Health(aircraft)).IsEqual(1000);
	}

	[TestCase]
	public void AirBurstHitsAircraftAndNotTheGroundBelow()
	{
		var w = new World();
		var tank = w.Unit(2, 0f, 0f);
		var aircraft = w.Unit(3, 0f, 0f, layer: TargetLayer.Air, height: 8f);
		var wingman = w.Unit(4, 3f, 0f, layer: TargetLayer.Air, height: 12f); // 5 away in 3D: × 0.5
		w.Area.Apply(Blast(100, new AreaEffect(10f, AreaFalloff.Linear), height: 8f));
		AssertThat(w.Health(aircraft)).IsEqual(900);
		AssertThat(w.Health(wingman)).IsEqual(950);
		AssertThat(w.Health(tank)).IsEqual(980); // 8 below the burst: × 0.2
		AssertThat(w.Resolver.Calls.Count).IsEqual(3);

		var tight = new World();
		var below = tight.Unit(2, 0f, 0f);
		var above = tight.Unit(3, 0f, 0f, layer: TargetLayer.Air, height: 8f);
		AssertThat(tight.Area.Apply(Blast(10, new AreaEffect(3f), height: 8f)).Hits).IsEqual(1);
		AssertThat(tight.Health(above)).IsEqual(990);
		AssertThat(tight.Health(below)).IsEqual(1000);
		AssertThat(tight.Area.Apply(Blast(10, new AreaEffect(3f), height: float.NaN)).Hits).IsEqual(0);
	}

	[TestCase]
	public void RadiusEdgeIsInsideAndJustBeyondIsNot()
	{
		var w = new World();
		var edge = w.Unit(2, 5f, 0f);
		var beyond = w.Unit(3, 0f, 5.01f);
		var diagonal = w.Unit(4, 3f, 4f); // distance exactly 5
		var result = w.Area.Apply(Blast(10, new AreaEffect(5f)));
		AssertThat(result).IsEqual(new AreaDamageResult(2, 20));
		AssertThat(w.Health(edge)).IsEqual(990);
		AssertThat(w.Health(diagonal)).IsEqual(990);
		AssertThat(w.Health(beyond)).IsEqual(1000);
	}

	[TestCase]
	public void LinearFalloffScalesByDistanceAndTheEdgeTakesNothing()
	{
		var w = new World();
		var centre = w.Unit(2, 0f, 0f);
		var quarter = w.Unit(3, 2.5f, 0f);
		var half = w.Unit(4, 0f, -5f);
		var edge = w.Unit(5, 10f, 0f);
		var odd = w.Unit(6, 3f, 0f); // 100 × 0.7 = 70
		var result = w.Area.Apply(Blast(100, new AreaEffect(10f, AreaFalloff.Linear)));
		AssertThat(w.Health(centre)).IsEqual(900);
		AssertThat(w.Health(quarter)).IsEqual(925);
		AssertThat(w.Health(half)).IsEqual(950);
		AssertThat(w.Health(edge)).IsEqual(1000); // rounds to 0: not a hit, the resolver never sees it
		AssertThat(result.Hits).IsEqual(4);
		AssertThat(w.Resolver.Calls.Count).IsEqual(4);

		AssertThat(w.Health(odd)).IsEqual(930);

		// 5 × (1 - 0.3) is exactly 3.5 (decimal product, not 3.4999998) and rounds half up to 4.
		var small = new World();
		var target = small.Unit(6, 3f, 0f);
		small.Area.Apply(Blast(5, new AreaEffect(10f, AreaFalloff.Linear)));
		AssertThat(small.Health(target)).IsEqual(996);
	}

	[TestCase]
	public void CurveFalloffInterpolatesItsSamples()
	{
		var curve = new AreaFalloffCurve(new[] { 1f, 0.5f, 0.25f });
		AssertThat(curve.Evaluate(0f)).IsEqual(1f);
		AssertThat(curve.Evaluate(0.25f)).IsEqual(0.75f);
		AssertThat(curve.Evaluate(0.5f)).IsEqual(0.5f);
		AssertThat(curve.Evaluate(0.75f)).IsEqual(0.375f);
		AssertThat(curve.Evaluate(1f)).IsEqual(0.25f);
		AssertThat(curve.Evaluate(2f)).IsEqual(0.25f);

		var w = new World();
		var a = w.Unit(2, 0f, 0f);
		var b = w.Unit(3, 2f, 0f);
		var c = w.Unit(4, 8f, 0f);
		w.Area.Apply(Blast(80, new AreaEffect(8f, AreaFalloff.Curve, curve)));
		AssertThat(w.Health(a)).IsEqual(920); // × 1
		AssertThat(w.Health(b)).IsEqual(940); // × 0.75
		AssertThat(w.Health(c)).IsEqual(980); // × 0.25 at the edge
	}

	[TestCase]
	public void CurveFalloffWithoutACurveThrowsAndBadSamplesAreRejected()
	{
		var w = new World();
		w.Unit(2, 0f, 0f);
		AssertThrown(() => w.Area.Apply(Blast(10, new AreaEffect(5f, AreaFalloff.Curve))))
			.IsInstanceOf<System.InvalidOperationException>();
		AssertThrown(() => new AreaFalloffCurve(new float[0])).IsInstanceOf<System.ArgumentException>();
		AssertThrown(() => new AreaFalloffCurve(new[] { 1f, -0.5f })).IsInstanceOf<System.ArgumentOutOfRangeException>();
		AssertThrown(() => new AreaFalloffCurve(new[] { float.NaN })).IsInstanceOf<System.ArgumentOutOfRangeException>();
	}

	[TestCase]
	public void EnemiesOnlySparesTheAttackersTeamAndAllHitsEveryone()
	{
		var w = new World();
		var self = new EntityId(1, 1);
		w.Targets.Add(self, new TargetState(new Vec2(0f, 0f), 0f, Blue, true));
		w.Damage.Register(self, 1000);
		var friend = w.Unit(2, 1f, 0f, Blue);
		var enemy = w.Unit(3, -1f, 0f, Red);

		AssertThat(w.Area.Apply(Blast(10, new AreaEffect(5f))).Hits).IsEqual(1);
		AssertThat(w.Health(self)).IsEqual(1000);
		AssertThat(w.Health(friend)).IsEqual(1000);
		AssertThat(w.Health(enemy)).IsEqual(990);

		AssertThat(w.Area.Apply(Blast(10, new AreaEffect(5f, Teams: AreaTeamFilter.All))).Hits).IsEqual(3);
		AssertThat(w.Health(self)).IsEqual(990);
		AssertThat(w.Health(friend)).IsEqual(990);
		AssertThat(w.Health(enemy)).IsEqual(980);
	}

	[TestCase]
	public void TargetLayersFilterTheArea()
	{
		var w = new World();
		var ground = w.Unit(2, 0f, 0f);
		var air = w.Unit(3, 1f, 0f, layer: TargetLayer.Air);
		var structure = w.Unit(4, 2f, 0f, layer: TargetLayer.Structure);
		w.Area.Apply(Blast(10, new AreaEffect(5f, TargetLayers: TargetLayerMask.Ground | TargetLayerMask.Structure)));
		AssertThat(w.Health(ground)).IsEqual(990);
		AssertThat(w.Health(air)).IsEqual(1000);
		AssertThat(w.Health(structure)).IsEqual(990);
	}

	[TestCase]
	public void CapKeepsTheNearestTargetsAndTiesGoToTheLowerId()
	{
		var w = new World();
		var far = w.Unit(2, 4f, 0f);
		var tiedHigh = w.Unit(5, 0f, 2f);
		var near = w.Unit(7, 1f, 0f);
		var tiedLow = w.Unit(3, -2f, 0f);
		var result = w.Area.Apply(Blast(10, new AreaEffect(5f, MaxTargets: 2)));
		AssertThat(result.Hits).IsEqual(2);
		AssertThat(w.Health(near)).IsEqual(990);
		AssertThat(w.Health(tiedLow)).IsEqual(990);
		AssertThat(w.Health(tiedHigh)).IsEqual(1000);
		AssertThat(w.Health(far)).IsEqual(1000);
		// Applied in EntityId order, not distance order.
		AssertThat(w.Area.HitEvents[0].Target).IsEqual(tiedLow);
		AssertThat(w.Area.HitEvents[1].Target).IsEqual(near);
	}

	[TestCase]
	public void TargetsAreDamagedOnceEachInEntityIdOrderWhateverTheSourceOrder()
	{
		List<AreaDamageHit> Run(bool reversed)
		{
			var w = new World();
			uint[] ids = reversed ? new uint[] { 9, 6, 4, 2 } : new uint[] { 2, 4, 6, 9 };
			foreach (var i in ids)
			{
				w.Unit(i, i * 0.5f, 0f);
			}
			w.Area.Apply(Blast(20, new AreaEffect(6f, AreaFalloff.Linear)));
			AssertThat(w.Resolver.Calls.Count).IsEqual(4); // duplicates from the broad phase hit once
			var order = new List<EntityId>();
			foreach (var e in w.Damage.AppliedEvents)
			{
				order.Add(e.Target);
			}
			AssertThat(order).IsEqual(new List<EntityId> { new(2, 1), new(4, 1), new(6, 1), new(9, 1) });
			return new List<AreaDamageHit>(w.Area.HitEvents);
		}

		var first = Run(false);
		var second = Run(true);
		AssertThat(second).IsEqual(first);
		AssertThat(first[0]).IsEqual(new AreaDamageHit(Attacker, new EntityId(2, 1), 1f, 17, 17)); // 20 × (1 - 1/6) = 16.67 → 17
	}

	[TestCase]
	public void EveryTargetGoesThroughTheResolverOnceAsAnAreaRequest()
	{
		var w = new World();
		var a = w.Unit(2, 0f, 0f);
		var b = w.Unit(3, 1f, 0f);
		var type = new DamageTypeId(4);
		w.Area.Apply(new AreaDamageRequest(Attacker, Blue, Vec2.Zero, 12, type, new AreaEffect(3f)));
		AssertThat(w.Resolver.Calls).IsEqual(new List<DamageRequest>
		{
			new(Attacker, a, 12, type, DamageSourceKind.Area),
			new(Attacker, b, 12, type, DamageSourceKind.Area),
		});
		foreach (var e in w.Damage.AppliedEvents)
		{
			AssertThat(e.DamageType).IsEqual(type);
			AssertThat(e.Kind).IsEqual(DamageSourceKind.Area);
		}
		AssertThat(w.Damage.AppliedEvents.Count).IsEqual(2);
		// The resolver's result is what the model subtracts.
		var halved = new DamageSystem { Resolver = new DamageTypeMatrixResolver(Half(), new FixedArmor()) };
		var targets = new AreaTargetTable();
		targets.Set(a, new TargetState(Vec2.Zero, 0f, Red, true));
		halved.Register(a, 100);
		var result = new AreaDamage(targets, halved).Apply(new AreaDamageRequest(Attacker, Blue, Vec2.Zero, 9, type, new AreaEffect(1f)));
		AssertThat(result).IsEqual(new AreaDamageResult(1, 5)); // 9 × 0.5 = 4.5 → 5, rounded once
	}

	private sealed class FixedArmor : IArmorClassSource
	{
		public ArmorClassId ArmorClassOf(EntityId entity) => new(1);
	}

	private static DamageTypeMatrix Half()
	{
		var matrix = new DamageTypeMatrix(4, 1);
		matrix.SetMultiplier(new DamageTypeId(4), new ArmorClassId(1), 0.5f);
		return matrix;
	}

	[TestCase]
	public void DeadTargetsPointsNoAreaAndNoDamageHitNothing()
	{
		var w = new World();
		var dead = new EntityId(2, 1);
		w.Targets.Add(dead, new TargetState(Vec2.Zero, 0f, Red, false));
		w.Damage.Register(dead, 100);
		var point = new EntityId(3, 1);
		w.Targets.Add(point, new TargetState(Vec2.Zero, 0f, Red, true, IsEntity: false));
		AssertThat(w.Area.Apply(Blast(10, new AreaEffect(5f))).Hits).IsEqual(0);

		w.Unit(4, 0f, 0f);
		AssertThat(w.Area.Apply(Blast(10, new AreaEffect(0f))).Hits).IsEqual(0);
		AssertThat(w.Area.Apply(Blast(10, new AreaEffect(float.NaN))).Hits).IsEqual(0);
		AssertThat(w.Area.Apply(Blast(0, new AreaEffect(5f))).Hits).IsEqual(0);
		AssertThat(w.Area.Apply(Blast(10, new AreaEffect(5f), float.PositiveInfinity)).Hits).IsEqual(0);
		AssertThat(w.Resolver.Calls.Count).IsEqual(0);
	}

	private sealed class Positions : IProjectileTargetView
	{
		public readonly Dictionary<EntityId, NumVector3> Live = new();

		public bool TryGetTarget(EntityId target, out NumVector3 position, out TargetLayer layer)
		{
			layer = TargetLayer.Ground;
			return Live.TryGetValue(target, out position);
		}
	}

	[TestCase]
	public void ArcingProjectileWithABlastSplashesOnImpact()
	{
		var w = new World();
		var aimed = w.Unit(2, 10f, 0f);
		var neighbour = w.Unit(3, 11f, 0f);
		var friend = w.Unit(4, 10f, 1f, Blue);
		var outside = w.Unit(5, 14f, 0f);
		var positions = new Positions();
		positions.Live[aimed] = new NumVector3(10f, 0f, 0f);
		var sim = new ProjectileSimulation(positions, w.Damage, w.Area);
		var shell = new ProjectileSpec(ProjectileMotion.Arcing, 20f, 0.5f, 5f, 40, ArcHeight: 3f,
			Blast: new AreaEffect(2f, AreaFalloff.Linear));
		sim.Spawn(shell, NumVector3.Zero, aimed, Attacker, Blue);
		sim.Step(0.25f);
		AssertThat(w.Resolver.Calls.Count).IsEqual(0); // in flight
		sim.Step(0.25f);
		AssertThat(sim.Count).IsEqual(0);
		AssertThat(w.Health(aimed)).IsEqual(960);
		AssertThat(w.Health(neighbour)).IsEqual(980); // half the radius: × 0.5
		AssertThat(w.Health(friend)).IsEqual(1000);
		AssertThat(w.Health(outside)).IsEqual(1000);
		AssertThat(sim.Events[0].Outcome).IsEqual(ProjectileOutcome.Hit);
		AssertThat(sim.Events[0].Applied).IsEqual(60);
		foreach (var call in w.Resolver.Calls)
		{
			AssertThat(call.Source).IsEqual(DamageSourceKind.Area);
		}
	}

	[TestCase]
	public void ProjectileBlastAtAnAircraftBurstsAtItsHeight()
	{
		var w = new World();
		var aimed = w.Unit(2, 10f, 0f, layer: TargetLayer.Air, height: 8f);
		var wingman = w.Unit(3, 11f, 0f, layer: TargetLayer.Air, height: 8f);
		var tank = w.Unit(4, 10f, 0f); // right under the aircraft
		var positions = new Positions();
		positions.Live[aimed] = new NumVector3(10f, 8f, 0f);
		var sim = new ProjectileSimulation(positions, w.Damage, w.Area);
		var flak = new ProjectileSpec(ProjectileMotion.Travelling, 40f, 0.5f, 5f, 40, Blast: new AreaEffect(2f));
		sim.Spawn(flak, NumVector3.Zero, aimed, Attacker, Blue);
		for (int i = 0; i < 5 && sim.Count > 0; i++) sim.Step(0.1f);
		AssertThat(sim.Events[0].Outcome).IsEqual(ProjectileOutcome.Hit);
		AssertThat(sim.Events[0].Position).IsEqual(new NumVector3(10f, 8f, 0f));
		AssertThat(w.Health(aimed)).IsEqual(960);
		AssertThat(w.Health(wingman)).IsEqual(960);
		AssertThat(w.Health(tank)).IsEqual(1000);
	}

	[TestCase]
	public void BlastSpecWithoutAnAreaSinkIsRefusedAtSpawn()
	{
		var w = new World();
		var aimed = w.Unit(2, 10f, 0f);
		var sim = new ProjectileSimulation(new Positions(), w.Damage);
		var shell = new ProjectileSpec(ProjectileMotion.Travelling, 10f, 0.5f, 5f, 40, Blast: new AreaEffect(2f));
		AssertThrown(() => sim.Spawn(shell, NumVector3.Zero, aimed, Attacker, Blue))
			.IsInstanceOf<System.InvalidOperationException>();
		AssertThat(sim.Count).IsEqual(0);
	}

	[TestCase]
	public void AreaDamageEffectCentresOnTheAbilityTarget()
	{
		var w = new World();
		var caster = new EntityId(1, 1);
		w.Targets.Add(caster, new TargetState(new Vec2(-6f, 0f), 0f, Blue, true));
		var aimed = w.Unit(2, 0f, 0f);
		var near = w.Unit(3, 0f, 3f);
		var friend = w.Unit(4, 1f, 0f, Blue);
		var definition = new AbilityDefinition { Id = "rift_slam", CooldownSeconds = 1f, Range = 8f, Amount = 30, DamageType = 2 };
		var ability = new Ability(definition, new AreaDamageEffect(w.Area, w.Targets, new AreaEffect(4f)));
		var used = ability.TryUse(caster, new AttackerState(new Vec2(-6f, 0f), 0f, Blue), aimed, w.Targets, w.Damage);
		AssertThat(used).IsEqual(AbilityFailure.None);
		AssertThat(w.Health(aimed)).IsEqual(970);
		AssertThat(w.Health(near)).IsEqual(970);
		AssertThat(w.Health(friend)).IsEqual(1000);
		AssertThat(w.Resolver.Calls[0].Type).IsEqual(new DamageTypeId(2));
	}
}
