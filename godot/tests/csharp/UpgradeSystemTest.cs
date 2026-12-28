namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using Cohors.Attributes;
using Cohors.Core;
using Cohors.Economy;
using Cohors.Production;
using Cohors.Requirements;
using Cohors.Unlocks;
using Cohors.Upgrades;
using static GdUnit4.Assertions;

/// <summary>M10-07: transactional upgrade application over a fake economy, the M10-01 attribute set and a C-18 queue.</summary>
[TestSuite]
[RequireGodotRuntime]
public class UpgradeSystemTest
{
	// #528: keep the C# scripts loaded so the finalizer never tears one down while a test registers it.
	[Before]
	public void KeepCSharpScripts() => CSharpScriptPins.KeepAll();

	private static readonly AttributeId Damage = new(0);
	private static readonly EntityId A = new(1, 1);
	private static readonly EntityId B = new(2, 1);
	private static readonly TeamId Red = new(1);
	private static readonly TeamId Blue = new(2);
	private static readonly UpgradeId Sharp = new("sharp");
	private static readonly UpgradeId Rapid = new("rapid");
	private static readonly UpgradeId Forge = new("forge");
	private static readonly UpgradeId Alt = new("alt");
	private static readonly UpgradeId Faster = new("faster");

	/// <summary>Holds amounts against one balance per team; the framework only sees reserve/commit/release.</summary>
	private sealed class FakeEconomy : IUpgradeEconomy
	{
		public readonly Dictionary<TeamId, long> Balance = new();
		public readonly Dictionary<long, (TeamId Team, long Amount)> Holds = new();
		public bool RefuseCommit;
		public int Commits;
		public int Releases;
		private long _next;

		public bool TryReserve(TeamId team, IReadOnlyList<UpgradeCostLine> cost, out long reservation)
		{
			var amount = cost.Sum(l => l.Amount);
			Balance.TryGetValue(team, out var have);
			if (have < amount) { reservation = 0; return false; }
			Balance[team] = have - amount;
			reservation = ++_next;
			Holds[reservation] = (team, amount);
			return true;
		}

		public bool Commit(long reservation)
		{
			if (RefuseCommit) { return false; }
			Holds.Remove(reservation);
			Commits++;
			return true;
		}

		public void Release(long reservation)
		{
			var hold = Holds[reservation];
			Holds.Remove(reservation);
			Balance[hold.Team] += hold.Amount;
			Releases++;
		}
	}

	private sealed class Capability : IUpgradeCapabilityEffect
	{
		public bool Succeed = true;
		public bool Throw;
		public int Installed;
		public int Removed;

		public bool Install(in UpgradeInstall install)
		{
			Installed++;
			if (Throw) { throw new InvalidOperationException("boom"); }
			return Succeed;
		}

		public void Remove(in UpgradeInstall install) => Removed++;
	}

	private sealed class Rig
	{
		public readonly AttributeSet Attributes;
		public readonly FakeEconomy Economy = new();
		public readonly List<UpgradeEvent> Events = new();
		public UpgradeSystem System = null!;

		public Rig(IEnumerable<UpgradeDefinition> defs, Func<TeamId, EntityId, bool>? valid = null,
			UnlockState? unlocks = null, IRequirementGate? gate = null, Func<TeamId, RequirementContext?>? context = null,
			Func<EntityId, string>? kindOf = null)
		{
			AssertThat(AttributeRegistry.TryCreate(
				new[] { new AttributeDefinition(Damage, "damage", "hp", 10f, 0f, 500f) }, out var registry, out _))
				.IsEqual(AttributeError.None);
			Attributes = new AttributeSet(registry!);
			Economy.Balance[Red] = 100;
			Economy.Balance[Blue] = 100;
			System = new UpgradeSystem(defs, Attributes, Economy, valid, (in UpgradeEvent e) => Events.Add(e), unlocks, gate, context, kindOf);
			Attributes.SetBase(A, Damage, 10f);
			Attributes.SetBase(B, Damage, 10f);
		}

		public UpgradeResult Run(UpgradeRequest request, ulong tick = 1)
		{
			System.Submit(request);
			return System.Step(tick)[0];
		}

		public float DamageOf(EntityId e)
		{
			AssertThat(Attributes.Evaluate(e, Damage, out var v)).IsTrue();
			return v;
		}
	}

	private static UpgradeDefinition Sharpen(ulong revision = 1, long cost = 30, UpgradeRepeatPolicy repeat = UpgradeRepeatPolicy.OneTime,
		int cap = 0, string group = "", bool revocable = false, IEnumerable<IUpgradeCapabilityEffect>? caps = null, UpgradeId? id = null,
		UnlockId unlock = default, string requirement = "") =>
		new(id ?? Sharp, revision, 7, UpgradeScope.ExistingEntities, repeat, cap, group, revocable,
			new[] { new UpgradeCostLine("any", cost) },
			new[] { new UpgradeModifier(Damage, ModifierOp.Add, 5f) }, null, caps, unlock, requirement);

	private static UpgradeRequest Apply(UpgradeId id, TeamId team, params EntityId[] targets) =>
		UpgradeRequest.Applying(team, id, UpgradeScope.ExistingEntities, targets);

	// ---- rejected requests do not mutate ----------------------------------------------------------

	private static void AssertUntouched(Rig rig, UpgradeResult result, UpgradeStatus expected, long balance = 100)
	{
		AssertThat(result.Status).IsEqual(expected);
		AssertThat(result.Changed).IsFalse();
		AssertThat(rig.Attributes.ModifierCount).IsEqual(0);
		AssertThat(rig.DamageOf(A)).IsEqual(10f);
		AssertThat(rig.Economy.Balance[Red]).IsEqual(balance);
		AssertThat(rig.Economy.Holds.Count).IsEqual(0);
		AssertThat(rig.Economy.Commits).IsEqual(0);
		AssertThat(rig.System.ApplicationCount(Red, Sharp)).IsEqual(0);
		AssertThat(rig.Events.Count).IsEqual(0);
	}

