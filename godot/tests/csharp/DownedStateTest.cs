namespace Cohors.Tests;

using GdUnit4;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Economy;
using Cohors.Gameplay;
using Cohors.Unlocks;
using static GdUnit4.Assertions;

/// <summary>
/// #455: the downed state between alive and destroyed. Down instead of destroyed, bleed-out, finished off, rescued,
/// an interrupted rescue (continue or restart), two rescuers, destruction exactly once with the kill credited to who
/// put it down, the simulation damage path, population and match rules for a downed unit that does not count, and an
/// unchanged model without the option.
/// </summary>
[TestSuite]
[RequireGodotRuntime]
public class DownedStateTest
{
	private static readonly EntityId Victim = new(1, 1);
	private static readonly EntityId Attacker = new(2, 1);
	private static readonly EntityId Finisher = new(3, 1);
	private static readonly EntityId Medic = new(4, 1);
	private static readonly EntityId Medic2 = new(5, 1);
	private static readonly DamageTypeId Kinetic = new(1);

	private static readonly DownedRules Rules = new(BleedOutTicks: 10, FinishDamage: 5, RescueTicks: 4, RescueHealthShare: 0.25f);

	private static DamageRequest Hit(int amount, EntityId attacker, DamageTypeId type = default,
		DamageSourceKind kind = DamageSourceKind.Attack) => new(attacker, Victim, amount, type, kind);

	private static DamageModel Downable(DownedRules? rules = null)
	{
		var model = new DamageModel(40);
		model.SetDownedRules(rules ?? Rules);
		return model;
	}

	private static DamageModel Down(DownedRules? rules = null)
	{
		var model = Downable(rules);
		var result = model.Apply(Hit(50, Attacker), null);
		AssertThat(result.Downed).IsTrue();
		return model;
	}

	private static int Ticks(DamageModel model, int count)
	{
		for (int i = 1; i <= count; i++)
		{
			var outcome = model.TickDowned();
			if (outcome != DownedOutcome.None)
			{
				return i;
			}
		}
		return -1;
	}

	[TestCase]
	public void ZeroHealthGoesDownInsteadOfDestroyed()
	{
		var model = Downable();
		var result = model.Apply(Hit(50, Attacker), null);
		AssertThat(result.Downed).IsTrue();
		AssertThat(result.Destroyed).IsFalse();
		AssertThat(result.Applied).IsEqual(40);
		AssertThat(result.Overkill).IsEqual(10);
		AssertThat(model.IsAlive).IsTrue();
		AssertThat(model.IsDowned).IsTrue();
		AssertThat(model.CurrentHealth).IsEqual(0);
		AssertThat(model.Downed!.DownedBy).IsEqual(Attacker);
		AssertThat(model.Downed.BleedOutTicksLeft).IsEqual(10);
		AssertThat(model.Repair(10)).IsEqual(0);
	}

	[TestCase]
	public void BleedsOutAfterItsTicksOnce()
	{
		var model = Down();
		AssertThat(Ticks(model, 9)).IsEqual(-1);
		AssertThat(model.Downed!.BleedOutTicksLeft).IsEqual(1);
		AssertThat(model.TickDowned(out var ended)).IsEqual(DownedOutcome.BledOut);
		AssertThat(ended!.DownedBy).IsEqual(Attacker);
		AssertThat(model.IsAlive).IsFalse();
		AssertThat(model.IsDowned).IsFalse();
		AssertThat(model.TickDowned()).IsEqual(DownedOutcome.None);
		AssertThat(model.Apply(Hit(5, Finisher), null).Ignored).IsTrue();
	}

	[TestCase]
	public void LoseDownedDestroysItOnceWithTheKillForWhoPutItDown()
	{
		var model = Down();
		model.SetDownedRules(null);
		AssertThat(model.LoseDowned(out var ended)).IsTrue();
		AssertThat(ended!.DownedBy).IsEqual(Attacker);
		AssertThat(model.IsAlive).IsFalse();
		AssertThat(model.IsDowned).IsFalse();
		AssertThat(model.LoseDowned(out ended)).IsFalse();
		AssertThat(ended).IsNull();
		AssertThat(model.TickDowned()).IsEqual(DownedOutcome.None);
		AssertThat(model.Apply(Hit(5, Finisher), null).Ignored).IsTrue();
		AssertThat(new DamageModel(40).LoseDowned(out _)).IsFalse();
	}

	[TestCase]
	public void NoTimerStaysDownUntilRescued()
	{
		var model = Down(Rules with { BleedOutTicks = 0 });
		AssertThat(Ticks(model, 1000)).IsEqual(-1);
		AssertThat(model.IsDowned).IsTrue();
		AssertThat(model.Downed!.BleedOutTicksLeft).IsEqual(-1);
	}

