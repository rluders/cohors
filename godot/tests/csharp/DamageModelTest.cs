namespace Cohors.Tests;

using System;
using GdUnit4;
using Cohors.Combat;
using Cohors.Core;
using static GdUnit4.Assertions;

/// <summary>M6-01: the damage model (C-16) and the simulation damage path with E-04 events.</summary>
[TestSuite]
[RequireGodotRuntime]
public class DamageModelTest
{
	// #528: keep the C# scripts loaded so the finalizer never tears one down while a test registers it.
	[Before]
	public void KeepCSharpScripts() => CSharpScriptPins.KeepAll();

	private static readonly EntityId Victim = new(1, 1);
	private static readonly EntityId Attacker = new(2, 1);

	[TestCase]
	public void ExactDamageDestroysOnce()
	{
		var model = new DamageModel(10);
		var result = model.Apply(10);
		AssertThat(result.Applied).IsEqual(10);
		AssertThat(result.Overkill).IsEqual(0);
		AssertThat(result.Remaining).IsEqual(0);
		AssertThat(result.Destroyed).IsTrue();
		AssertThat(model.IsAlive).IsFalse();
	}

	[TestCase]
	public void OverkillIsClampedAndReported()
	{
		var model = new DamageModel(10);
		model.Apply(4);
		var result = model.Apply(50);
		AssertThat(result.Applied).IsEqual(6);
		AssertThat(result.Overkill).IsEqual(44);
		AssertThat(result.Remaining).IsEqual(0);
		AssertThat(result.Destroyed).IsTrue();
	}

	[TestCase]
	public void DeadModelIgnoresFurtherDamage()
	{
		var model = new DamageModel(5);
		model.Apply(9);
		var again = model.Apply(3);
		AssertThat(again.Applied).IsEqual(0);
		AssertThat(again.Destroyed).IsFalse();
		AssertThat(again.Ignored).IsTrue();
		AssertThat(model.CurrentHealth).IsEqual(0);
	}

	[TestCase]
	public void ZeroAndNegativeDamageDoNothing()
	{
		var model = new DamageModel(10);
		AssertThat(model.Apply(0).Ignored).IsTrue();
		AssertThat(model.Apply(-5).Ignored).IsTrue();
		AssertThat(model.CurrentHealth).IsEqual(10);
	}

	[TestCase]
	public void RepairNeverExceedsMaximum()
	{
		var model = new DamageModel(10);
		model.Apply(3);
		AssertThat(model.Repair(100)).IsEqual(3);
		AssertThat(model.CurrentHealth).IsEqual(10);
		AssertThat(model.Repair(5)).IsEqual(0);
		AssertThat(model.Repair(-5)).IsEqual(0);
	}

	[TestCase]
	public void RepairRespectsRepairableFlagAndDoesNotRevive()
	{
		var fixedModel = new DamageModel(10, isRepairable: false);
		fixedModel.Apply(4);
		AssertThat(fixedModel.Repair(4)).IsEqual(0);
		AssertThat(fixedModel.CurrentHealth).IsEqual(6);

		var dead = new DamageModel(10);
		dead.Apply(10);
		AssertThat(dead.Repair(5)).IsEqual(0);
		AssertThat(dead.IsAlive).IsFalse();
	}

	[TestCase]
	public void SystemEmitsEventsOncePerApplicationAndDeath()
	{
		var system = new DamageSystem();
		system.Register(Victim, 10);

		system.Apply(Hit(4, Attacker));
		system.Apply(Hit(30, Attacker));
		system.Apply(Hit(5, Attacker)); // dead: ignored
		system.Apply(Hit(0, Attacker));

		AssertThat(system.AppliedEvents.Count).IsEqual(2);
		AssertThat(system.AppliedEvents[0]).IsEqual(new DamageApplied(Victim, Attacker, 4, 0, 6));
		AssertThat(system.AppliedEvents[1]).IsEqual(new DamageApplied(Victim, Attacker, 6, 24, 0));
		AssertThat(system.DestroyedEvents.Count).IsEqual(1);
		AssertThat(system.DestroyedEvents[0]).IsEqual(new EntityDestroyed(Victim, Attacker));

		system.ClearEvents();
		AssertThat(system.AppliedEvents.Count).IsEqual(0);
		AssertThat(system.DestroyedEvents.Count).IsEqual(0);
	}