	[TestCase]
	public void UnaffordableRequestDoesNotMutate()
	{
		var rig = new Rig(new[] { Sharpen(cost: 500) });
		AssertUntouched(rig, rig.Run(Apply(Sharp, Red, A)), UpgradeStatus.Unaffordable);
	}

	[TestCase]
	public void StaleRevisionAndUnknownUpgradeDoNotMutate()
	{
		var rig = new Rig(new[] { Sharpen(revision: 3) });
		var stale = UpgradeRequest.Applying(Red, Sharp, UpgradeScope.ExistingEntities, new[] { A }, 2);
		var result = rig.Run(stale);
		AssertUntouched(rig, result, UpgradeStatus.StaleRevision);
		AssertThat(result.Detail).Contains("3");
		AssertUntouched(rig, rig.Run(Apply(new UpgradeId("nope"), Red, A)), UpgradeStatus.UnknownUpgrade);
		AssertThat(rig.Run(UpgradeRequest.Applying(Red, Sharp, UpgradeScope.ExistingEntities, new[] { A }, 3)).Status).IsEqual(UpgradeStatus.Applied);
	}

	[TestCase]
	public void InvalidTargetsDoNotMutate()
	{
		var rig = new Rig(new[] { Sharpen() }, (team, e) => e != B);
		AssertUntouched(rig, rig.Run(Apply(Sharp, Red)), UpgradeStatus.InvalidTarget);                       // none named
		AssertUntouched(rig, rig.Run(Apply(Sharp, Red, A, EntityId.Invalid)), UpgradeStatus.InvalidTarget);   // invalid id
		AssertUntouched(rig, rig.Run(Apply(Sharp, Red, A, A)), UpgradeStatus.InvalidTarget);                  // duplicate
		AssertUntouched(rig, rig.Run(Apply(Sharp, Red, A, B)), UpgradeStatus.InvalidTarget);                  // adapter refuses B
		var future = UpgradeRequest.Applying(Red, Sharp, UpgradeScope.FutureProduction, new[] { A });
		AssertUntouched(rig, rig.Run(future), UpgradeStatus.UnsupportedScope);                                  // scope not offered
		var none = UpgradeRequest.Applying(Red, Sharp, UpgradeScope.None, null);
		AssertUntouched(rig, rig.Run(none), UpgradeStatus.UnsupportedScope);
	}

	// ---- atomic cost + effects ---------------------------------------------------------------------

	[TestCase]
	public void ApplyingCommitsCostAndEffectsTogetherAndEmitsOneEvent()
	{
		var rig = new Rig(new[] { Sharpen() });
		var result = rig.Run(Apply(Sharp, Red, A, B), tick: 9);
		AssertThat(result.Status).IsEqual(UpgradeStatus.Applied);
		AssertThat(rig.DamageOf(A)).IsEqual(15f);
		AssertThat(rig.DamageOf(B)).IsEqual(15f);
		AssertThat(rig.Economy.Balance[Red]).IsEqual(70);
		AssertThat(rig.Economy.Commits).IsEqual(1);
		AssertThat(rig.Economy.Holds.Count).IsEqual(0);
		AssertThat(rig.Events.Count).IsEqual(1);
		AssertThat(rig.Events[0]).IsEqual(new UpgradeEvent(1, 9, Red, Sharp, true, 1, UpgradeScope.ExistingEntities));
		AssertThat(rig.Economy.Balance[Blue]).IsEqual(100);
	}

	[TestCase]
	public void PaidRequestAppliesWithoutTouchingTheEconomy()
	{
		var rig = new Rig(new[] { Sharpen(cost: 500) });
		var paid = Apply(Sharp, Red, A) with { Paid = true };
		var result = rig.Run(paid);
		AssertThat(result.Status).IsEqual(UpgradeStatus.Applied);
		AssertThat(rig.DamageOf(A)).IsEqual(15f);
		AssertThat(rig.Economy.Balance[Red]).IsEqual(100);
		AssertThat(rig.Economy.Commits).IsEqual(0);
		AssertThat(rig.Economy.Holds.Count).IsEqual(0);
		AssertThat(rig.Run(paid).Status).IsEqual(UpgradeStatus.AlreadyApplied);
		AssertThat(rig.Run(Apply(Sharp, Red, A)).Status).IsEqual(UpgradeStatus.AlreadyApplied);
	}

	[TestCase]
	public void RequestsAreStagedUntilTheTickBoundary()
	{
		var rig = new Rig(new[] { Sharpen() });
		rig.System.Submit(Apply(Sharp, Red, A));
		AssertThat(rig.System.StagedCount).IsEqual(1);
		AssertThat(rig.DamageOf(A)).IsEqual(10f);
		AssertThat(rig.Events.Count).IsEqual(0);
		rig.System.Step(1);
		AssertThat(rig.DamageOf(A)).IsEqual(15f);
		AssertThat(rig.System.StagedCount).IsEqual(0);
	}