	[TestCase]
	public void DamageAboveTheLimitFinishesItWithTheKillForWhoPutItDown()
	{
		var model = Down();
		var first = model.Apply(Hit(3, Finisher), null);
		AssertThat(first.Ignored).IsFalse();
		AssertThat(first.DownedDamage).IsEqual(3);
		AssertThat(first.Destroyed).IsFalse();
		var second = model.Apply(Hit(2, Finisher), null);
		AssertThat(second.Destroyed).IsFalse(); // 5 is the limit, not above it
		var last = model.Apply(Hit(1, Finisher), null);
		AssertThat(last.Destroyed).IsTrue();
		AssertThat(last.Applied).IsEqual(0);
		AssertThat(model.IsAlive).IsFalse();
		AssertThat(model.Apply(Hit(10, Finisher), null).Destroyed).IsFalse();
	}

	[TestCase]
	public void ZeroFinishDamageMeansAnyHitAndNegativeMeansNone()
	{
		var anyHit = Down(Rules with { FinishDamage = 0 });
		AssertThat(anyHit.Apply(Hit(1, Finisher), null).Destroyed).IsTrue();
		var immune = Down(Rules with { FinishDamage = -1 });
		AssertThat(immune.Apply(Hit(1000, Finisher), null).Destroyed).IsFalse();
		AssertThat(immune.IsDowned).IsTrue();
	}

	[TestCase]
	public void ARescueStopsTheTimerAndBringsItBackWithItsShare()
	{
		var model = Down();
		Ticks(model, 3);
		AssertThat(model.StartRescue(Medic)).IsTrue();
		AssertThat(model.StartRescue(Medic)).IsFalse();
		AssertThat(model.Downed!.Rescuer).IsEqual(Medic);
		AssertThat(Ticks(model, 3)).IsEqual(-1);
		AssertThat(model.Downed.BleedOutTicksLeft).IsEqual(7);
		AssertThat(model.TickDowned(out var ended)).IsEqual(DownedOutcome.Rescued);
		AssertThat(ended!.Rescuer).IsEqual(Medic);
		AssertThat(model.IsDowned).IsFalse();
		AssertThat(model.CurrentHealth).IsEqual(10);
		// Back to normal: health again, and the next zero puts it down again.
		AssertThat(model.Apply(Hit(10, Finisher), null).Downed).IsTrue();
		AssertThat(model.Downed!.DownedBy).IsEqual(Finisher);
	}

	[TestCase]
	public void RescuedHealthIsAtLeastOneAndAtMostTheMaximum()
	{
		AssertThat((Rules with { RescueHealthShare = 0f }).RescuedHealth(40)).IsEqual(1);
		AssertThat((Rules with { RescueHealthShare = 2f }).RescuedHealth(40)).IsEqual(40);
		AssertThat((Rules with { RescueHealthShare = 0.5f }).RescuedHealth(5)).IsEqual(3);
	}

	[TestCase]
	public void AnInterruptedRescueContinuesOrStartsAgain()
	{
		var keep = Down();
		keep.StartRescue(Medic);
		Ticks(keep, 3);
		AssertThat(keep.StopRescue(Medic)).IsTrue();
		AssertThat(keep.StopRescue(Medic)).IsFalse();
		keep.TickDowned(); // the timer runs again without a rescuer
		AssertThat(keep.Downed!.BleedOutTicksLeft).IsEqual(9);
		keep.StartRescue(Medic);
		AssertThat(keep.TickDowned()).IsEqual(DownedOutcome.Rescued);

		var restart = Down(Rules with { RestartInterrupted = true });
		restart.StartRescue(Medic);
		Ticks(restart, 3);
		restart.StopRescue(Medic);
		AssertThat(restart.Downed!.RescueProgress).IsEqual(0);
		restart.StartRescue(Medic);
		AssertThat(Ticks(restart, 4)).IsEqual(4);
		AssertThat(restart.IsDowned).IsFalse();
	}

	[TestCase]
	public void TwoRescuersShareOneRescueAndTheSecondKeepsItGoing()
	{
		var model = Down(Rules with { RestartInterrupted = true });
		model.StartRescue(Medic);
		model.StartRescue(Medic2);
		AssertThat(model.Downed!.Rescuers.Count).IsEqual(2);
		Ticks(model, 2);
		model.StopRescue(Medic); // the first rescuer was killed
		AssertThat(model.Downed.Rescuer).IsEqual(Medic2);
		AssertThat(model.Downed.RescueProgress).IsEqual(2); // not restarted: someone still works
		Ticks(model, 1);
		AssertThat(model.TickDowned(out var ended)).IsEqual(DownedOutcome.Rescued);
		AssertThat(ended!.Rescuer).IsEqual(Medic2);
	}

