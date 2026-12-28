namespace Cohors.Tests;

using System.Collections.Generic;
using GdUnit4;
using Cohors.Attributes;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Gameplay;
using Cohors.Movement;
using static GdUnit4.Assertions;
using NumVector3 = System.Numerics.Vector3;

/// <summary>
/// #337: damage types, armor classes and the one damage resolver. The matrix (lookup, rounding, minimum),
/// every source path going through <see cref="DamageSystem.Resolver"/> exactly once, and no resolver = raw damage.
/// </summary>
[TestSuite]
[RequireGodotRuntime]
public class DamageResolverTest
{
	// #528: keep the C# scripts loaded so the finalizer never tears one down while a test registers it.
	[Before]
	public void KeepCSharpScripts() => CSharpScriptPins.KeepAll();

	private static readonly EntityId Attacker = new(1, 1);
	private static readonly EntityId Victim = new(2, 1);

	private static readonly DamageTypeId Kinetic = new(1);
	private static readonly DamageTypeId Siege = new(2);
	private static readonly ArmorClassId Light = new(1);
	private static readonly ArmorClassId Heavy = new(2);

	/// <summary>Records every request and halves the amount, so a second resolution would show.</summary>
	private sealed class RecordingResolver : IDamageResolver
	{
		public readonly List<DamageRequest> Calls = new();

		public int Resolve(in DamageRequest request)
		{
			Calls.Add(request);
			return request.Amount / 2;
		}
	}

	private sealed class Targets : ITargetSource, IProjectileTargetView
	{
		public bool TryGetTarget(EntityId id, out TargetState state)
		{
			state = new TargetState(new Vec2(1, 0), 0f, 1, true);
			return id == Victim;
		}

		public bool TryGetTarget(EntityId target, out NumVector3 position, out TargetLayer layer)
		{
			position = new NumVector3(1, 0, 0);
			layer = TargetLayer.Ground;
			return target == Victim;
		}
	}

	private static DamageTypeMatrix Matrix(DamageRounding rounding = DamageRounding.HalfUp, int minimum = 1)
	{
		var m = new DamageTypeMatrix(2, 2, rounding, minimum);
		m.SetMultiplier(Kinetic, Heavy, 0.25f);
		m.SetMultiplier(Siege, Light, 0.5f);
		m.SetMultiplier(Siege, Heavy, 1.5f);
		return m;
	}

	private static (DamageSystem Damage, RecordingResolver Resolver) System(int health = 100)
	{
		var damage = new DamageSystem();
		damage.Register(Victim, health);
		var resolver = new RecordingResolver();
		damage.Resolver = resolver;
		return (damage, resolver);
	}

	private static int Health(DamageSystem damage)
	{
		damage.TryGetModel(Victim, out var model);
		return model.CurrentHealth;
	}

	[TestCase]
	public void MatrixLooksUpTheCellOfTypeAndArmor()
	{
		var m = Matrix();
		AssertThat(m.Multiplier(Kinetic, Light)).IsEqual(1f);
		AssertThat(m.Multiplier(Kinetic, Heavy)).IsEqual(0.25f);
		AssertThat(m.Multiplier(Siege, Light)).IsEqual(0.5f);
		AssertThat(m.Multiplier(Siege, Heavy)).IsEqual(1.5f);
		AssertThat(m.Apply(10, Siege, Heavy)).IsEqual(15);
		AssertThat(m.Apply(10, Kinetic, Light)).IsEqual(10);
	}

	[TestCase]
	public void UntypedNoArmorAndUnknownIdsPassThrough()
	{
		var m = Matrix();
		AssertThat(m.Apply(7, DamageTypeId.Untyped, Heavy)).IsEqual(7);
		AssertThat(m.Apply(7, Siege, ArmorClassId.None)).IsEqual(7);
		AssertThat(m.Apply(7, new DamageTypeId(9), Heavy)).IsEqual(7);
		AssertThat(m.Apply(7, Siege, new ArmorClassId(9))).IsEqual(7);
		AssertThat(m.Apply(0, Siege, Heavy)).IsEqual(0);
		AssertThat(m.Apply(-3, Siege, Heavy)).IsEqual(-3);
	}