	[TestCase]
	public void FailedEffectInstallReleasesTheCostAndRemovesEverythingInstalled()
	{
		var failing = new Capability { Succeed = false };
		var first = new Capability();
		var rig = new Rig(new[] { Sharpen(caps: new IUpgradeCapabilityEffect[] { first, failing }) });
		var result = rig.Run(Apply(Sharp, Red, A));
		AssertThat(result.Status).IsEqual(UpgradeStatus.EffectFailed);
		AssertThat(rig.Attributes.ModifierCount).IsEqual(0);
		AssertThat(rig.DamageOf(A)).IsEqual(10f);
		AssertThat(rig.Economy.Balance[Red]).IsEqual(100);
		AssertThat(rig.Economy.Commits).IsEqual(0);
		AssertThat(rig.Economy.Releases).IsEqual(1);
		AssertThat(first.Removed).IsEqual(1);
		AssertThat(failing.Removed).IsEqual(1);
		AssertThat(rig.System.IsApplied(Red, Sharp)).IsFalse();
		AssertThat(rig.Events.Count).IsEqual(0);
	}

	[TestCase]
	public void ThrowingCapabilityFailsTheTransactionWithItsReason()
	{
		var rig = new Rig(new[] { Sharpen(caps: new IUpgradeCapabilityEffect[] { new Capability { Throw = true } }) });
		var result = rig.Run(Apply(Sharp, Red, A));
		AssertThat(result.Status).IsEqual(UpgradeStatus.EffectFailed);
		AssertThat(result.Detail).Contains("boom");
		AssertThat(rig.Economy.Balance[Red]).IsEqual(100);
		AssertThat(rig.Attributes.ModifierCount).IsEqual(0);
	}

	[TestCase]
	public void ModifierRejectionByTheAttributeSetFailsTheWholeTransaction()
	{
		var bad = new UpgradeDefinition(Sharp, 1, 7, UpgradeScope.ExistingEntities, cost: new[] { new UpgradeCostLine("any", 30) },
			modifiers: new[] { new UpgradeModifier(Damage, ModifierOp.Add, 5f), new UpgradeModifier(new AttributeId(99), ModifierOp.Add, 1f) });
		var rig = new Rig(new[] { bad });
		var result = rig.Run(Apply(Sharp, Red, A));
		AssertThat(result.Status).IsEqual(UpgradeStatus.EffectFailed);
		AssertThat(rig.Attributes.ModifierCount).IsEqual(0);
		AssertThat(rig.Economy.Balance[Red]).IsEqual(100);
	}

	[TestCase]
	public void RefusedCostCommitRollsTheEffectsBack()
	{
		var capability = new Capability();
		var rig = new Rig(new[] { Sharpen(caps: new IUpgradeCapabilityEffect[] { capability }) });
		rig.Economy.RefuseCommit = true;
		var result = rig.Run(Apply(Sharp, Red, A));
		AssertThat(result.Status).IsEqual(UpgradeStatus.CommitFailed);
		AssertThat(rig.Attributes.ModifierCount).IsEqual(0);
		AssertThat(rig.Economy.Balance[Red]).IsEqual(100);
		AssertThat(capability.Removed).IsEqual(1);
		AssertThat(rig.System.IsApplied(Red, Sharp)).IsFalse();
		AssertThat(rig.Events.Count).IsEqual(0);
	}

	// ---- one-time / repeatable / exclusive ----------------------------------------------------------

	[TestCase]
	public void DuplicateOneTimeApplicationIsRejectedIdempotently()
	{
		var rig = new Rig(new[] { Sharpen() });
		rig.Run(Apply(Sharp, Red, A));
		for (var i = 0; i < 3; i++)
		{
			var again = rig.Run(Apply(Sharp, Red, A, B), tick: (ulong)(2 + i));
			AssertThat(again.Status).IsEqual(UpgradeStatus.AlreadyApplied);
			AssertThat(again.Applications).IsEqual(1);
		}
		AssertThat(rig.DamageOf(A)).IsEqual(15f);
		AssertThat(rig.DamageOf(B)).IsEqual(10f);
		AssertThat(rig.Economy.Balance[Red]).IsEqual(70);
		AssertThat(rig.Events.Count).IsEqual(1);
		// Another team is unaffected by Red's application.
		AssertThat(rig.Run(Apply(Sharp, Blue, B)).Status).IsEqual(UpgradeStatus.Applied);
	}

	[TestCase]
	public void RepeatableUpgradeStacksUpToItsDataDrivenCap()
	{
		var rig = new Rig(new[] { Sharpen(cost: 10, repeat: UpgradeRepeatPolicy.Repeatable, cap: 2) });
		AssertThat(rig.Run(Apply(Sharp, Red, A)).Applications).IsEqual(1);
		AssertThat(rig.Run(Apply(Sharp, Red, A)).Applications).IsEqual(2);
		AssertThat(rig.DamageOf(A)).IsEqual(20f);
		var capped = rig.Run(Apply(Sharp, Red, A));
		AssertThat(capped.Status).IsEqual(UpgradeStatus.CapReached);
		AssertThat(rig.DamageOf(A)).IsEqual(20f);
		AssertThat(rig.Economy.Balance[Red]).IsEqual(80);
		AssertThat(rig.Events.Count).IsEqual(2);
	}

	[TestCase]
	public void RepeatableWithoutCapKeepsApplying()
	{
		var rig = new Rig(new[] { Sharpen(cost: 1, repeat: UpgradeRepeatPolicy.Repeatable) });
		for (var i = 0; i < 5; i++) { rig.Run(Apply(Sharp, Red, A)); }
		AssertThat(rig.System.ApplicationCount(Red, Sharp)).IsEqual(5);
		AssertThat(rig.DamageOf(A)).IsEqual(35f);
	}