	[TestCase]
	public void SystemIgnoresUnknownTargetsAndUnregisteredEntities()
	{
		var system = new DamageSystem();
		AssertThat(system.Apply(Hit(5)).Ignored).IsTrue();
		system.Register(Victim, 10);
		AssertThat(system.Unregister(Victim)).IsTrue();
		AssertThat(system.Apply(Hit(5)).Ignored).IsTrue();
		AssertThat(system.AppliedEvents.Count).IsEqual(0);
	}

	[TestCase]
	public void SystemAndBridgeShareTheModelRules()
	{
		var system = new DamageSystem();
		system.Register(Victim, 10);
		var bridge = new DamageModelBridge();
		bridge.configure(10, true);
		foreach (var amount in new[] { 3, 0, -2, 20, 5 })
		{
			var a = system.Apply(Hit(amount));
			var b = bridge.apply_damage(amount);
			AssertThat((int)b["applied"]).IsEqual(a.Applied);
			AssertThat((int)b["overkill"]).IsEqual(a.Overkill);
			AssertThat((int)b["remaining"]).IsEqual(a.Remaining);
			AssertThat((bool)b["destroyed"]).IsEqual(a.Destroyed);
		}
	}

	// #445: (policy, new maximum, current before, current after) from a maximum of 100. 0 before is a dead model.
	private static readonly (MaxHealthPolicy Policy, int Max, int Before, int After)[] MaxHealthCases =
	{
		(MaxHealthPolicy.KeepAmount, 150, 100, 100), (MaxHealthPolicy.KeepAmount, 150, 40, 40), (MaxHealthPolicy.KeepAmount, 150, 0, 0),
		(MaxHealthPolicy.KeepAmount, 50, 100, 50), (MaxHealthPolicy.KeepAmount, 50, 40, 40), (MaxHealthPolicy.KeepAmount, 50, 0, 0),
		(MaxHealthPolicy.KeepRatio, 150, 100, 150), (MaxHealthPolicy.KeepRatio, 150, 40, 60), (MaxHealthPolicy.KeepRatio, 150, 0, 0),
		(MaxHealthPolicy.KeepRatio, 50, 100, 50), (MaxHealthPolicy.KeepRatio, 50, 40, 20), (MaxHealthPolicy.KeepRatio, 50, 0, 0),
		(MaxHealthPolicy.AddDifference, 150, 100, 150), (MaxHealthPolicy.AddDifference, 150, 40, 90), (MaxHealthPolicy.AddDifference, 150, 0, 0),
		(MaxHealthPolicy.AddDifference, 50, 100, 50), (MaxHealthPolicy.AddDifference, 50, 70, 20), (MaxHealthPolicy.AddDifference, 50, 0, 0),
		// Never kills: a living entity keeps at least 1.
		(MaxHealthPolicy.AddDifference, 50, 40, 1), (MaxHealthPolicy.KeepRatio, 10, 1, 1), (MaxHealthPolicy.KeepAmount, 0, 40, 1),
	};

	[TestCase]
	public void SetMaxHealthAppliesEachPolicyRaisedAndLowered()
	{
		foreach (var (policy, max, before, after) in MaxHealthCases)
		{
			var model = new DamageModel(100);
			model.Apply(100 - before);
			bool changed = model.SetMaxHealth(max, policy);
			string label = $"{policy} 100 -> {max} at {before}";
			AssertThat(model.CurrentHealth).OverrideFailureMessage($"{label}: current {model.CurrentHealth}, expected {after}").IsEqual(after);
			AssertThat(model.IsAlive).OverrideFailureMessage($"{label}: alive changed").IsEqual(before > 0);
			AssertThat(model.MaxHealth).OverrideFailureMessage(label).IsEqual(before > 0 ? Math.Max(max, 1) : max);
			AssertThat(changed).OverrideFailureMessage(label).IsTrue();
		}
	}

