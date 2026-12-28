namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using GdUnit4;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Gameplay;
using Cohors.Movement;
using static GdUnit4.Assertions;

/// <summary>M10-02: the tick-owned ability runtime (extends C-19).</summary>
[TestSuite]
[RequireGodotRuntime]
public class AbilityRuntimeTest
{
	// #528: keep the C# scripts loaded so the finalizer never tears one down while a test registers it.
	[Before]
	public void KeepCSharpScripts() => CSharpScriptPins.KeepAll();

	private static readonly EntityId Owner = new(1, 1);
	private static readonly EntityId Other = new(2, 1);
	private static readonly EntityId Enemy = new(9, 1);
	private static readonly EntityId Friend = new(8, 1);
	private static readonly EntityId Player = new(100, 1);

	private sealed class Targets : ITargetSource
	{
		public readonly Dictionary<EntityId, TargetState> States = new();
		public bool TryGetTarget(EntityId id, out TargetState state) => States.TryGetValue(id, out state);
	}

	private sealed class Handler : IAbilityHandler
	{
		public readonly List<AbilityExecution> Runs = new();
		public bool Throw;
		public string? Reject;
		public int Granted;
		public int Revoked;
		public AbilityHandlerResult Execute(in AbilityExecution e)
		{
			Runs.Add(e);
			if (Throw)
			{
				throw new InvalidOperationException("boom");
			}
			return Reject != null ? AbilityHandlerResult.Reject(Reject) : AbilityHandlerResult.Ok("payload");
		}
		public void Grant(AbilitySpec spec, EntityId owner) => Granted++;
		public void Revoke(AbilitySpec spec, EntityId owner) => Revoked++;
	}

	private sealed class Gold : IAbilityCostPolicy
	{
		public int Balance = 100;
		public int Reserved;
		public int Committed;
		public bool FailCommit;
		private readonly Dictionary<long, int> _open = new();
		private long _next;
		public bool TryReserve(EntityId owner, AbilitySpec spec, out long reservation)
		{
			var cost = (int)spec.Cost!;
			reservation = 0;
			if (Balance - Reserved < cost)
			{
				return false;
			}
			Reserved += cost;
			reservation = ++_next;
			_open[reservation] = cost;
			return true;
		}
		public void Commit(long reservation)
		{
			if (FailCommit)
			{
				throw new InvalidOperationException("ledger down");
			}
			Balance -= _open[reservation];
			Reserved -= _open[reservation];
			Committed++;
			_open.Remove(reservation);
		}
		public void Release(long reservation)
		{
			Reserved -= _open[reservation];
			_open.Remove(reservation);
		}
	}

	private static Targets World()
	{
		var t = new Targets();
		t.States[Owner] = new TargetState(new Vec2(0, 0), 0, 0, true);
		t.States[Other] = new TargetState(new Vec2(0, 0), 0, 0, true);
		t.States[Enemy] = new TargetState(new Vec2(3, 4), 0, 1, true);
		t.States[Friend] = new TargetState(new Vec2(1, 1), 0, 0, true);
		return t;
	}

	private static AbilitySpec Spec(string id = "a", AbilityTargetKind kind = AbilityTargetKind.Entity, int cooldown = 0, float range = 10f,
		int cast = 0, int charges = 0, int recharge = 0, object? cost = null, AbilityTargetRule rule = AbilityTargetRule.Hostile) =>
		new()
		{
			Id = id, TargetKind = kind, CooldownTicks = cooldown, Range = range, CastTicks = cast, MaxCharges = charges,
			ChargeRechargeTicks = recharge, Cost = cost, TargetRule = rule,
		};

	private static (AbilityRuntime Rt, Handler H, int Slot) Make(AbilitySpec spec, Targets? t = null, IAbilityCostPolicy? costs = null, EntityId? owner = null)
	{
		var rt = new AbilityRuntime(t ?? World(), null, costs);
		var h = new Handler();
		rt.Register(spec, h);
		return (rt, h, rt.Grant(owner ?? Owner, spec.Id));
	}