	[TestCase]
	public void MutuallyExclusiveGroupBlocksTheOtherUpgradePerTeam()
	{
		var rig = new Rig(new[] { Sharpen(group: "path"), Sharpen(cost: 10, group: "path", id: Alt), Sharpen(cost: 10, id: Rapid) });
		AssertThat(rig.Run(Apply(Sharp, Red, A)).Status).IsEqual(UpgradeStatus.Applied);
		var blocked = rig.Run(Apply(Alt, Red, A));
		AssertThat(blocked.Status).IsEqual(UpgradeStatus.ExclusiveGroupConflict);
		AssertThat(rig.Economy.Balance[Red]).IsEqual(70);
		AssertThat(rig.System.IsApplied(Red, Alt)).IsFalse();
		AssertThat(rig.Run(Apply(Alt, Blue, B)).Status).IsEqual(UpgradeStatus.Applied);     // other team: free
		AssertThat(rig.Run(Apply(Rapid, Red, A)).Status).IsEqual(UpgradeStatus.Applied);    // no group: free
	}

	// ---- revoke -----------------------------------------------------------------------------------

	[TestCase]
	public void RevokeIsExplicitPerUpgradeAndNeverRefunds()
	{
		var capability = new Capability();
		var rig = new Rig(new[]
		{
			Sharpen(revocable: true, caps: new IUpgradeCapabilityEffect[] { capability }),
			Sharpen(cost: 10, id: Rapid),
		});
		AssertThat(rig.Run(UpgradeRequest.Revoking(Red, Sharp)).Status).IsEqual(UpgradeStatus.NotApplied);
		rig.Run(Apply(Sharp, Red, A));
		rig.Run(Apply(Rapid, Red, A));
		AssertThat(rig.Run(UpgradeRequest.Revoking(Red, Rapid)).Status).IsEqual(UpgradeStatus.NotRevocable);
		AssertThat(rig.DamageOf(A)).IsEqual(20f);
		var revoked = rig.Run(UpgradeRequest.Revoking(Red, Sharp));
		AssertThat(revoked.Status).IsEqual(UpgradeStatus.Revoked);
		AssertThat(rig.DamageOf(A)).IsEqual(15f);                    // only Sharp's modifier left
		AssertThat(capability.Removed).IsEqual(1);
		AssertThat(rig.Economy.Balance[Red]).IsEqual(60);            // 100 - 30 - 10, nothing refunded
		AssertThat(rig.System.IsApplied(Red, Sharp)).IsFalse();
		AssertThat(rig.Events.Select(e => e.IsApplied).ToArray()).IsEqual(new[] { true, true, false });
		AssertThat(rig.Run(UpgradeRequest.Revoking(Red, Sharp)).Status).IsEqual(UpgradeStatus.NotApplied);
	}

	[TestCase]
	public void RevokeRemovesEveryStackedApplication()
	{
		var rig = new Rig(new[] { Sharpen(cost: 10, repeat: UpgradeRepeatPolicy.Repeatable, revocable: true) });
		rig.Run(Apply(Sharp, Red, A));
		rig.Run(Apply(Sharp, Red, B));
		AssertThat(rig.Run(UpgradeRequest.Revoking(Red, Sharp)).Status).IsEqual(UpgradeStatus.Revoked);
		AssertThat(rig.Attributes.ModifierCount).IsEqual(0);
		AssertThat(rig.DamageOf(A)).IsEqual(10f);
		AssertThat(rig.DamageOf(B)).IsEqual(10f);
		AssertThat(rig.Run(Apply(Sharp, Red, A)).Applications).IsEqual(1);   // can be applied again afterwards
	}

	// ---- existing entities vs future production -------------------------------------------------------

	private static UpgradeDefinition Both() => new(Faster, 1, 11, UpgradeScope.ExistingEntities | UpgradeScope.FutureProduction,
		revocable: true,
		modifiers: new[] { new UpgradeModifier(Damage, ModifierOp.Add, 5f) },
		production: new[] { new UpgradeProductionEffect("build_time_scale", -0.25f), new UpgradeProductionEffect("build_time_scale", -0.5f, "barracks") });

	[TestCase]
	public void ExistingEntityScopeDoesNotTouchProductionPolicy()
	{
		var rig = new Rig(new[] { Both() });
		var result = rig.Run(Apply(Faster, Red, A));
		AssertThat(result.Status).IsEqual(UpgradeStatus.Applied);
		AssertThat(rig.DamageOf(A)).IsEqual(15f);
		AssertThat(rig.DamageOf(B)).IsEqual(10f);                          // only the named entity
		AssertThat(rig.System.Production.Count).IsEqual(0);
		AssertThat(rig.System.Production.Has(Red, "build_time_scale")).IsFalse();
	}

	[TestCase]
	public void FutureProductionScopeIsATeamPolicyAndTouchesNoEntity()
	{
		var rig = new Rig(new[] { Both() });
		var request = UpgradeRequest.Applying(Red, Faster, UpgradeScope.FutureProduction, null);
		AssertThat(rig.Run(request).Status).IsEqual(UpgradeStatus.Applied);
		AssertThat(rig.Attributes.ModifierCount).IsEqual(0);
		AssertThat(rig.DamageOf(A)).IsEqual(10f);
		AssertThat(rig.System.Production.Total(Red, "build_time_scale")).IsEqual(-0.25f);
		AssertThat(rig.System.Production.Total(Red, "build_time_scale", "barracks")).IsEqual(-0.75f);
		AssertThat(rig.System.Production.Total(Blue, "build_time_scale", "barracks")).IsEqual(0f);
		// Targets make no sense for a team-wide policy.
		var withTargets = UpgradeRequest.Applying(Blue, Faster, UpgradeScope.FutureProduction, new[] { A });
		AssertThat(rig.Run(withTargets).Status).IsEqual(UpgradeStatus.InvalidTarget);
		AssertThat(rig.System.Production.Total(Blue, "build_time_scale")).IsEqual(0f);
	}

	[TestCase]
	public void RevokingFutureProductionRemovesThePolicy()
	{
		var rig = new Rig(new[] { Both() });
		rig.Run(UpgradeRequest.Applying(Red, Faster, UpgradeScope.FutureProduction, null));
		rig.Run(UpgradeRequest.Revoking(Red, Faster));
		AssertThat(rig.System.Production.Count).IsEqual(0);
	}

