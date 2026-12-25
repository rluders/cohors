namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using GdUnit4;
using Cohors.Attributes;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Movement;
using static GdUnit4.Assertions;

/// <summary>
/// #378: absorption layers (shields and barriers) in the damage model. Absorb, overflow and its stop, several
/// layers in order, the regeneration delay, broken and restored once each, typed damage against the layer's own
/// armor class, area damage, attributes, replay equality, and unchanged results for entities without a layer.
/// #393: DamageAbsorbed and ShieldBroken carry the request's damage type and source kind.
/// </summary>
[TestSuite]
[RequireGodotRuntime]
public class AbsorptionLayerTest
{
	private const int Shield = 1;
	private const int Barrier = 2;
	private static readonly EntityId Victim = new(1, 1);
	private static readonly EntityId Bystander = new(2, 1);
	private static readonly EntityId Attacker = new(9, 1);
	private static readonly DamageTypeId Kinetic = new(1);
	private static readonly DamageTypeId Energy = new(2);
	private static readonly ArmorClassId Heavy = new(1);
	private static readonly ArmorClassId Plasma = new(2);

	private static DamageRequest Hit(int amount, DamageTypeId type = default, EntityId target = default) =>
		new(Attacker, target == default ? Victim : target, amount, type, DamageSourceKind.Attack);

	private static DamageSystem Shielded(int health, AbsorptionLayerSpec spec, ArmorClassId armor = default)
	{
		var system = new DamageSystem();
		system.Register(Victim, health, armor: armor);
		AssertThat(system.AddLayer(Victim, spec)).IsTrue();
		return system;
	}

	private static AbsorptionLayer Layer(DamageSystem system, int key = Shield)
	{
		system.TryGetModel(Victim, out var model);
		return model.FindLayer(key)!;
	}

	[TestCase]
	public void ALayerAbsorbsBeforeHealth()
	{
		var system = Shielded(100, new AbsorptionLayerSpec(Shield, 30));
		var result = system.Apply(Hit(12));
		AssertThat(result.Absorbed).IsEqual(12);
		AssertThat(result.Applied).IsEqual(0);
		AssertThat(result.Ignored).IsFalse();
		AssertThat(Layer(system).Current).IsEqual(18);
		AssertThat(system.TryGetModel(Victim, out var model) && model.CurrentHealth == 100).IsTrue();
		AssertThat(system.AppliedEvents.Count).IsEqual(0);
		AssertThat(system.AbsorbedEvents.Count).IsEqual(1);
		AssertThat(system.AbsorbedEvents[0]).IsEqual(new DamageAbsorbed(Victim, Attacker, Shield, 12, 18));
		AssertThat(system.BrokenEvents.Count).IsEqual(0);
	}

	[TestCase]
	public void OverflowFromTheBreakingHitReachesHealth()
	{
		var system = Shielded(100, new AbsorptionLayerSpec(Shield, 10));
		var result = system.Apply(Hit(25));
		AssertThat(result.Absorbed).IsEqual(10);
		AssertThat(result.Applied).IsEqual(15);
		AssertThat(result.Remaining).IsEqual(85);
		AssertThat(system.BrokenEvents.Count).IsEqual(1);
		AssertThat(system.AppliedEvents[0].Amount).IsEqual(15);
	}

	[TestCase]
	public void StopsOverflowEndsTheBreakingHitAtTheLayer()
	{
		var system = Shielded(100, new AbsorptionLayerSpec(Shield, 10) { StopsOverflow = true });
		var result = system.Apply(Hit(25));
		AssertThat(result.Absorbed).IsEqual(10);
		AssertThat(result.Applied).IsEqual(0);
		AssertThat(Layer(system).IsBroken).IsTrue();
		var next = system.Apply(Hit(25));
		AssertThat(next.Absorbed).IsEqual(0);
		AssertThat(next.Applied).IsEqual(25);
	}