	[TestCase]
	public void SetMaxHealthDoesNotReviveAndRepairStaysCapped()
	{
		var model = new DamageModel(100);
		model.Apply(100);
		model.SetMaxHealth(200, MaxHealthPolicy.AddDifference);
		AssertThat(model.IsAlive).IsFalse();
		AssertThat(model.Repair(50)).IsEqual(0);

		var live = new DamageModel(100);
		live.Apply(60);
		live.SetMaxHealth(50, MaxHealthPolicy.KeepAmount);
		AssertThat(live.Repair(100)).IsEqual(10);
		AssertThat(live.CurrentHealth).IsEqual(50);
		AssertThat(live.SetMaxHealth(50, MaxHealthPolicy.KeepRatio)).IsFalse();
	}

	[TestCase]
	public void SetMaxHealthLeavesADownedEntityDownAtZero()
	{
		var model = new DamageModel(100);
		model.SetDownedRules(new DownedRules(10, -1, 2, 0.5f));
		model.Apply(100);
		AssertThat(model.IsDowned).IsTrue();
		model.SetMaxHealth(200, MaxHealthPolicy.AddDifference);
		AssertThat(model.CurrentHealth).IsEqual(0);
		AssertThat(model.IsDowned).IsTrue();
		AssertThat(model.MaxHealth).IsEqual(200);
		// A rescue then reads the new maximum.
		model.StartRescue(new EntityId(9, 1));
		model.TickDowned();
		AssertThat(model.TickDowned()).IsEqual(DownedOutcome.Rescued);
		AssertThat(model.CurrentHealth).IsEqual(100);
	}

	[TestCase]
	public void SetMaxHealthKeepsShieldLayersWithTheirCurrentAmountAndArmor()
	{
		var model = new DamageModel(100, isRepairable: false);
		var armor = new ArmorClassId((ushort)2);
		model.AddLayer(new AbsorptionLayerSpec(7, 30, 5f, 2f) { Armor = armor, Order = 1 });
		model.Apply(20);
		AssertThat(model.FindLayer(7)!.Current).IsEqual(10);
		model.SetMaxHealth(150, MaxHealthPolicy.KeepRatio);
		var layer = model.FindLayer(7)!;
		AssertThat(model.Layers.Count).IsEqual(1);
		AssertThat(layer.Current).IsEqual(10);
		AssertThat(layer.Maximum).IsEqual(30);
		AssertThat(layer.Armor).IsEqual(armor);
		AssertThat(model.CurrentHealth).IsEqual(150);
		AssertThat(model.IsRepairable).IsFalse();
		// The layer still takes the next hit before health.
		var hit = model.Apply(15);
		AssertThat(hit.Absorbed).IsEqual(10);
		AssertThat(model.CurrentHealth).IsEqual(145);
	}

	[TestCase]
	public void BridgeSetMaxHealthKeepsTheLayer()
	{
		var bridge = new DamageModelBridge();
		bridge.configure(100, true);
		AssertThat(bridge.add_layer(new Godot.Collections.Dictionary { ["key"] = 1, ["maximum"] = 30 })).IsTrue();
		bridge.apply_damage(50);
		AssertThat(bridge.get_current_health()).IsEqual(80);
		AssertThat(bridge.set_max_health(200, (int)MaxHealthPolicy.AddDifference)).IsTrue();
		AssertThat(bridge.get_max_health()).IsEqual(200);
		AssertThat(bridge.get_current_health()).IsEqual(180);
		AssertThat((int)bridge.get_layer(1)["current"]).IsEqual(0);
		AssertThat((int)bridge.get_layer(1)["maximum"]).IsEqual(30);
	}

	private static DamageRequest Hit(int amount, EntityId? attacker = null) =>
		new(attacker ?? EntityId.Invalid, Victim, amount, DamageTypeId.Untyped, DamageSourceKind.Attack);
}