	[TestCase]
	public void InProgressProductionKeepsItsSnapshotAndOnlyLaterItemsSeeThePolicy()
	{
		var rig = new Rig(new[] { Both() });
		var producer = new EntityId(5, 1);
		var queue = new ProductionQueue(producer);
		double Duration(double baseSeconds) => baseSeconds * (1 + rig.System.Production.Total(Red, "build_time_scale"));

		queue.Enqueue(new ProductionItem(1, "worker", Duration(10)));   // in progress
		queue.Enqueue(new ProductionItem(2, "worker", Duration(10)));   // queued behind it
		queue.Advance(4);

		rig.Run(UpgradeRequest.Applying(Red, Faster, UpgradeScope.FutureProduction, null));

		AssertThat(queue[0].DurationSeconds).IsEqual(10.0);   // in-progress item unchanged
		AssertThat(queue[1].DurationSeconds).IsEqual(10.0);   // queued item unchanged: no hidden mutation
		AssertThat(queue.Elapsed).IsEqual(4.0);
		queue.Enqueue(new ProductionItem(3, "worker", Duration(10)));
		AssertThat(queue[2].DurationSeconds).IsEqual(7.5);    // only items enqueued after the commit use it
	}

	[TestCase]
	public void CombinedScopeInstallsBothAndFailureRemovesBoth()
	{
		var rig = new Rig(new[] { Both() });
		var both = UpgradeRequest.Applying(Red, Faster, UpgradeScope.ExistingEntities | UpgradeScope.FutureProduction, new[] { A });
		AssertThat(rig.Run(both).Status).IsEqual(UpgradeStatus.Applied);
		AssertThat(rig.DamageOf(A)).IsEqual(15f);
		AssertThat(rig.System.Production.Total(Red, "build_time_scale")).IsEqual(-0.25f);

		var failing = new UpgradeDefinition(Rapid, 1, 12, UpgradeScope.ExistingEntities | UpgradeScope.FutureProduction,
			modifiers: new[] { new UpgradeModifier(Damage, ModifierOp.Add, 1f) },
			production: new[] { new UpgradeProductionEffect("x", 1f) },
			capabilities: new IUpgradeCapabilityEffect[] { new Capability { Succeed = false } });
		var rig2 = new Rig(new[] { failing });
		var result = rig2.Run(UpgradeRequest.Applying(Red, Rapid, UpgradeScope.ExistingEntities | UpgradeScope.FutureProduction, new[] { A }));
		AssertThat(result.Status).IsEqual(UpgradeStatus.EffectFailed);
		AssertThat(rig2.Attributes.ModifierCount).IsEqual(0);
		AssertThat(rig2.System.Production.Count).IsEqual(0);
	}

	// ---- batches, determinism, definitions ---------------------------------------------------------------

	[TestCase]
	public void StepKeepsInputOrderAndFailingRequestsDoNotStopTheRest()
	{
		var rig = new Rig(new[] { Sharpen(), Sharpen(cost: 90, id: Rapid) });
		rig.System.Submit(Apply(Sharp, Red, A));
		rig.System.Submit(Apply(Rapid, Red, A));      // 70 left: unaffordable
		rig.System.Submit(Apply(Sharp, Red, A));      // duplicate
		rig.System.Submit(Apply(Sharp, Blue, B));
		var results = rig.System.Step(3);
		AssertThat(results.Select(r => r.Status).ToArray()).IsEqual(new[]
		{
			UpgradeStatus.Applied, UpgradeStatus.Unaffordable, UpgradeStatus.AlreadyApplied, UpgradeStatus.Applied,
		});
		AssertThat(results.Select(r => r.Index).ToArray()).IsEqual(new[] { 0, 1, 2, 3 });
		AssertThat(rig.Events.Select(e => e.Sequence).ToArray()).IsEqual(new ulong[] { 1, 2 });
	}

	[TestCase]
	public void SameRequestsReplayToTheSameState()
	{
		float[] Play()
		{
			var rig = new Rig(new[] { Sharpen(cost: 10, repeat: UpgradeRepeatPolicy.Repeatable, cap: 3), Both() });
			for (var i = 0; i < 4; i++) { rig.System.Submit(Apply(Sharp, Red, A, B)); }
			rig.System.Submit(UpgradeRequest.Applying(Red, Faster, UpgradeScope.FutureProduction, null));
			rig.System.Step(1);
			return new[] { rig.DamageOf(A), rig.DamageOf(B), rig.System.Production.Total(Red, "build_time_scale"), rig.Economy.Balance[Red] };
		}
		AssertThat(Play()).IsEqual(Play());
	}

	[TestCase]
	public void InvalidDefinitionsAreRejectedAtConstruction()
	{
		var registry = new Rig(Array.Empty<UpgradeDefinition>());
		void Build(params UpgradeDefinition[] defs) => _ = new UpgradeSystem(defs, registry.Attributes, registry.Economy);
		AssertThrown(() => Build(new UpgradeDefinition(new UpgradeId(""), 1, 1, UpgradeScope.ExistingEntities))).IsInstanceOf<ArgumentException>();
		AssertThrown(() => Build(new UpgradeDefinition(Sharp, 1, 1, UpgradeScope.None))).IsInstanceOf<ArgumentException>();
		AssertThrown(() => Build(new UpgradeDefinition(Sharp, 1, 1, UpgradeScope.FutureProduction,
			modifiers: new[] { new UpgradeModifier(Damage, ModifierOp.Add, 1f) }))).IsInstanceOf<ArgumentException>();
		AssertThrown(() => Build(new UpgradeDefinition(Sharp, 1, 1, UpgradeScope.ExistingEntities, cost: new[] { new UpgradeCostLine("", 5) })))
			.IsInstanceOf<ArgumentException>();
		AssertThrown(() => Build(Sharpen(), Sharpen())).IsInstanceOf<ArgumentException>();
	}