	[TestCase]
	public void LayersAreHitInOrderUpToTheMaximum()
	{
		var system = Shielded(100, new AbsorptionLayerSpec(Shield, 10));
		AssertThat(system.AddLayer(Victim, new AbsorptionLayerSpec(Barrier, 5) { Order = -1 })).IsTrue();
		var result = system.Apply(Hit(12));
		AssertThat(result.Absorbed).IsEqual(12);
		AssertThat(system.AbsorbedEvents.Count).IsEqual(2);
		AssertThat(system.AbsorbedEvents[0]).IsEqual(new DamageAbsorbed(Victim, Attacker, Barrier, 5, 0));
		AssertThat(system.AbsorbedEvents[1]).IsEqual(new DamageAbsorbed(Victim, Attacker, Shield, 7, 3));
		AssertThat(system.BrokenEvents.Count).IsEqual(1);
		AssertThat(system.BrokenEvents[0].Layer).IsEqual(Barrier);

		for (int key = 3; key <= DamageModel.MaxLayers; key++)
		{
			AssertThat(system.AddLayer(Victim, new AbsorptionLayerSpec(key, 1))).IsTrue();
		}
		AssertThat(system.AddLayer(Victim, new AbsorptionLayerSpec(99, 1))).IsFalse();
		// Casting the barrier again replaces it, full.
		AssertThat(system.AddLayer(Victim, new AbsorptionLayerSpec(Barrier, 5) { Order = -1 })).IsTrue();
		AssertThat(Layer(system, Barrier).Current).IsEqual(5);
		AssertThat(system.RemoveLayer(Victim, Barrier)).IsTrue();
		AssertThat(system.RemoveLayer(Victim, Barrier)).IsFalse();
	}

	[TestCase]
	public void RegenerationWaitsForTheDelayAfterTheLastHit()
	{
		var system = Shielded(100, new AbsorptionLayerSpec(Shield, 10, RegenerationPerSecond: 4f, RegenerationDelaySeconds: 2f));
		system.Apply(Hit(6));
		var layer = Layer(system);
		system.Tick(1f);
		AssertThat(layer.Current).IsEqual(4);
		system.Tick(1f);
		AssertThat(layer.Current).IsEqual(4);
		system.Tick(0.5f);
		AssertThat(layer.Current).IsEqual(6);
		// A hit restarts the delay; a step that crosses it regenerates only for the part after it.
		system.Apply(Hit(1));
		system.Tick(1.5f);
		AssertThat(layer.Current).IsEqual(5);
		system.Tick(1f);
		AssertThat(layer.Current).IsEqual(7);
		system.Tick(10f);
		AssertThat(layer.Current).IsEqual(10);
		AssertThat(layer.Fraction).IsEqual(1f);
	}

	[TestCase]
	public void BrokenAndRestoredAreReportedOnceEach()
	{
		var system = Shielded(100, new AbsorptionLayerSpec(Shield, 5, RegenerationPerSecond: 4f, RegenerationDelaySeconds: 1f));
		system.Apply(Hit(5));
		system.Apply(Hit(3));
		AssertThat(system.BrokenEvents.Count).IsEqual(1);
		AssertThat(system.BrokenEvents[0]).IsEqual(new ShieldBroken(Victim, Attacker, Shield));
		AssertThat(system.AbsorbedEvents.Count).IsEqual(1);
		AssertThat(system.AppliedEvents[0].Amount).IsEqual(3);
		var layer = Layer(system);
		for (int i = 0; i < 4; i++)
		{
			system.Tick(0.25f);
		}
		AssertThat(layer.IsBroken).IsTrue();
		AssertThat(system.RestoredEvents.Count).IsEqual(0);
		for (int i = 0; i < 8; i++)
		{
			system.Tick(0.25f);
		}
		AssertThat(layer.Current).IsEqual(5);
		AssertThat(layer.IsBroken).IsFalse();
		AssertThat(system.RestoredEvents.Count).IsEqual(1);
		AssertThat(system.RestoredEvents[0]).IsEqual(new ShieldRestored(Victim, Shield));
	}