	[TestCase]
	public void ARescueNeedsADownedEntityAndAValidRescuer()
	{
		var model = Downable();
		AssertThat(model.StartRescue(Medic)).IsFalse();
		model.Apply(Hit(40, Attacker), null);
		AssertThat(model.StartRescue(EntityId.Invalid)).IsFalse();
		AssertThat(model.StartRescue(Medic)).IsTrue();
	}

	[TestCase]
	public void WithoutRulesHealthAtZeroDestroysAsBefore()
	{
		var model = new DamageModel(40);
		var result = model.Apply(Hit(50, Attacker), null);
		AssertThat(result.Destroyed).IsTrue();
		AssertThat(result.Downed).IsFalse();
		AssertThat(model.IsAlive).IsFalse();
		AssertThat(model.IsDowned).IsFalse();
		AssertThat(model.TickDowned()).IsEqual(DownedOutcome.None);
		AssertThat(model.StartRescue(Medic)).IsFalse();
	}

	// #474 review: clearing the rules while down opts out of the next episode only; the running one still ends.
	[TestCase]
	public void ClearingTheRulesWhileDownStillEndsTheRunningEpisode()
	{
		var model = Down();
		model.SetDownedRules(null);
		AssertThat(Ticks(model, 20)).IsEqual(10);
		AssertThat(model.IsDowned).IsFalse();
		AssertThat(model.IsAlive).IsFalse();

		var system = new DamageSystem();
		system.Register(Victim, 40);
		system.SetDownedRules(Victim, Rules);
		system.Apply(Hit(40, Attacker));
		system.SetDownedRules(Victim, null);
		for (int i = 0; i < 20; i++)
		{
			system.Tick(1f / 30f);
		}
		AssertThat(system.DestroyedEvents.Count).IsEqual(1);
	}

	// #474 review: a rescue never brings an entity back with no health.
	[TestCase]
	public void ARescueWithNoHealthToComeBackWithStaysDown()
	{
		var model = Down();
		model.SetMaxHealth(0, MaxHealthPolicy.KeepAmount);
		AssertThat(model.StartRescue(Medic)).IsTrue();
		AssertThat(Ticks(model, 10)).IsEqual(-1);
		AssertThat(model.IsDowned).IsTrue();
	}

	// #474 review: damage while down saturates instead of wrapping below the finishing limit.
	[TestCase]
	public void HugeHitsWhileDownDoNotWrapBelowTheFinishingLimit()
	{
		var model = Down(new DownedRules(BleedOutTicks: 0, FinishDamage: 2_000_000_000, RescueTicks: 4, RescueHealthShare: 0.25f));
		AssertThat(model.Apply(Hit(1_500_000_000, Finisher), null).Destroyed).IsFalse();
		AssertThat(model.Apply(Hit(1_500_000_000, Finisher), null).Destroyed).IsTrue();
		AssertThat(model.IsDowned).IsFalse();
	}

	[TestCase]
	public void TheSystemReportsDownRescueAndOneDestructionWithTheKillCredit()
	{
		var system = new DamageSystem();
		system.Register(Victim, 40);
		AssertThat(system.SetDownedRules(Victim, Rules)).IsTrue();
		AssertThat(system.SetDownedRules(Medic, Rules)).IsFalse();
		system.Apply(Hit(40, Attacker, Kinetic, DamageSourceKind.Projectile));
		AssertThat(system.DownedEvents.Count).IsEqual(1);
		AssertThat(system.DownedEvents[0]).IsEqual(new EntityDowned(Victim, Attacker, Kinetic, DamageSourceKind.Projectile));
		AssertThat(system.DestroyedEvents.Count).IsEqual(0);
		system.Apply(Hit(3, Finisher));
		AssertThat(system.AppliedEvents.Count).IsEqual(1); // the downing hit only: a downed entity has no health to lose
		system.Apply(Hit(3, Finisher, default, DamageSourceKind.Area));
		AssertThat(system.DestroyedEvents.Count).IsEqual(1);
		AssertThat(system.DestroyedEvents[0]).IsEqual(new EntityDestroyed(Victim, Attacker, Kinetic, DamageSourceKind.Projectile));
		for (int i = 0; i < 20; i++)
		{
			system.Tick(1f / 30f);
		}
		system.Apply(Hit(3, Finisher));
		AssertThat(system.DestroyedEvents.Count).IsEqual(1);
	}