	[TestCase]
	public void DefinitionIsImmutableAfterConstruction()
	{
		var cost = new List<UpgradeCostLine> { new("any", 30) };
		var def = new UpgradeDefinition(Sharp, 1, 7, UpgradeScope.ExistingEntities, cost: cost,
			modifiers: new[] { new UpgradeModifier(Damage, ModifierOp.Add, 5f) });
		cost.Add(new UpgradeCostLine("any", 1000));
		AssertThat(def.Cost.Count).IsEqual(1);
		var rig = new Rig(new[] { def });
		AssertThat(rig.Run(Apply(Sharp, Red, A)).Status).IsEqual(UpgradeStatus.Applied);
		AssertThat(rig.Economy.Balance[Red]).IsEqual(70);
	}

	// ---- real C-17 stock adapter ------------------------------------------------------------------

	private sealed class FailingCapability : IUpgradeCapabilityEffect
	{
		public bool Install(in UpgradeInstall install) => false;
		public void Remove(in UpgradeInstall install) { }
	}

	[TestCase]
	public void StockAdapterCommitsCostAndEffectsTogether()
	{
		var stock = new ResourceStock();
		stock.Deposit("wood", 100);
		stock.Deposit("stone", 10);
		var economy = new ResourceStockUpgradeEconomy(t => t == Red ? stock : null);
		var def = new UpgradeDefinition(Sharp, 1, 7, UpgradeScope.ExistingEntities,
			cost: new[] { new UpgradeCostLine("wood", 30), new UpgradeCostLine("stone", 5) },
			modifiers: new[] { new UpgradeModifier(Damage, ModifierOp.Add, 5f) });
		var rig = new Rig(new[] { def });
		var system = new UpgradeSystem(new[] { def }, rig.Attributes, economy);
		system.Submit(Apply(Sharp, Red, A));
		AssertThat(system.Step(1)[0].Status).IsEqual(UpgradeStatus.Applied);
		AssertThat(stock.Amount("wood")).IsEqual(70);
		AssertThat(stock.Amount("stone")).IsEqual(5);
		AssertThat(economy.OpenReservations).IsEqual(0);
	}

	[TestCase]
	public void StockAdapterLeavesRealStockUntouchedWhenAnEffectFails()
	{
		var stock = new ResourceStock();
		stock.Deposit("wood", 100);
		var economy = new ResourceStockUpgradeEconomy(_ => stock);
		var def = new UpgradeDefinition(Sharp, 1, 7, UpgradeScope.ExistingEntities,
			cost: new[] { new UpgradeCostLine("wood", 30) },
			modifiers: new[] { new UpgradeModifier(Damage, ModifierOp.Add, 5f) },
			capabilities: new IUpgradeCapabilityEffect[] { new FailingCapability() });
		var rig = new Rig(new[] { def });
		var system = new UpgradeSystem(new[] { def }, rig.Attributes, economy);
		system.Submit(Apply(Sharp, Red, A));
		AssertThat(system.Step(1)[0].Status).IsEqual(UpgradeStatus.EffectFailed);
		AssertThat(stock.Amount("wood")).IsEqual(100);
		AssertThat(economy.OpenReservations).IsEqual(0);
		AssertThat(economy.LostOnRelease).IsEqual(0L);
		AssertThat(rig.Attributes.ModifierCount).IsEqual(0);
	}

	[TestCase]
	public void StockAdapterRefusesUnaffordableAndUnknownTeamWithoutWithdrawing()
	{
		var stock = new ResourceStock();
		stock.Deposit("wood", 100);
		stock.Deposit("stone", 1);
		var economy = new ResourceStockUpgradeEconomy(t => t == Red ? stock : null);
		var cost = new[] { new UpgradeCostLine("wood", 30), new UpgradeCostLine("stone", 5) };
		AssertThat(economy.TryReserve(Red, cost, out _)).IsFalse();
		AssertThat(stock.Amount("wood")).IsEqual(100);
		AssertThat(economy.TryReserve(Blue, cost, out _)).IsFalse();
		AssertThat(economy.OpenReservations).IsEqual(0);
	}

	// ---- real unlock state (#236) and requirements (#218) ------------------------------------------

	private static readonly UnlockId ForgeUnlock = new("forge");

	[TestCase]
	public void UnlockGateReadsRealUnlockStateAtTheTickBoundary()
	{
		var unlocks = new UnlockState(new[] { ForgeUnlock });
		var rig = new Rig(new[] { Sharpen(unlock: ForgeUnlock) }, unlocks: unlocks);
		var request = Apply(Sharp, Red, A);

		AssertUntouched(rig, rig.Run(request, 1), UpgradeStatus.Locked);

		unlocks.Submit(UnlockRequest.Unlocking(Red, ForgeUnlock));
		unlocks.Step(2);
		AssertUntouched(rig, rig.Run(Apply(Sharp, Blue, A), 3), UpgradeStatus.Locked);
		AssertThat(rig.Run(request, 4).Status).IsEqual(UpgradeStatus.Applied);
		AssertThat(rig.DamageOf(A)).IsEqual(15f);
	}