	[TestCase]
	public void TypedDamageResolvesAgainstTheLayerThenTheArmor()
	{
		var matrix = new DamageTypeMatrix(2, 2, minimumDamage: 0);
		matrix.SetMultiplier(Kinetic, Heavy, 0.5f);
		matrix.SetMultiplier(Energy, Heavy, 1.5f);
		matrix.SetMultiplier(Kinetic, Plasma, 0f);
		matrix.SetMultiplier(Energy, Plasma, 2f);
		var system = Shielded(100, new AbsorptionLayerSpec(Shield, 10) { Armor = Plasma }, Heavy);
		system.Resolver = new DamageTypeMatrixResolver(matrix, system);

		// The plasma shield is immune to kinetic damage: the hit stops at it.
		var kinetic = system.Apply(Hit(10, Kinetic));
		AssertThat(kinetic.Absorbed).IsEqual(0);
		AssertThat(kinetic.Applied).IsEqual(0);
		AssertThat(Layer(system).Current).IsEqual(10);
		AssertThat(system.AbsorbedEvents[0].Amount).IsEqual(0);

		// Energy: 10 raw is 20 against the shield; it takes 10 and breaks, half the raw amount (5) goes on and
		// resolves against the heavy armor: 5 x 1.5 = 7.5, rounded half up to 8.
		var energy = system.Apply(Hit(10, Energy));
		AssertThat(energy.Absorbed).IsEqual(10);
		AssertThat(energy.Requested).IsEqual(8);
		AssertThat(energy.Applied).IsEqual(8);
		AssertThat(energy.Remaining).IsEqual(92);
	}

	[TestCase]
	public void AreaDamageGoesThroughTheLayersOfEachTarget()
	{
		var targets = new AreaTargetTable();
		var damage = new DamageSystem();
		var area = new AreaDamage(targets, damage);
		foreach (var id in new[] { Victim, Bystander })
		{
			targets.Set(id, new TargetState(new Vec2(1f, 0f), 0f, 1, true, true, default));
			damage.Register(id, 50);
		}
		damage.AddLayer(Victim, new AbsorptionLayerSpec(Shield, 4));
		var result = area.Apply(new AreaDamageRequest(Attacker, 0, new Vec2(0f, 0f), 10, DamageTypeId.Untyped, new AreaEffect(5f)));
		AssertThat(result.Hits).IsEqual(2);
		AssertThat(result.Applied).IsEqual(16);
		AssertThat(damage.AbsorbedEvents.Count).IsEqual(1);
		AssertThat(damage.AbsorbedEvents[0]).IsEqual(new DamageAbsorbed(Victim, Attacker, Shield, 4, 0,
			DamageTypeId.Untyped, DamageSourceKind.Area));
		damage.TryGetModel(Victim, out var shielded);
		damage.TryGetModel(Bystander, out var bare);
		AssertThat(shielded.CurrentHealth).IsEqual(44);
		AssertThat(bare.CurrentHealth).IsEqual(40);
	}

	[TestCase]
	public void AFullyAbsorbedTypedHitCarriesItsTypeAndKind()
	{
		var system = Shielded(100, new AbsorptionLayerSpec(Shield, 30));
		var result = system.Apply(new DamageRequest(Attacker, Victim, 12, Energy, DamageSourceKind.Projectile));
		AssertThat(result.Applied).IsEqual(0);
		AssertThat(system.AppliedEvents.Count).IsEqual(0);
		AssertThat(system.AbsorbedEvents.Count).IsEqual(1);
		AssertThat(system.AbsorbedEvents[0]).IsEqual(
			new DamageAbsorbed(Victim, Attacker, Shield, 12, 18, Energy, DamageSourceKind.Projectile));
		AssertThat(system.BrokenEvents.Count).IsEqual(0);
	}

	[TestCase]
	public void TheBreakingHitCarriesItsTypeAndKind()
	{
		var system = Shielded(100, new AbsorptionLayerSpec(Shield, 10));
		system.Apply(new DamageRequest(Attacker, Victim, 25, Kinetic, DamageSourceKind.Ability));
		AssertThat(system.BrokenEvents.Count).IsEqual(1);
		AssertThat(system.BrokenEvents[0]).IsEqual(
			new ShieldBroken(Victim, Attacker, Shield, Kinetic, DamageSourceKind.Ability));
		AssertThat(system.AbsorbedEvents[0]).IsEqual(
			new DamageAbsorbed(Victim, Attacker, Shield, 10, 0, Kinetic, DamageSourceKind.Ability));
		AssertThat(system.AppliedEvents[0]).IsEqual(
			new DamageApplied(Victim, Attacker, 15, 0, 85, Kinetic, DamageSourceKind.Ability));
	}