	[TestCase]
	public void TheSystemBleedsOutAndRescuesInTicks()
	{
		var system = new DamageSystem();
		system.Register(Victim, 40);
		system.Register(Medic, 40);
		system.SetDownedRules(Victim, Rules);
		system.SetDownedRules(Medic, Rules);
		system.Apply(Hit(40, Attacker));
		system.Apply(new DamageRequest(Attacker, Medic, 40, default, DamageSourceKind.Attack));
		AssertThat(system.StartRescue(Victim, Medic2)).IsTrue();
		for (int i = 0; i < 10; i++)
		{
			system.Tick(1f / 30f);
		}
		AssertThat(system.RescuedEvents.Count).IsEqual(1);
		AssertThat(system.RescuedEvents[0]).IsEqual(new EntityRescued(Victim, Medic2, 10));
		AssertThat(system.DestroyedEvents.Count).IsEqual(1);
		AssertThat(system.DestroyedEvents[0].Entity).IsEqual(Medic);
		AssertThat(system.DestroyedEvents[0].Killer).IsEqual(Attacker);
		system.ClearEvents();
		AssertThat(system.DownedEvents.Count).IsEqual(0);
		AssertThat(system.RescuedEvents.Count).IsEqual(0);
	}

	[TestCase]
	public void ReplaysRepeat()
	{
		string Run()
		{
			var system = new DamageSystem();
			for (uint i = 1; i <= 6; i++)
			{
				system.Register(new EntityId(i, 1), 20);
				system.SetDownedRules(new EntityId(i, 1), Rules with { BleedOutTicks = (int)i * 2 });
				system.Apply(new DamageRequest(Attacker, new EntityId(i, 1), 25, default, DamageSourceKind.Attack));
			}
			system.StartRescue(new EntityId(6, 1), Medic);
			var log = new System.Text.StringBuilder();
			for (int t = 0; t < 15; t++)
			{
				system.Tick(1f / 30f);
				foreach (var e in system.DestroyedEvents)
				{
					log.Append($"{t}:d{e.Entity.Index};");
				}
				foreach (var e in system.RescuedEvents)
				{
					log.Append($"{t}:r{e.Entity.Index};");
				}
				system.ClearEvents();
			}
			return log.ToString();
		}
		var first = Run();
		AssertThat(first).IsEqual(Run());
		AssertThat(first).IsEqual("1:d1;3:d2;3:r6;5:d3;7:d4;9:d5;");
	}

	[TestCase]
	public void PopulationLeavesOutAnUncountedEntityAndRemovesItOnce()
	{
		var ledger = new PopulationLedger();
		ledger.Add(new EntityId(10, 1), 0, 10, 0);
		ledger.Add(Victim, 0, 0, 3);
		AssertThat(ledger.Used(0)).IsEqual(3);
		AssertThat(ledger.SetCounted(Victim, false)).IsTrue();
		AssertThat(ledger.IsCounted(Victim)).IsFalse();
		AssertThat(ledger.Used(0)).IsEqual(0);
		AssertThat(ledger.SetCounted(Victim, false)).IsTrue();
		AssertThat(ledger.Used(0)).IsEqual(0);
		AssertThat(ledger.SetCounted(Victim, true)).IsTrue();
		AssertThat(ledger.Used(0)).IsEqual(3);
		ledger.SetCounted(Victim, false);
		AssertThat(ledger.Remove(Victim)).IsTrue();
		AssertThat(ledger.Used(0)).IsEqual(0);
		AssertThat(ledger.SetCounted(Victim, true)).IsFalse();
	}

	[TestCase]
	public void MatchRulesCountADownedEntityAsLostUntilItIsRescued()
	{
		var rules = new MatchRules();
		var a = new TeamId(0);
		var b = new TeamId(1);
		rules.AddTeam(a, 0, AllEntitiesDestroyed.Instance);
		rules.AddTeam(b, 1, AllEntitiesDestroyed.Instance);
		rules.AddEntity(Victim, a);
		rules.AddEntity(Medic, a);
		rules.AddEntity(Attacker, b);
		AssertThat(rules.ReportDowned(Victim)).IsTrue();
		AssertThat(rules.Commit(1)).IsFalse();
		AssertThat(rules.Alive(a)).IsEqual(1);
		AssertThat(rules.Lost(a)).IsEqual(1);
		AssertThat(rules.ReportRescued(Victim)).IsTrue();
		rules.Commit(2);
		AssertThat(rules.Alive(a)).IsEqual(2);
		AssertThat(rules.Lost(a)).IsEqual(0);
		// Down again, then destroyed: counted once.
		rules.ReportDowned(Victim);
		rules.Commit(3);
		rules.ReportDestroyed(Victim);
		rules.Commit(4);
		AssertThat(rules.Lost(a)).IsEqual(1);
		AssertThat(rules.ReportDowned(Victim)).IsFalse();
		// The last unit going down defeats the team.
		rules.ReportDowned(Medic);
		AssertThat(rules.Commit(5)).IsTrue();
		AssertThat(rules.IsDefeated(a)).IsTrue();
		AssertThat(rules.Result!.Alliance).IsEqual(1);
	}
}