	[TestCase]
	public void RoundingHappensOnceWithTheConfiguredMode()
	{
		// 5 x 0.5 = 2.5; 7 x 0.25 = 1.75; 9 x 1.5 = 13.5.
		AssertThat(Matrix().Apply(5, Siege, Light)).IsEqual(3);
		AssertThat(Matrix().Apply(7, Kinetic, Heavy)).IsEqual(2);
		AssertThat(Matrix().Apply(9, Siege, Heavy)).IsEqual(14);
		AssertThat(Matrix(DamageRounding.Down).Apply(5, Siege, Light)).IsEqual(2);
		AssertThat(Matrix(DamageRounding.Down).Apply(9, Siege, Heavy)).IsEqual(13);
		AssertThat(Matrix(DamageRounding.Up).Apply(7, Kinetic, Heavy)).IsEqual(2);
		AssertThat(Matrix(DamageRounding.Up).Apply(5, Kinetic, Heavy)).IsEqual(2);
	}

	[TestCase]
	public void HalfUpReadsAuthoredMultipliersExactly()
	{
		// 0.7f is 0.69999998 in binary: a float product would round 5 x 0.7 = 3.4999998 down to 3.
		var m = new DamageTypeMatrix(1, 1);
		m.SetMultiplier(new DamageTypeId(1), new ArmorClassId(1), 0.7f);
		AssertThat(m.Apply(5, new DamageTypeId(1), new ArmorClassId(1))).IsEqual(4);
	}

	[TestCase]
	public void MinimumDamageFloorsPositiveHits()
	{
		// 1 x 0.25 rounds to 0: the minimum lifts it to 1; with minimum 0 the hit is absorbed.
		AssertThat(Matrix().Apply(1, Kinetic, Heavy)).IsEqual(1);
		AssertThat(Matrix(minimum: 3).Apply(4, Kinetic, Heavy)).IsEqual(3);
		AssertThat(Matrix(minimum: 0).Apply(1, Kinetic, Heavy)).IsEqual(0);
		var immune = new DamageTypeMatrix(1, 1, minimumDamage: 0);
		immune.SetMultiplier(new DamageTypeId(1), new ArmorClassId(1), 0f);
		AssertThat(immune.Apply(50, new DamageTypeId(1), new ArmorClassId(1))).IsEqual(0);
	}

	[TestCase]
	public void MatrixRejectsCellsOutsideTheTable()
	{
		var m = new DamageTypeMatrix(1, 1);
		AssertThrown(() => m.SetMultiplier(DamageTypeId.Untyped, new ArmorClassId(1), 2f)).IsInstanceOf<System.ArgumentOutOfRangeException>();
		AssertThrown(() => m.SetMultiplier(new DamageTypeId(2), new ArmorClassId(1), 2f)).IsInstanceOf<System.ArgumentOutOfRangeException>();
		AssertThrown(() => m.SetMultiplier(new DamageTypeId(1), new ArmorClassId(1), -1f)).IsInstanceOf<System.ArgumentOutOfRangeException>();
	}

	[TestCase]
	public void MatrixResolverReadsTheArmorClassFromTheDamageSystem()
	{
		var damage = new DamageSystem();
		damage.Register(Victim, 100, armor: Heavy);
		damage.Resolver = new DamageTypeMatrixResolver(Matrix(), damage);
		AssertThat(damage.ArmorClassOf(Victim)).IsEqual(Heavy);
		var r = damage.Apply(new DamageRequest(Attacker, Victim, 10, Siege, DamageSourceKind.Area));
		AssertThat(r.Applied).IsEqual(15);
		AssertThat(damage.AppliedEvents[0]).IsEqual(new DamageApplied(Victim, Attacker, 15, 0, 85, Siege, DamageSourceKind.Area));
		AssertThat(damage.SetArmorClass(Victim, Light)).IsTrue();
		AssertThat(damage.Apply(new DamageRequest(Attacker, Victim, 10, Siege, DamageSourceKind.Area)).Applied).IsEqual(5);
		AssertThat(damage.SetArmorClass(new EntityId(7, 1), Light)).IsFalse();
		damage.Unregister(Victim);
		AssertThat(damage.ArmorClassOf(Victim)).IsEqual(ArmorClassId.None);
	}