	[TestCase]
	public void EachSourceKindReachesTheLayerEvents()
	{
		var kinds = new[] { DamageSourceKind.Attack, DamageSourceKind.Projectile, DamageSourceKind.Ability, DamageSourceKind.Area };
		foreach (var kind in kinds)
		{
			var system = Shielded(100, new AbsorptionLayerSpec(Shield, 5));
			system.Apply(new DamageRequest(Attacker, Victim, 5, Energy, kind));
			AssertThat(system.AbsorbedEvents.Count).IsEqual(1);
			AssertThat(system.AbsorbedEvents[0].Kind).IsEqual(kind);
			AssertThat(system.AbsorbedEvents[0].DamageType).IsEqual(Energy);
			AssertThat(system.BrokenEvents.Count).IsEqual(1);
			AssertThat(system.BrokenEvents[0].Kind).IsEqual(kind);
			AssertThat(system.BrokenEvents[0].DamageType).IsEqual(Energy);
		}
	}

	[TestCase]
	public void TheLayerEventsKeepTheirPositionalFields()
	{
		var system = Shielded(100, new AbsorptionLayerSpec(Shield, 10));
		system.Apply(new DamageRequest(Attacker, Victim, 10, Energy, DamageSourceKind.Area));
		var (target, source, layer, amount, remaining, _, _) = system.AbsorbedEvents[0];
		AssertThat(new[] { layer, amount, remaining }).IsEqual(new[] { Shield, 10, 0 });
		AssertThat(target == Victim && source == Attacker).IsTrue();
		AssertThat(system.BrokenEvents[0].Layer).IsEqual(Shield);
		// The constructor without the new trailing parameters still means an untyped attack.
		var old = new ShieldBroken(Victim, Attacker, Shield);
		AssertThat(old.DamageType).IsEqual(DamageTypeId.Untyped);
		AssertThat(old.Kind).IsEqual(DamageSourceKind.Attack);
	}

	[TestCase]
	public void AttributesChangeTheMaximumAndTheRegeneration()
	{
		var max = new AttributeId(0);
		var regen = new AttributeId(1);
		AssertThat(AttributeRegistry.TryCreate(new List<AttributeDefinition>
		{
			new(max, "shield_max", "", 0f, 0f, 1000f),
			new(regen, "shield_regen", "1/s", 0f, 0f, 100f),
		}, out var registry, out _)).IsEqual(AttributeError.None);
		var set = new AttributeSet(registry!);
		var source = ModifierSource.FromOwner(3);
		AssertThat(set.AddModifier(new ModifierSpec(Victim, max, ModifierOp.Multiply, 1.5f, source, 0, ModifierSpec.NoExpiry), out var upgrade))
			.IsEqual(AttributeError.None);

		var system = new DamageSystem { Attributes = set };
		system.Register(Victim, 100);
		system.AddLayer(Victim, new AbsorptionLayerSpec(Shield, 100, 2f) { Attributes = new ShieldAttributes(max, regen) });
		var layer = Layer(system);
		AssertThat(layer.Maximum).IsEqual(150);
		AssertThat(layer.Current).IsEqual(150);
		AssertThat(layer.RegenerationPerSecond).IsEqual(2f);

		set.AddModifier(new ModifierSpec(Victim, regen, ModifierOp.Add, 3f, source, 0, ModifierSpec.NoExpiry), out _);
		system.Apply(Hit(50));
		system.Tick(1f);
		AssertThat(layer.RegenerationPerSecond).IsEqual(5f);
		AssertThat(layer.Current).IsEqual(105);

		set.RemoveModifier(upgrade);
		system.Tick(0f);
		AssertThat(layer.Maximum).IsEqual(100);
		AssertThat(layer.Current).IsEqual(100);
	}