	private static AbilityOutcome Last(AbilityRuntime rt) => rt.Results[^1].Outcome;

	[TestCase]
	public void RequestsAreStagedUntilTheTickAndRunOnce()
	{
		var (rt, h, slot) = Make(Spec());
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		AssertThat(h.Runs.Count).IsEqual(0);
		AssertThat(rt.PendingRequests).IsEqual(1);
		rt.Tick(1);
		AssertThat(h.Runs.Count).IsEqual(1);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.Succeeded);
		AssertThat(rt.Results[0].Payload).IsEqual("payload");
		rt.Tick(2);
		AssertThat(h.Runs.Count).IsEqual(1);
	}

	[TestCase]
	public void InvalidTargetsFailWithoutCooldownCostOrHandler()
	{
		var gold = new Gold();
		var t = World();
		var (rt, h, slot) = Make(Spec(cooldown: 5, range: 5f, cost: 10), t, gold);
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Friend));
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(new EntityId(77, 1)));
		rt.Submit(Owner, slot, AbilityTarget.None);
		rt.Tick(1);
		t.States[Enemy] = new TargetState(new Vec2(3, 4), 0, 1, false);
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(2);
		t.States[Enemy] = new TargetState(new Vec2(30, 40), 0, 1, true);
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(3);
		var got = new List<AbilityOutcome>();
		foreach (var r in rt.Results)
		{
			got.Add(r.Outcome);
		}
		AssertThat(got).IsEqual(new List<AbilityOutcome>
		{
			AbilityOutcome.InvalidTarget, AbilityOutcome.TargetMissing, AbilityOutcome.TargetKindMismatch,
			AbilityOutcome.TargetDead, AbilityOutcome.OutOfRange,
		});
		AssertThat(h.Runs.Count).IsEqual(0);
		AssertThat(rt.CooldownRemaining(Owner, slot)).IsEqual(0);
		AssertThat(gold.Balance).IsEqual(100);
		AssertThat(gold.Reserved).IsEqual(0);
	}

	[TestCase]
	public void RangeBoundaryIsInclusiveAndNonPositiveRangeIsUnlimited()
	{
		var (rt, _, slot) = Make(Spec(range: 5f));
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(1);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.Succeeded);
		var (rt2, _, s2) = Make(Spec(kind: AbilityTargetKind.GroundPoint, range: 0f));
		rt2.Submit(Owner, s2, AbilityTarget.ForPoint(new Vec2(1000, 1000)));
		rt2.Tick(1);
		AssertThat(Last(rt2)).IsEqual(AbilityOutcome.Succeeded);
		var (rt3, _, s3) = Make(Spec(kind: AbilityTargetKind.GroundPoint, range: 5f));
		rt3.Submit(Owner, s3, AbilityTarget.ForPoint(new Vec2(3, 4.1f)));
		rt3.Tick(1);
		AssertThat(Last(rt3)).IsEqual(AbilityOutcome.OutOfRange);
	}

	[TestCase]
	public void SelfAndNoneTargetsResolveWithoutAnOwnerPosition()
	{
		var t = World();
		t.States.Remove(Owner);
		var rt = new AbilityRuntime(t);
		var h = new Handler();
		rt.Register(Spec("self", AbilityTargetKind.Self), h);
		rt.Register(Spec("none", AbilityTargetKind.None), h);
		var a = rt.Grant(Owner, "self");
		var b = rt.Grant(Owner, "none");
		rt.Submit(Owner, a, AbilityTarget.Self);
		rt.Submit(Owner, b, AbilityTarget.None);
		rt.Tick(1);
		AssertThat(h.Runs.Count).IsEqual(2);
		AssertThat(h.Runs[0].Target.Entity == Owner).IsTrue();
	}

	[TestCase]
	public void CooldownCountsTicksAndBoundaryIsExact()
	{
		var (rt, h, slot) = Make(Spec(cooldown: 3));
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(10);
		for (long tick = 11; tick <= 12; tick++)
		{
			rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
			rt.Tick(tick);
			AssertThat(Last(rt)).IsEqual(AbilityOutcome.OnCooldown);
		}
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(13);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.Succeeded);
		AssertThat(h.Runs.Count).IsEqual(2);
	}

	[TestCase]
	public void SecondsConvertToTicksRoundingUp()
	{
		AssertThat(AbilitySpec.SecondsToTicks(0.5f, 20)).IsEqual(10);
		AssertThat(AbilitySpec.SecondsToTicks(0.51f, 20)).IsEqual(11);
		AssertThat(AbilitySpec.SecondsToTicks(0f, 20)).IsEqual(0);
		AssertThat(AbilitySpec.SecondsToTicks(2f, 30)).IsEqual(60);
	}

	[TestCase]
	public void ChargesRechargeOnTicksAndRunOutWithoutCooldown()
	{
		var (rt, h, slot) = Make(Spec(charges: 2, recharge: 4));
		for (var i = 0; i < 3; i++)
		{
			rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		}
		rt.Tick(1);
		AssertThat(rt.Results[0].Outcome).IsEqual(AbilityOutcome.Succeeded);
		AssertThat(rt.Results[1].Outcome).IsEqual(AbilityOutcome.Succeeded);
		AssertThat(rt.Results[2].Outcome).IsEqual(AbilityOutcome.NoCharges);
		AssertThat(rt.Charges(Owner, slot)).IsEqual(0);
		rt.Tick(2);
		rt.Tick(3);
		rt.Tick(4);
		AssertThat(rt.Charges(Owner, slot)).IsEqual(0);
		rt.Tick(5);
		AssertThat(rt.Charges(Owner, slot)).IsEqual(1);
		for (long tick = 6; tick <= 9; tick++)
		{
			rt.Tick(tick);
		}
		AssertThat(rt.Charges(Owner, slot)).IsEqual(2);
		AssertThat(h.Runs.Count).IsEqual(2);
	}

	[TestCase]
	public void SameTickCompetingActivationsResolveBySubmissionOrder()
	{
		var gold = new Gold { Balance = 10 };
		var rt = new AbilityRuntime(World(), null, gold);
		var h = new Handler();
		rt.Register(Spec(cost: 10), h);
		var s1 = rt.Grant(Owner, "a");
		var s2 = rt.Grant(Other, "a");
		rt.Submit(Other, s2, AbilityTarget.ForEntity(Enemy));
		rt.Submit(Owner, s1, AbilityTarget.ForEntity(Enemy));
		rt.Tick(1);
		AssertThat(rt.Results[0].Owner == Other && rt.Results[0].Outcome == AbilityOutcome.Succeeded).IsTrue();
		AssertThat(rt.Results[1].Owner == Owner && rt.Results[1].Outcome == AbilityOutcome.CostRejected).IsTrue();
		AssertThat(gold.Balance).IsEqual(0);
		AssertThat(rt.Results[0].Sequence < rt.Results[1].Sequence).IsTrue();
	}

	[TestCase]
	public void DuplicateRequestsForOneSlotLaterOneMeetsTheCooldown()
	{
		var (rt, h, slot) = Make(Spec(cooldown: 2));
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(1);
		AssertThat(rt.Results[0].Outcome).IsEqual(AbilityOutcome.Succeeded);
		AssertThat(rt.Results[1].Outcome).IsEqual(AbilityOutcome.OnCooldown);
		AssertThat(h.Runs.Count).IsEqual(1);
	}

	[TestCase]
	public void CostIsCommittedOnSuccessAndReleasedOnHandlerRejectOrThrow()
	{
		var gold = new Gold();
		var (rt, h, slot) = Make(Spec(cost: 30, cooldown: 4), costs: gold);
		h.Reject = "nope";
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(1);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.HandlerRejected);
		AssertThat(rt.Results[0].Reason).IsEqual("nope");
		h.Reject = null;
		h.Throw = true;
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(2);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.HandlerFailed);
		AssertThat(rt.Results[1].Reason.Contains("boom")).IsTrue();
		AssertThat(gold.Balance).IsEqual(100);
		AssertThat(gold.Reserved).IsEqual(0);
		AssertThat(rt.CooldownRemaining(Owner, slot)).IsEqual(0);
		h.Throw = false;
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(3);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.Succeeded);
		AssertThat(gold.Balance).IsEqual(70);
		AssertThat(rt.CooldownRemaining(Owner, slot)).IsEqual(4);
	}

	[TestCase]
	public void CostCommitFailureAfterTheEffectStillSpendsCooldownAndCharge()
	{
		var gold = new Gold { FailCommit = true };
		var (rt, h, slot) = Make(Spec(cost: 30, cooldown: 4, charges: 2, recharge: 5), costs: gold);
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(1);
		AssertThat(h.Runs.Count).IsEqual(1);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.HandlerFailed);
		AssertThat(rt.Results[0].Reason.Contains("cost_commit_failed")).IsTrue();
		AssertThat(rt.CooldownRemaining(Owner, slot)).IsEqual(4);
		AssertThat(rt.Charges(Owner, slot)).IsEqual(1);
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(2);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.OnCooldown);
		AssertThat(h.Runs.Count).IsEqual(1);
	}

	private static List<AbilityResult> Script()
	{
		var gold = new Gold();
		var rt = new AbilityRuntime(World(), null, gold);
		var bolt = Spec("bolt", cooldown: 2, charges: 2, recharge: 3, cost: 10);
		var slow = Spec("slow", cast: 2, cost: 20);
		rt.Register(bolt, new Handler());
		rt.Register(slow, new Handler());
		var b = rt.Grant(Owner, "bolt");
		var s = rt.Grant(Owner, "slow");
		var b2 = rt.Grant(Other, "bolt");
		var s2 = rt.Grant(Other, "slow");
		rt.Submit(Owner, b, AbilityTarget.ForEntity(Enemy));
		rt.Submit(Other, b2, AbilityTarget.ForEntity(Enemy));
		rt.Submit(Owner, b, AbilityTarget.ForEntity(Enemy));
		rt.Tick(1);
		rt.Submit(Owner, s, AbilityTarget.ForEntity(Enemy));
		rt.Submit(Other, s2, AbilityTarget.ForEntity(Enemy));
		var dropped = rt.Submit(Owner, b, AbilityTarget.ForEntity(Enemy));
		rt.CancelRequest(dropped);
		rt.Tick(2);
		rt.Interrupt(Other, "stun");
		rt.Submit(Owner, b, AbilityTarget.ForEntity(Enemy));
		rt.Tick(3);
		rt.Cancel(Owner);
		rt.Submit(Owner, s, AbilityTarget.ForEntity(Enemy));
		rt.Tick(4);
		rt.Submit(Owner, b, AbilityTarget.ForEntity(Enemy));
		rt.Tick(5);
		rt.Tick(6);
		rt.Submit(Owner, b, AbilityTarget.ForEntity(Enemy));
		rt.Tick(7);
		rt.Tick(8);
		return new List<AbilityResult>(rt.Results);
	}

	[TestCase]
	public void ScriptedReplayProducesIdenticalResults()
	{
		var first = Script();
		var second = Script();
		AssertThat(first.Count > 5).IsTrue();
		AssertThat(first.Exists(r => r.Outcome == AbilityOutcome.Interrupted)).IsTrue();
		AssertThat(first.Exists(r => r.Outcome == AbilityOutcome.Cancelled)).IsTrue();
		AssertThat(first.Count).IsEqual(second.Count);
		for (var i = 0; i < first.Count; i++)
		{
			AssertThat(first[i]).IsEqual(second[i]);
		}
	}

	[TestCase]
	public void CastCompletesAfterDelayAndHoldsTheReservation()
	{
		var gold = new Gold();
		var (rt, h, slot) = Make(Spec(cast: 2, cost: 40, cooldown: 3), costs: gold);
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(1);
		AssertThat(rt.IsCasting(Owner)).IsTrue();
		AssertThat(gold.Reserved).IsEqual(40);
		AssertThat(rt.Results.Count).IsEqual(0);
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(2);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.Busy);
		rt.Tick(3);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.Succeeded);
		AssertThat(rt.IsCasting(Owner)).IsFalse();
		AssertThat(gold.Balance).IsEqual(60);
		AssertThat(h.Runs[0].Tick).IsEqual(3L);
	}

	[TestCase]
	public void CancelAndInterruptReleaseCostAndStartNoCooldown()
	{
		var gold = new Gold();
		var (rt, h, slot) = Make(Spec(cast: 3, cost: 40, cooldown: 9), costs: gold);
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(1);
		AssertThat(rt.Cancel(Owner)).IsTrue();
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.Cancelled);
		AssertThat(rt.Cancel(Owner)).IsFalse();
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(2);
		AssertThat(rt.Interrupt(Owner, "stun")).IsTrue();
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.Interrupted);
		AssertThat(rt.Results[^1].Reason).IsEqual("stun");
		rt.Tick(10);
		AssertThat(gold.Reserved).IsEqual(0);
		AssertThat(gold.Balance).IsEqual(100);
		AssertThat(rt.CooldownRemaining(Owner, slot)).IsEqual(0);
		AssertThat(h.Runs.Count).IsEqual(0);
	}

	[TestCase]
	public void CancelRequestDropsAStagedActivation()
	{
		var (rt, h, slot) = Make(Spec());
		var seq = rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		AssertThat(rt.CancelRequest(seq)).IsTrue();
		AssertThat(rt.CancelRequest(seq)).IsFalse();
		rt.Tick(1);
		AssertThat(h.Runs.Count).IsEqual(0);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.Cancelled);
	}

	[TestCase]
	public void TargetGoingAwayDuringCastInvalidatesItAndReleasesCost()
	{
		var t = World();
		var gold = new Gold();
		var (rt, h, slot) = Make(Spec(cast: 2, cost: 40), t, gold);
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(1);
		t.States.Remove(Enemy);
		rt.Tick(2);
		rt.Tick(3);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.TargetInvalidated);
		AssertThat(gold.Balance).IsEqual(100);
		AssertThat(gold.Reserved).IsEqual(0);
		AssertThat(h.Runs.Count).IsEqual(0);
	}

	[TestCase]
	public void OwnerRemovalEndsCastAndStagedRequestsExplicitly()
	{
		var gold = new Gold();
		var (rt, h, slot) = Make(Spec(cast: 2, cost: 40), costs: gold);
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(1);
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		AssertThat(rt.RemoveOwner(Owner)).IsTrue();
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.OwnerDestroyed);
		rt.Tick(2);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.OwnerDestroyed);
		AssertThat(rt.Results.Count).IsEqual(2);
		AssertThat(gold.Reserved).IsEqual(0);
		AssertThat(h.Runs.Count).IsEqual(0);
	}

	[TestCase]
	public void DeadOwnerAndTargetAreRefusedAtTheTickBoundary()
	{
		var t = World();
		var (rt, h, slot) = Make(Spec(), t);
		t.States[Owner] = new TargetState(new Vec2(0, 0), 0, 0, false);
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(1);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.OwnerDestroyed);
		AssertThat(h.Runs.Count).IsEqual(0);
	}

	[TestCase]
	public void InvalidSlotPassiveAndAvailabilityAreExplicit()
	{
		var rt = new AbilityRuntime(World());
		var h = new Handler();
		rt.Register(Spec("p") with { Passive = true }, h);
		rt.Register(Spec("a"), h);
		var p = rt.Grant(Owner, "p");
		var a = rt.Grant(Owner, "a");
		rt.Submit(Owner, 7, AbilityTarget.None);
		rt.Submit(Owner, p, AbilityTarget.None);
		rt.Availability = (_, spec) => spec.Id != "a";
		rt.Submit(Owner, a, AbilityTarget.ForEntity(Enemy));
		rt.Tick(1);
		AssertThat(rt.Results[0].Outcome).IsEqual(AbilityOutcome.InvalidSlot);
		AssertThat(rt.Results[1].Outcome).IsEqual(AbilityOutcome.Passive);
		AssertThat(rt.Results[2].Outcome).IsEqual(AbilityOutcome.Unavailable);
		AssertThat(h.Runs.Count).IsEqual(0);
	}

	[TestCase]
	public void PassiveAppliesOnGrantAndRevokesOnRevokeOrOwnerRemoval()
	{
		var rt = new AbilityRuntime(World());
		var h = new Handler();
		rt.Register(Spec("p") with { Passive = true }, h);
		var p = rt.Grant(Owner, "p");
		AssertThat(h.Granted).IsEqual(1);
		AssertThat(rt.Revoke(Owner, p)).IsTrue();
		AssertThat(h.Revoked).IsEqual(1);
		rt.Grant(Other, "p");
		rt.RemoveOwner(Other);
		AssertThat(h.Revoked).IsEqual(2);
	}

	[TestCase]
	public void DuplicateSlotsNeedExplicitPermission()
	{
		var rt = new AbilityRuntime(World());
		rt.Register(Spec(), new Handler());
		AssertThat(rt.Grant(Owner, "a")).IsEqual(0);
		AssertThat(rt.Grant(Owner, "a")).IsEqual(-1);
		AssertThat(rt.Grant(Owner, "a", allowDuplicate: true)).IsEqual(1);
		AssertThat(rt.Grant(Owner, "missing")).IsEqual(-1);
		AssertThat(rt.Register(Spec(), new Handler())).IsFalse();
		AssertThat(rt.Register(Spec("c", charges: 2, recharge: 0), new Handler())).IsFalse();
	}

	[TestCase]
	public void PlayerLevelAbilityNeedsNoPositionAndSpendsThroughTheCostSeam()
	{
		var gold = new Gold();
		var rt = new AbilityRuntime(World(), null, gold);
		var h = new Handler();
		rt.Register(Spec("scan", AbilityTargetKind.GroundPoint, cooldown: 2, range: 0f, cost: 25), h);
		var slot = rt.Grant(Player, "scan");
		rt.Submit(Player, slot, AbilityTarget.ForPoint(new Vec2(500, 500)));
		rt.Tick(1);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.Succeeded);
		AssertThat(gold.Balance).IsEqual(75);
	}

	[TestCase]
	public void RuntimeMatchesTheLegacyAbilityChecks()
	{
		var def = new AbilityDefinition { Id = "bolt", CooldownSeconds = 2f, Range = 5f, TargetRule = AbilityTargetRule.Hostile, Amount = 3 };
		var damage = new DamageSystem();
		damage.Register(Enemy, 10);
		var t = World();
		var rt = new AbilityRuntime(t);
		var spec = AbilitySpec.FromDefinition(def, 1);
		AssertThat(spec.CooldownTicks).IsEqual(2);
		rt.Register(spec, new AbilityEffectHandler(new DamageBoltEffect(), damage));
		var slot = rt.Grant(Owner, "bolt");
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(1);
		AssertThat(rt.Results[0].Outcome).IsEqual(AbilityOutcome.Succeeded);
		AssertThat(rt.Results[1].Outcome).IsEqual(AbilityOutcome.OnCooldown);
		damage.TryGetModel(Enemy, out var model);
		AssertThat(model.CurrentHealth).IsEqual(7);
		rt.Tick(2);
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Enemy));
		rt.Tick(3);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.Succeeded);
		AssertThat(model.CurrentHealth).IsEqual(4);
		rt.Tick(4);
		rt.Submit(Owner, slot, AbilityTarget.ForEntity(Friend));
		rt.Tick(5);
		AssertThat(Last(rt)).IsEqual(AbilityOutcome.InvalidTarget);
	}
}