	[TestCase]
	public void AttackPathResolvesOnce()
	{
		var (damage, resolver) = System();
		var attacks = new AttackSystem(damage, new Targets());
		var model = new AttackModel(new AttackProfile(5f, 10, 1f, DamageType: Siege));
		AssertThat(attacks.TryAttack(Attacker, new AttackerState(new Vec2(0, 0), 0f, 0), model, AttackTarget.ForEntity(Victim)))
			.IsEqual(AttackFailure.None);
		AssertThat(resolver.Calls).ContainsExactly(new DamageRequest(Attacker, Victim, 10, Siege, DamageSourceKind.Attack));
		AssertThat(Health(damage)).IsEqual(95);
		AssertThat(attacks.CompletedEvents[0].Damage).IsEqual(5);
		AssertThat(damage.AppliedEvents[0]).IsEqual(new DamageApplied(Victim, Attacker, 5, 0, 95, Siege, DamageSourceKind.Attack));
	}

	[TestCase]
	public void AttributeDamageIsTheRawAmountOfTheRequest()
	{
		var (damage, resolver) = System();
		var damageAttr = new AttributeId(0);
		var defs = new List<AttributeDefinition> { new(damageAttr, "damage", "hp", 1f, 0f, 500f) };
		AssertThat(AttributeRegistry.TryCreate(defs, out var registry, out _)).IsEqual(AttributeError.None);
		var set = new AttributeSet(registry!);
		var attacks = new AttackSystem(damage, new Targets(), set, new AttackAttributes(damageAttr, AttributeId.None, AttributeId.None));
		set.SetBase(Attacker, damageAttr, 10.5f); // rounded by AttackAttributes to 11 (the raw amount)
		var model = new AttackModel(new AttackProfile(5f, 1, 1f, DamageType: Kinetic));
		attacks.TryAttack(Attacker, new AttackerState(new Vec2(0, 0), 0f, 0), model, AttackTarget.ForEntity(Victim));
		AssertThat(resolver.Calls).ContainsExactly(new DamageRequest(Attacker, Victim, 11, Kinetic, DamageSourceKind.Attack));
	}

	[TestCase]
	public void ProjectilePathResolvesOnce()
	{
		var (damage, resolver) = System();
		var sim = new ProjectileSimulation(new Targets(), damage);
		sim.Spawn(new ProjectileSpec(ProjectileMotion.Instant, 0f, 0.5f, 0f, 8, DamageType: Kinetic), NumVector3.Zero, Victim, Attacker);
		sim.Step(0.1f);
		AssertThat(resolver.Calls).ContainsExactly(new DamageRequest(Attacker, Victim, 8, Kinetic, DamageSourceKind.Projectile));
		AssertThat(Health(damage)).IsEqual(96);
		AssertThat(sim.Events[0].Applied).IsEqual(4);
		AssertThat(damage.AppliedEvents[0]).IsEqual(new DamageApplied(Victim, Attacker, 4, 0, 96, Kinetic, DamageSourceKind.Projectile));
	}

	[TestCase]
	public void AbilityPathResolvesOnce()
	{
		var (damage, resolver) = System();
		var def = new AbilityDefinition { Id = "bolt", CooldownSeconds = 1f, Range = 10f, Amount = 6 };
		var ability = new Ability(def, new DamageBoltEffect());
		AssertThat(ability.TryUse(Attacker, new AttackerState(new Vec2(0, 0), 0f, 0), Victim, new Targets(), damage))
			.IsEqual(AbilityFailure.None);
		AssertThat(resolver.Calls).ContainsExactly(new DamageRequest(Attacker, Victim, 6, DamageTypeId.Untyped, DamageSourceKind.Ability));
		AssertThat(Health(damage)).IsEqual(97);
		AssertThat(damage.AppliedEvents[0].DamageType).IsEqual(DamageTypeId.Untyped);
		AssertThat(damage.AppliedEvents[0].Kind).IsEqual(DamageSourceKind.Ability);
	}

	[TestCase]
	public void TypedAbilityCarriesItsDamageType()
	{
		var (damage, resolver) = System();
		var def = new AbilityDefinition { Id = "shell", CooldownSeconds = 1f, Range = 10f, Amount = 6, DamageType = Siege.Value };
		var ability = new Ability(def, new DamageBoltEffect());
		ability.TryUse(Attacker, new AttackerState(new Vec2(0, 0), 0f, 0), Victim, new Targets(), damage);
		AssertThat(resolver.Calls).ContainsExactly(new DamageRequest(Attacker, Victim, 6, Siege, DamageSourceKind.Ability));
		AssertThat(damage.AppliedEvents[0]).IsEqual(new DamageApplied(Victim, Attacker, 3, 0, 97, Siege, DamageSourceKind.Ability));
	}