	[TestCase]
	public void RequirementGateReadsRealRequirementsPerTeam()
	{
		var catalog = new RequirementCatalog();
		AssertThat(catalog.Define("needs_flag", new RequirementPredicate(RequirementTypes.FlagSet, "ready"))).IsTrue();
		var ready = new RequirementContext(flags: new[] { "ready" });
		var rig = new Rig(new[] { Sharpen(requirement: "needs_flag") }, gate: catalog,
			context: team => team == Red ? ready : new RequirementContext());

		AssertUntouched(rig, rig.Run(Apply(Sharp, Blue, A), 1), UpgradeStatus.PrerequisiteFailed);
		AssertThat(rig.Run(Apply(Sharp, Red, A), 2).Status).IsEqual(UpgradeStatus.Applied);
	}

	[TestCase]
	public void MissingRequirementContextFailsClosed()
	{
		var catalog = new RequirementCatalog();
		catalog.Define("needs_flag", new RequirementPredicate(RequirementTypes.FlagSet, "ready"));
		var rig = new Rig(new[] { Sharpen(requirement: "needs_flag") }, gate: catalog, context: _ => null);
		AssertUntouched(rig, rig.Run(Apply(Sharp, Red, A)), UpgradeStatus.PrerequisiteFailed);
	}

	[TestCase]
	public void UnknownRequirementIdFailsClosed()
	{
		var rig = new Rig(new[] { Sharpen(requirement: "nope") }, gate: new RequirementCatalog(), context: _ => new RequirementContext());
		AssertUntouched(rig, rig.Run(Apply(Sharp, Red, A)), UpgradeStatus.PrerequisiteFailed);
	}

	[TestCase]
	public void GatedDefinitionWithoutItsSourceIsRejectedAtConstruction()
	{
		AssertThrown(() => new Rig(new[] { Sharpen(unlock: ForgeUnlock) })).IsInstanceOf<ArgumentException>();
		AssertThrown(() => new Rig(new[] { Sharpen(requirement: "x") })).IsInstanceOf<ArgumentException>();
	}

	// ---- entities created later and modifiers for one kind (#444) ----------------------------------

	private static readonly EntityId C = new(3, 1);
	private static readonly EntityId D = new(4, 1);

	[TestCase]
	public void NewEntityGetsEveryApplicationOnceAndRevokeRemovesIt()
	{
		var rig = new Rig(new[] { Sharpen(repeat: UpgradeRepeatPolicy.Repeatable, revocable: true, cost: 10) });
		rig.Attributes.SetBase(C, Damage, 10f);
		rig.Attributes.SetBase(D, Damage, 10f);
		AssertThat(rig.Run(Apply(Sharp, Red, A), 1).Status).IsEqual(UpgradeStatus.Applied);
		AssertThat(rig.Run(Apply(Sharp, Red, A), 2).Status).IsEqual(UpgradeStatus.Applied);

		AssertThat(rig.System.ApplyToNewEntity(Red, C, out var added)).IsEqual(AttributeError.None);
		AssertThat(added).IsEqual(2);
		AssertThat(rig.DamageOf(C)).IsEqual(20f);
		// Again, or for an entity that was a target: nothing more.
		AssertThat(rig.System.ApplyToNewEntity(Red, C, out added)).IsEqual(AttributeError.None);
		AssertThat(added).IsEqual(0);
		AssertThat(rig.System.ApplyToNewEntity(Red, A, out added)).IsEqual(AttributeError.None);
		AssertThat(added).IsEqual(0);
		AssertThat(rig.DamageOf(A)).IsEqual(20f);
		// Another team owns nothing; no event and no payment for a joining entity.
		AssertThat(rig.System.ApplyToNewEntity(Blue, D, out added)).IsEqual(AttributeError.None);
		AssertThat(added).IsEqual(0);
		AssertThat(rig.DamageOf(D)).IsEqual(10f);
		AssertThat(rig.Events.Count).IsEqual(2);
		AssertThat(rig.Economy.Balance[Red]).IsEqual(80);

		AssertThat(rig.Run(UpgradeRequest.Revoking(Red, Sharp), 3).Status).IsEqual(UpgradeStatus.Revoked);
		AssertThat(rig.DamageOf(C)).IsEqual(10f);
		AssertThat(rig.DamageOf(A)).IsEqual(10f);
		AssertThat(rig.Attributes.ModifierCount).IsEqual(0);
	}

	[TestCase]
	public void NewEntityTheTeamMayNotTargetGetsNothing()
	{
		var rig = new Rig(new[] { Sharpen() }, (team, e) => e != B);
		AssertThat(rig.Run(Apply(Sharp, Red, A)).Status).IsEqual(UpgradeStatus.Applied);
		AssertThat(rig.System.ApplyToNewEntity(Red, B, out var added)).IsEqual(AttributeError.InvalidEntity);
		AssertThat(rig.System.ApplyToNewEntity(Red, EntityId.Invalid, out _)).IsEqual(AttributeError.InvalidEntity);
		AssertThat(added).IsEqual(0);
		AssertThat(rig.DamageOf(B)).IsEqual(10f);
	}

	[TestCase]
	public void ModifierForOneKindLandsOnlyOnThatKindNowAndLater()
	{
		var archers = new UpgradeDefinition(Sharp, 1, 7, UpgradeScope.ExistingEntities,
			modifiers: new[] { new UpgradeModifier(Damage, ModifierOp.Add, 5f, 0, "archer") });
		var kinds = new Dictionary<EntityId, string> { [A] = "archer", [B] = "footman", [C] = "archer", [D] = "footman" };
		var rig = new Rig(new[] { archers }, kindOf: e => kinds[e]);
		rig.Attributes.SetBase(C, Damage, 10f);
		rig.Attributes.SetBase(D, Damage, 10f);

		AssertThat(rig.Run(Apply(Sharp, Red, A, B)).Status).IsEqual(UpgradeStatus.Applied);
		AssertThat(rig.DamageOf(A)).IsEqual(15f);
		AssertThat(rig.DamageOf(B)).IsEqual(10f);
		AssertThat(rig.System.ApplyToNewEntity(Red, C, out var added)).IsEqual(AttributeError.None);
		AssertThat(added).IsEqual(1);
		AssertThat(rig.System.ApplyToNewEntity(Red, D, out added)).IsEqual(AttributeError.None);
		AssertThat(added).IsEqual(0);
		AssertThat(rig.DamageOf(C)).IsEqual(15f);
		AssertThat(rig.DamageOf(D)).IsEqual(10f);
	}