	[TestCase]
	public void AModelWithoutLayersGivesTheSameResultsAsBefore()
	{
		var matrix = new DamageTypeMatrix(2, 2);
		matrix.SetMultiplier(Kinetic, Heavy, 0.7f);
		matrix.SetMultiplier(Energy, Heavy, 1.5f);
		var system = new DamageSystem();
		system.Register(Victim, 60, armor: Heavy);
		var resolver = new CountingResolver(new DamageTypeMatrixResolver(matrix, system));
		system.Resolver = resolver;
		int health = 60;
		var requests = new[] { Hit(5, Kinetic), Hit(9, Energy), Hit(0), Hit(-3), Hit(7), Hit(40, Energy), Hit(4) };
		foreach (var request in requests)
		{
			int resolved = matrix.Apply(request.Amount, request.Type, Heavy);
			// The C-16 rule before #378.
			int applied = resolved <= 0 || health <= 0 ? 0 : Math.Min(resolved, health);
			bool destroyed = applied > 0 && health - applied == 0;
			var expected = new DamageResult(resolved, applied, applied == 0 ? 0 : resolved - applied, health - applied, destroyed);
			health -= applied;
			AssertThat(system.Apply(request)).IsEqual(expected);
		}
		AssertThat(resolver.Calls).IsEqual(requests.Length);
		AssertThat(system.AbsorbedEvents.Count).IsEqual(0);
		AssertThat(system.BrokenEvents.Count).IsEqual(0);
		system.Tick(1f);
		AssertThat(system.RestoredEvents.Count).IsEqual(0);
	}

	[TestCase]
	public void AReplayOfTheSameScriptGivesTheSameEventsAndState()
	{
		var first = Script();
		var second = Script();
		AssertThat(first.Count > 20).IsTrue();
		AssertThat(first.Exists(line => line.StartsWith("broken"))).IsTrue();
		AssertThat(first.Exists(line => line.StartsWith("restored"))).IsTrue();
		AssertThat(second).IsEqual(first);
	}

	/// <summary>Three shielded units under fire at 30 Hz for 10 s, then 10 s of regeneration: every event and the final state, as text.</summary>
	private static List<string> Script()
	{
		const float Step = 1f / 30f;
		var system = new DamageSystem();
		var ids = new[] { new EntityId(3, 1), new EntityId(1, 1), new EntityId(2, 1) };
		foreach (var id in ids)
		{
			system.Register(id, 400);
			system.AddLayer(id, new AbsorptionLayerSpec(Shield, 40, 7.5f, 1.3f));
		}
		system.AddLayer(ids[0], new AbsorptionLayerSpec(Barrier, 15) { Order = -1, StopsOverflow = true });
		var log = new List<string>();
		for (int tick = 0; tick < 600; tick++)
		{
			system.Tick(Step);
			if (tick % 7 == 0 && tick < 300)
			{
				var target = ids[tick / 7 % ids.Length];
				system.Apply(new DamageRequest(Attacker, target, 9 + tick % 5, DamageTypeId.Untyped, DamageSourceKind.Projectile));
			}
			if (tick == 200)
			{
				system.AddLayer(ids[0], new AbsorptionLayerSpec(Barrier, 15) { Order = -1 });
			}
			log.AddRange(ListOf(system.AbsorbedEvents, e => $"absorbed {tick} {e}"));
			log.AddRange(ListOf(system.BrokenEvents, e => $"broken {tick} {e}"));
			log.AddRange(ListOf(system.RestoredEvents, e => $"restored {tick} {e}"));
			log.AddRange(ListOf(system.AppliedEvents, e => $"applied {tick} {e}"));
			system.ClearEvents();
		}
		foreach (var id in ids)
		{
			system.TryGetModel(id, out var model);
			foreach (var layer in model.Layers)
			{
				log.Add($"state {id} {model.CurrentHealth} {layer.Key} {layer.Current} {layer.IsBroken}");
			}
		}
		return log;
	}

	private static IEnumerable<string> ListOf<T>(IReadOnlyList<T> events, Func<T, string> text)
	{
		foreach (var e in events)
		{
			yield return text(e);
		}
	}

	private sealed class CountingResolver : IDamageResolver
	{
		private readonly IDamageResolver _inner;
		public int Calls;

		public CountingResolver(IDamageResolver inner) => _inner = inner;

		public int Resolve(in DamageRequest request)
		{
			Calls++;
			return _inner.Resolve(request);
		}
	}
}