	[TestCase]
	public void TheKillingHitCarriesItsTypeAndSourceKind()
	{
		var (damage, _) = System(10);
		damage.Apply(new DamageRequest(Attacker, Victim, 8, Kinetic, DamageSourceKind.Attack));
		damage.Apply(new DamageRequest(Attacker, Victim, 40, Siege, DamageSourceKind.Projectile));
		AssertThat(damage.AppliedEvents[0]).IsEqual(new DamageApplied(Victim, Attacker, 4, 0, 6, Kinetic, DamageSourceKind.Attack));
		AssertThat(damage.AppliedEvents[1]).IsEqual(new DamageApplied(Victim, Attacker, 6, 14, 0, Siege, DamageSourceKind.Projectile));
		AssertThat(damage.DestroyedEvents.Count).IsEqual(1);
		AssertThat(damage.DestroyedEvents[0]).IsEqual(new EntityDestroyed(Victim, Attacker, Siege, DamageSourceKind.Projectile));
	}

	[TestCase]
	public void TypedAbilityGoesThroughTheMatrixOnce()
	{
		var damage = new DamageSystem();
		damage.Register(Victim, 100, armor: Heavy);
		damage.Resolver = new DamageTypeMatrixResolver(Matrix(), damage);
		var def = new AbilityDefinition { Id = "shell", CooldownSeconds = 1f, Range = 10f, Amount = 6, DamageType = Siege.Value };
		var ability = new Ability(def, new DamageBoltEffect());
		AssertThat(ability.TryUse(Attacker, new AttackerState(new Vec2(0, 0), 0f, 0), Victim, new Targets(), damage))
			.IsEqual(AbilityFailure.None);
		AssertThat(Health(damage)).IsEqual(91); // 6 x 1.5 = 9, not 13.5 -> 14 (twice) or 6 (untyped)
		AssertThat(damage.AppliedEvents.Count).IsEqual(1);
		AssertThat(new AbilityDefinition { DamageType = 70000 }.GetDamageType()).IsEqual(DamageTypeId.Untyped);
	}

	[TestCase]
	public void HugeMultipliersSaturateInsteadOfOverflowing()
	{
		var m = new DamageTypeMatrix(1, 1);
		m.SetMultiplier(new DamageTypeId(1), new ArmorClassId(1), float.MaxValue);
		AssertThat(m.Apply(1, new DamageTypeId(1), new ArmorClassId(1))).IsEqual(int.MaxValue);
		m.SetMultiplier(new DamageTypeId(1), new ArmorClassId(1), 1e20f);
		AssertThat(m.Apply(int.MaxValue, new DamageTypeId(1), new ArmorClassId(1))).IsEqual(int.MaxValue);
		m.SetMultiplier(new DamageTypeId(1), new ArmorClassId(1), 2f);
		AssertThat(m.Apply(int.MaxValue, new DamageTypeId(1), new ArmorClassId(1))).IsEqual(int.MaxValue);
	}

	[TestCase]
	public void AreaRequestsResolveOncePerTarget()
	{
		var (damage, resolver) = System();
		var other = new EntityId(3, 1);
		damage.Register(other, 100);
		foreach (var target in new[] { Victim, other })
		{
			damage.Apply(new DamageRequest(Attacker, target, 20, Siege, DamageSourceKind.Area));
		}
		AssertThat(resolver.Calls.Count).IsEqual(2);
		AssertThat(resolver.Calls[1]).IsEqual(new DamageRequest(Attacker, other, 20, Siege, DamageSourceKind.Area));
		AssertThat(Health(damage)).IsEqual(90);
	}

	[TestCase]
	public void UnknownTargetsNeverReachTheResolver()
	{
		var (damage, resolver) = System();
		AssertThat(damage.Apply(new DamageRequest(Attacker, new EntityId(5, 1), 9, Siege, DamageSourceKind.Area)).Ignored).IsTrue();
		AssertThat(resolver.Calls.Count).IsEqual(0);
	}