	[TestCase]
	public void ModifierForOneKindWithoutAKindAdapterIsRejectedAtConstruction()
	{
		var archers = new UpgradeDefinition(Sharp, 1, 7, UpgradeScope.ExistingEntities,
			modifiers: new[] { new UpgradeModifier(Damage, ModifierOp.Add, 5f, 0, "archer") });
		AssertThrown(() => new Rig(new[] { archers })).IsInstanceOf<ArgumentException>();
	}

	[TestCase]
	public void KindLookupThatThrowsFailsTheRequestReleasesTheCostAndTheStepGoesOn()
	{
		var archers = new UpgradeDefinition(Sharp, 1, 7, UpgradeScope.ExistingEntities, cost: new[] { new UpgradeCostLine("any", 30) },
			modifiers: new[] { new UpgradeModifier(Damage, ModifierOp.Add, 5f, 0, "archer") });
		var kinds = new Dictionary<EntityId, string> { [A] = "archer" };
		var rig = new Rig(new[] { archers, Sharpen(id: Rapid) }, kindOf: e => kinds[e]);  // B has no kind: throws

		rig.System.Submit(Apply(Sharp, Red, A, B));
		rig.System.Submit(Apply(Rapid, Red, A));
		var results = rig.System.Step(1);

		AssertThat(results[0].Status).IsEqual(UpgradeStatus.EffectFailed);
		AssertThat(results[0].Detail).Contains("kindOf threw");
		AssertThat(results[1].Status).IsEqual(UpgradeStatus.Applied);
		AssertThat(rig.Economy.Balance[Red]).IsEqual(70);  // only Rapid paid
		AssertThat(rig.Economy.Holds.Count).IsEqual(0);
		AssertThat(rig.System.IsApplied(Red, Sharp)).IsFalse();

		// Applied on A alone, the archer modifier asks B's kind when B joins: the throw installs nothing.
		AssertThat(rig.Run(Apply(Sharp, Red, A), 2).Status).IsEqual(UpgradeStatus.Applied);
		var modifiers = rig.Attributes.ModifierCount;
		AssertThat(rig.System.ApplyToNewEntity(Red, B, out var added)).IsEqual(AttributeError.InvalidEntity);
		AssertThat(added).IsEqual(0);
		AssertThat(rig.Attributes.ModifierCount).IsEqual(modifiers);
	}

	[TestCase]
	public void ForgottenEntityLeavesNoRecordAndRevokeStillCleansTheOthers()
	{
		var rig = new Rig(new[] { Sharpen(revocable: true) });
		rig.Attributes.SetBase(C, Damage, 10f);
		rig.Attributes.SetBase(D, Damage, 10f);
		AssertThat(rig.Run(Apply(Sharp, Red, A)).Status).IsEqual(UpgradeStatus.Applied);
		AssertThat(rig.System.ApplyToNewEntity(Red, C, out _)).IsEqual(AttributeError.None);
		AssertThat(rig.System.ApplyToNewEntity(Red, D, out _)).IsEqual(AttributeError.None);

		AssertThat(rig.System.ForgetEntity(C)).IsEqual(1);
		AssertThat(rig.System.ForgetEntity(C)).IsEqual(0);
		rig.Attributes.RemoveEntity(C);
		AssertThat(rig.Attributes.ModifierCount).IsEqual(2);

		AssertThat(rig.Run(UpgradeRequest.Revoking(Red, Sharp), 2).Status).IsEqual(UpgradeStatus.Revoked);
		AssertThat(rig.Attributes.ModifierCount).IsEqual(0);
		AssertThat(rig.DamageOf(D)).IsEqual(10f);
	}

	private sealed class AlwaysPasses : IRequirementEvaluator
	{
		public string TypeId => "always";

		public PredicateOutcome Evaluate(RequirementPredicate predicate, RequirementContext context) => PredicateOutcome.Pass;
	}

	/// <summary>Binding the RequirementModule to an UpgradeModule must not snapshot its registry before the first define.</summary>
	[TestCase]
	public void UpgradeModuleSeesAnEvaluatorRegisteredAfterBinding()
	{
		var attributes = new AttributeBridge();
		AssertThat(attributes.configure(new Godot.Collections.Array<Godot.Collections.Dictionary>
			{ new() { ["id"] = 0, ["key"] = "damage", ["default"] = 0f, ["min"] = 0f, ["max"] = 100f } })).IsEqual("");
		var requirements = new RequirementModule();
		var upgrades = new UpgradeModule();
		AssertThat(upgrades.configure(attributes, null!)).IsEqual("");
		AssertThat(upgrades.use_requirements(requirements)).IsEqual("");
		AssertThat(requirements.Registry.Register(new AlwaysPasses())).IsTrue();
		AssertThat(requirements.define("ready", new Godot.Collections.Dictionary { ["type"] = "always" })).IsTrue();
		AssertThat(upgrades.define(new Godot.Collections.Dictionary { ["id"] = "drill", ["requirement"] = "ready" })).IsEqual("");
		upgrades.set_requirement_context(0, new Godot.Collections.Dictionary());
		upgrades.submit(0, "drill");
		var results = upgrades.step(1);
		AssertThat(results[0]["status"].AsString()).IsEqual("applied");
	}
}
