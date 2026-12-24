namespace Cohors.Tests;

using GdUnit4;
using Cohors.Combat;
using Cohors.Core;
using static GdUnit4.Assertions;

/// <summary>M6-01: the damage model (C-16) and the simulation damage path with E-04 events.</summary>
[TestSuite]
[RequireGodotRuntime]
public class DamageModelTest
{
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

	private static DamageRequest Hit(int amount, EntityId? attacker = null) =>
		new(attacker ?? EntityId.Invalid, Victim, amount, DamageTypeId.Untyped, DamageSourceKind.Attack);
}