	[TestCase]
	public void WithoutAResolverTypedDamageIsUnchanged()
	{
		var damage = new DamageSystem();
		damage.Register(Victim, 100, armor: Heavy);
		var attacks = new AttackSystem(damage, new Targets());
		attacks.TryAttack(Attacker, new AttackerState(new Vec2(0, 0), 0f, 0),
			new AttackModel(new AttackProfile(5f, 10, 1f, DamageType: Siege)), AttackTarget.ForEntity(Victim));
		var sim = new ProjectileSimulation(new Targets(), damage);
		sim.Spawn(new ProjectileSpec(ProjectileMotion.Instant, 0f, 0.5f, 0f, 7, DamageType: Kinetic), NumVector3.Zero, Victim, Attacker);
		sim.Step(0.1f);
		AssertThat(Health(damage)).IsEqual(83);
	}

	[TestCase]
	public void ResourceBuildsTheMatrixFromNames()
	{
		var res = new DamageTypeMatrixResource
		{
			DamageTypes = new[] { "kinetic", "siege" },
			ArmorClasses = new[] { "light", "heavy" },
			Multipliers = new[] { 1f, 0.25f, 0.5f, 1.5f },
		};
		AssertThat(res.DamageTypeOf("siege")).IsEqual(Siege);
		AssertThat(res.ArmorClassOf("heavy")).IsEqual(Heavy);
		AssertThat(res.DamageTypeOf("")).IsEqual(DamageTypeId.Untyped);
		AssertThat(res.DamageTypeOf("plasma")).IsEqual(DamageTypeId.Untyped);
		AssertThat(res.get_multiplier("kinetic", "heavy")).IsEqual(0.25f);
		AssertThat(res.resolve(9, "siege", "heavy")).IsEqual(14);
		res.Rounding = DamageRounding.Down; // invalidates the cached matrix
		AssertThat(res.resolve(9, "siege", "heavy")).IsEqual(13);
		res.Multipliers = new[] { 1f, 0.25f }; // missing cells are 1
		AssertThat(res.resolve(9, "siege", "heavy")).IsEqual(9);
	}

	[TestCase]
	public void NodeBridgeResolvesOnceAgainstItsArmorClass()
	{
		var res = new DamageTypeMatrixResource
		{
			DamageTypes = new[] { "kinetic", "siege" },
			ArmorClasses = new[] { "light", "heavy" },
			Multipliers = new[] { 1f, 0.25f, 0.5f, 1.5f },
		};
		var bridge = new DamageModelBridge();
		bridge.configure(100, true);
		var untouched = bridge.apply_typed_damage(9, Attacker.ToGodot(), Victim.ToGodot(), "siege", (int)DamageSourceKind.Attack);
		AssertThat((int)untouched["applied"]).IsEqual(9); // no table: raw damage
		bridge.set_damage_types(res, "heavy");
		var hit = bridge.apply_typed_damage(9, Attacker.ToGodot(), Victim.ToGodot(), "siege", (int)DamageSourceKind.Projectile);
		AssertThat((int)hit["raw"]).IsEqual(9);
		AssertThat((int)hit["applied"]).IsEqual(14);
		AssertThat((int)bridge.apply_typed_damage(9, Attacker.ToGodot(), Victim.ToGodot(), "", 0)["applied"]).IsEqual(9);
		AssertThat(bridge.get_current_health()).IsEqual(100 - 9 - 14 - 9);
	}

	[TestCase]
	public void NodeBridgeKeepsTheNamesItWasBoundWith()
	{
		var res = new DamageTypeMatrixResource
		{
			DamageTypes = new[] { "kinetic", "siege" },
			ArmorClasses = new[] { "heavy" },
			Multipliers = new[] { 0.25f, 1.5f },
		};
		var bridge = new DamageModelBridge();
		bridge.configure(100, true);
		bridge.set_damage_types(res, "heavy");
		res.DamageTypes = new[] { "siege", "kinetic" }; // edited after binding
		res.Multipliers = new[] { 1.5f, 0.25f };
		var hit = bridge.apply_typed_damage(8, Attacker.ToGodot(), Victim.ToGodot(), "kinetic", 0);
		AssertThat((int)hit["applied"]).IsEqual(2); // the bound table: kinetic x0.25
		bridge.set_damage_types(res, "heavy"); // rebinding reads the new table
		AssertThat((int)bridge.apply_typed_damage(8, Attacker.ToGodot(), Victim.ToGodot(), "kinetic", 0)["applied"]).IsEqual(2);
		AssertThat(res.get_damage_type_id("kinetic")).IsEqual(2);
		AssertThat(res.get_damage_type_name(1)).IsEqual("siege");
		AssertThat(res.get_damage_type_name(9)).IsEqual("");
	}
}
