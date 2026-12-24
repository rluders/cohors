namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using GdUnit4;
using Cohors.Attributes;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Gameplay;
using Cohors.Teams;
using Cohors.Unlocks;
using static GdUnit4.Assertions;

/// <summary>M10-04: team-scoped modifiers and capability slots, staged at the tick boundary.</summary>
[TestSuite]
[RequireGodotRuntime]
public class TeamContextTest
{
	private static readonly AttributeId BuildSpeed = new(0);
	private static readonly AttributeId Income = new(1);
	private static readonly TeamId T1 = new(1);
	private static readonly TeamId T2 = new(2);
	private static readonly TeamId T3 = new(3);

	private sealed class RecordingExecutor : IStrategicExecutor
	{
		public readonly List<StrategicActivation> Calls = new();
		public bool Accept = true;
		public bool Throw;
		public bool ThrowOnRelease;
		public readonly List<TeamId> Released = new();

		public void TeamReleased(TeamId team)
		{
			Released.Add(team);
			if (ThrowOnRelease)
			{
				throw new InvalidOperationException("release boom");
			}
		}

		public bool TryExecute(in StrategicActivation activation, out string reason)
		{
			Calls.Add(activation);
			if (Throw)
			{
				throw new InvalidOperationException("boom");
			}
			reason = Accept ? "" : "on cooldown";
			return Accept;
		}
	}

	private static AttributeRegistry Registry()
	{
		var defs = new List<AttributeDefinition>
		{
			new(BuildSpeed, "build_speed", "x", 1f, 0f, 10f),
			new(Income, "income", "x", 1f, 0f, 10f),
		};
		AssertThat(AttributeRegistry.TryCreate(defs, out var registry, out _)).IsEqual(AttributeError.None);
		return registry!;
	}

	private static TeamGrant Passive(float factor, AttributeId? attribute = null, params string[] capabilities) =>
		new(new[] { new TeamModifier(attribute ?? BuildSpeed, ModifierOp.Multiply, factor) }, capabilities);

	private static float Get(TeamContext ctx, TeamId t, AttributeId a)
	{
		AssertThat(ctx.TryEvaluate(t, a, out var v)).IsTrue();
		return v;
	}

	[TestCase]
	public void ModifiersAndCapabilitiesAreIsolatedPerTeam()
	{
		var ctx = new TeamContext(Registry());
		ctx.StageGrant(T1, 10, Passive(1.5f, null, "airstrike"));
		ctx.StageGrant(T2, 10, Passive(3f, Income, "radar"));
		ctx.Commit(2);
		AssertThat(Get(ctx, T1, BuildSpeed)).IsEqual(1.5f);
		AssertThat(Get(ctx, T1, Income)).IsEqual(1f);
		AssertThat(Get(ctx, T2, BuildSpeed)).IsEqual(1f);
		AssertThat(Get(ctx, T2, Income)).IsEqual(3f);
		AssertThat(Get(ctx, T3, BuildSpeed)).IsEqual(1f);
		AssertThat(ctx.Capabilities(T1)).ContainsExactly("airstrike");
		AssertThat(ctx.Capabilities(T2)).ContainsExactly("radar");
		AssertThat(ctx.HasCapability(T3, "airstrike")).IsFalse();
	}

	[TestCase]
	public void ChangesAreStagedUntilTheTickBoundary()
	{
		var ctx = new TeamContext(Registry());
		var revision = ctx.Revision;
		ctx.StageGrant(T1, 10, Passive(2f));
		AssertThat(Get(ctx, T1, BuildSpeed)).IsEqual(1f);
		AssertThat(ctx.Revision).IsEqual(revision);
		AssertThat(ctx.PendingCount).IsEqual(1);
		var results = ctx.Commit(2);
		AssertThat(results.Count).IsEqual(1);
		AssertThat(results[0].Succeeded).IsTrue();
		AssertThat(Get(ctx, T1, BuildSpeed)).IsEqual(2f);
		AssertThat(ctx.Revision).IsEqual(revision + 1);
		AssertThat(ctx.PendingCount).IsEqual(0);
	}

	[TestCase]
	public void StagedChangesApplyInStagingOrder()
	{
		var ctx = new TeamContext(Registry());
		ctx.StageGrant(T1, 10, Passive(2f));
		ctx.StageRevoke(T1, 10);
		ctx.StageGrant(T1, 10, Passive(3f)); // the key is free again
		ctx.Commit(2);
		AssertThat(Get(ctx, T1, BuildSpeed)).IsEqual(3f);

		var other = new TeamContext(Registry());
		other.StageRevoke(T1, 10);
		other.StageGrant(T1, 10, Passive(3f));
		var results = other.Commit(2);
		AssertThat(results[0].Error).IsEqual(TeamError.UnknownGrant);
		AssertThat(results[1].Succeeded).IsTrue();
	}

	[TestCase]
	public void UnlockAndRevokeCapabilitiesAreRefCountedByGrant()
	{
		var ctx = new TeamContext(Registry());
		ctx.StageGrant(T1, 10, Passive(1f, null, "airstrike"));
		ctx.StageGrant(T1, 11, new TeamGrant(null, new[] { "airstrike", "radar" }));
		ctx.Commit(2);
		AssertThat(ctx.Capabilities(T1)).ContainsExactly("airstrike", "radar");
		ctx.StageRevoke(T1, 10);
		ctx.Commit(3);
		AssertThat(ctx.HasCapability(T1, "airstrike")).IsTrue(); // still held through grant 11
		ctx.StageRevoke(T1, 11);
		ctx.Commit(4);
		AssertThat(ctx.HasCapability(T1, "airstrike")).IsFalse();
		AssertThat(ctx.ModifierCount).IsEqual(0);
		AssertThat(ctx.TeamsWithGrants).IsEqual(0);
	}

	[TestCase]
	public void ActivationRunsAtTheBoundaryInOrderAndNeedsTheCapability()
	{
		var executor = new RecordingExecutor();
		var ctx = new TeamContext(Registry(), executor);
		ctx.StageActivate(T1, "airstrike", 42); // not held yet
		ctx.StageGrant(T1, 10, new TeamGrant(null, new[] { "airstrike" }));
		ctx.StageActivate(T1, "airstrike", 7);
		ctx.StageRevoke(T1, 10);
		ctx.StageActivate(T1, "airstrike", 8); // revoked earlier in the same boundary
		var results = ctx.Commit(5);
		AssertThat(results[0].Error).IsEqual(TeamError.CapabilityNotHeld);
		AssertThat(results[2].Succeeded).IsTrue();
		AssertThat(results[4].Error).IsEqual(TeamError.CapabilityNotHeld);
		AssertThat(executor.Calls.Count).IsEqual(1);
		AssertThat(executor.Calls[0]).IsEqual(new StrategicActivation(5, T1, "airstrike", 7));
	}

	[TestCase]
	public void ExecutorRefusalAndMissingExecutorAreReported()
	{
		var ctx = new TeamContext(Registry(), new RecordingExecutor { Accept = false });
		ctx.StageGrant(T1, 10, new TeamGrant(null, new[] { "airstrike" }));
		ctx.StageActivate(T1, "airstrike");
		var refused = ctx.Commit(2)[1];
		AssertThat(refused.Error).IsEqual(TeamError.ExecutorRefused);
		AssertThat(refused.Detail).IsEqual("on cooldown");

		var bare = new TeamContext(Registry());
		bare.StageGrant(T1, 10, new TeamGrant(null, new[] { "airstrike" }));
		bare.StageActivate(T1, "airstrike");
		AssertThat(bare.Commit(2)[1].Error).IsEqual(TeamError.NoExecutor);
	}

	[TestCase]
	public void ThrowingExecutorIsARefusalAndCommitReplaysNothing()
	{
		var executor = new RecordingExecutor { Throw = true };
		var ctx = new TeamContext(Registry(), executor);
		ctx.StageGrant(T1, 1, Passive(2f, null, "x"));
		ctx.Commit(1);
		var revision = ctx.Revision;

		var g2 = Passive(3f, Income);
		ctx.StageRevoke(T1, 1);
		ctx.StageGrant(T1, 1, g2);
		ctx.StageActivate(T1, "x"); // revoked above, then grant 1 holds no "x": refused before the executor
		ctx.StageGrant(T1, 2, new TeamGrant(null, new[] { "x" }));
		ctx.StageActivate(T1, "x"); // reaches the executor, which throws
		var results = ctx.Commit(2);
		AssertThat(results.Count).IsEqual(5);
		AssertThat(results[4].Error).IsEqual(TeamError.ExecutorRefused);
		AssertThat(ctx.PendingCount).IsEqual(0);
		AssertThat(ctx.Revision).IsEqual(revision + 1);
		AssertThat(Get(ctx, T1, Income)).IsEqual(3f);

		var again = ctx.Commit(3); // nothing replays: g2 is still there
		AssertThat(again.Count).IsEqual(0);
		AssertThat(Get(ctx, T1, Income)).IsEqual(3f);
		AssertThat(ctx.Revision).IsEqual(revision + 1);
	}

	[TestCase]
	public void EliminationRemovesEverythingAndRefusesLaterChanges()
	{
		var executor = new RecordingExecutor();
		var ctx = new TeamContext(Registry(), executor);
		ctx.StageGrant(T1, 10, Passive(2f, null, "airstrike"));
		ctx.StageGrant(T2, 10, Passive(3f));
		ctx.Commit(2);
		ctx.TryGetTeamRevision(T2, out var otherBefore);

		ctx.StageEliminate(T1);
		ctx.StageGrant(T1, 11, Passive(2f));
		ctx.StageActivate(T1, "airstrike");
		ctx.StageEliminate(T1);
		var results = ctx.Commit(3);
		AssertThat(results[0].Succeeded).IsTrue();
		AssertThat(results[1].Error).IsEqual(TeamError.TeamEliminated);
		AssertThat(results[2].Error).IsEqual(TeamError.TeamEliminated);
		AssertThat(results[3].Error).IsEqual(TeamError.TeamEliminated);
		AssertThat(ctx.ModifierCount).IsEqual(1); // only T2's remains
		AssertThat(ctx.IsEliminated(T1)).IsTrue();
		AssertThat(ctx.TryEvaluate(T1, BuildSpeed, out _)).IsFalse();
		AssertThat(ctx.HasCapability(T1, "airstrike")).IsFalse();
		AssertThat(ctx.Capabilities(T1).Count).IsEqual(0);
		AssertThat(executor.Calls.Count).IsEqual(0);
		AssertThat(Get(ctx, T2, BuildSpeed)).IsEqual(3f);
		ctx.TryGetTeamRevision(T2, out var otherAfter);
		AssertThat(otherAfter).IsEqual(otherBefore);
	}

	[TestCase]
	public void RemapMovesGrantsDeterministicallyAndRefusesConflicts()
	{
		var ctx = new TeamContext(Registry());
		ctx.StageGrant(T1, 10, Passive(2f, null, "airstrike"));
		ctx.StageGrant(T1, 11, new TeamGrant(new[] { new TeamModifier(Income, ModifierOp.Add, 1f, ExpiresAtTick: 10) }));
		ctx.StageGrant(T2, 10, Passive(5f));
		ctx.Commit(2);

		ctx.StageRemap(T1, T2); // key 10 is held by T2: refused as a whole
		var refused = ctx.Commit(3);
		AssertThat(refused[0].Error).IsEqual(TeamError.RemapConflict);
		AssertThat(Get(ctx, T1, BuildSpeed)).IsEqual(2f);
		AssertThat(Get(ctx, T2, BuildSpeed)).IsEqual(5f);

		ctx.StageRevoke(T2, 10);
		ctx.StageRemap(T1, T2);
		ctx.Commit(4);
		AssertThat(Get(ctx, T2, BuildSpeed)).IsEqual(2f);
		AssertThat(Get(ctx, T2, Income)).IsEqual(2f);
		AssertThat(ctx.HasCapability(T2, "airstrike")).IsTrue();
		AssertThat(Get(ctx, T1, BuildSpeed)).IsEqual(1f);
		AssertThat(ctx.HasCapability(T1, "airstrike")).IsFalse();
		AssertThat(ctx.ModifierCount).IsEqual(2); // no orphan on the old scope

		ctx.Commit(10); // the moved modifier still expires
		AssertThat(Get(ctx, T2, Income)).IsEqual(1f);
		AssertThat(ctx.ModifierCount).IsEqual(1);

		ctx.StageEliminate(T3);
		ctx.StageRemap(T2, T3);
		AssertThat(ctx.Commit(11)[1].Error).IsEqual(TeamError.TeamEliminated);
	}

	[TestCase]
	public void RevisionsMoveOnlyForAffectedTeamsAndNeverOnReadsOrRefusals()
	{
		var ctx = new TeamContext(Registry());
		ctx.StageGrant(T1, 1, Passive(2f));
		ctx.StageGrant(T2, 1, Passive(2f));
		ctx.Commit(1);
		ctx.TryGetTeamRevision(T1, out var t1);
		ctx.TryGetTeamRevision(T2, out var t2);
		var revision = ctx.Revision;

		ctx.StageRevoke(T1, 99); // refused
		ctx.Commit(2);
		AssertThat(ctx.Revision).IsEqual(revision);

		ctx.StageGrant(T1, 2, Passive(2f, Income));
		ctx.Commit(3);
		ctx.TryGetTeamRevision(T1, out var t1After);
		ctx.TryGetTeamRevision(T2, out var t2After);
		AssertThat(t1After > t1).IsTrue();
		AssertThat(t2After).IsEqual(t2);
		AssertThat(ctx.Revision).IsEqual(revision + 1);
	}

	[TestCase]
	public void ExpiredModifiersLeaveAtTheBoundaryAndBumpTheRevision()
	{
		var ctx = new TeamContext(Registry());
		ctx.StageGrant(T1, 10, new TeamGrant(new[] { new TeamModifier(BuildSpeed, ModifierOp.Multiply, 2f, ExpiresAtTick: 10) }));
		ctx.Commit(2);
		ctx.TryGetTeamRevision(T1, out var before);
		ctx.Commit(9);
		AssertThat(Get(ctx, T1, BuildSpeed)).IsEqual(2f);
		ctx.Commit(10);
		AssertThat(Get(ctx, T1, BuildSpeed)).IsEqual(1f);
		ctx.TryGetTeamRevision(T1, out var after);
		AssertThat(after > before).IsTrue();
		AssertThat(ctx.ModifierCount).IsEqual(0);
	}

	[TestCase]
	public void InvalidTeamsAndGrantsAreRefusedWithoutChange()
	{
		var ctx = new TeamContext(Registry());
		ctx.StageGrant(T1, 1, Passive(2f));
		ctx.Commit(1);
		var revision = ctx.Revision;
		ctx.StageGrant(new TeamId(-1), 10, Passive(2f));
		ctx.StageGrant(T1, 1, Passive(2f));
		ctx.StageGrant(T1, 10, new TeamGrant(new[] { new TeamModifier(new AttributeId(77), ModifierOp.Add, 1f) }));
		ctx.StageGrant(T1, 11, new TeamGrant(null, new[] { "" }));
		var results = ctx.Commit(2);
		AssertThat(results[0].Error).IsEqual(TeamError.InvalidTeam);
		AssertThat(results[1].Error).IsEqual(TeamError.DuplicateGrant);
		AssertThat(results[2].Error).IsEqual(TeamError.InvalidGrant);
		AssertThat(results[3].Error).IsEqual(TeamError.InvalidGrant);
		AssertThat(ctx.Revision).IsEqual(revision);
		AssertThat(ctx.ModifierCount).IsEqual(1);
	}

	[TestCase]
	public void EntityAdapterAppliesTheTeamScopeOnTopAndFollowsRemap()
	{
		var registry = Registry();
		var entities = new AttributeSet(registry);
		var unit = new EntityId(5, 1);
		entities.SetBase(unit, BuildSpeed, 2f);
		entities.AddModifier(new ModifierSpec(unit, BuildSpeed, ModifierOp.Add, 1f, ModifierSource.FromOwner(1)), out _); // entity: 3

		var ctx = new TeamContext(registry);
		ctx.StageGrant(T1, 10, Passive(2f)); // team 1 doubles
		ctx.StageGrant(T2, 10, new TeamGrant(new[] { new TeamModifier(BuildSpeed, ModifierOp.Add, 4f) })); // team 2 adds 4
		ctx.Commit(2);

		AssertThat(ctx.TryEvaluateEntity(entities, unit, T1, BuildSpeed, out var one)).IsTrue();
		AssertThat(one).IsEqual(6f); // (2 + 1) * 2
		ctx.TryEvaluateEntity(entities, unit, T2, BuildSpeed, out var two);
		AssertThat(two).IsEqual(7f); // (2 + 1) + 4
		ctx.TryEvaluateEntity(entities, unit, T3, BuildSpeed, out var none);
		AssertThat(none).IsEqual(3f); // no team scope: the entity's own value
		ctx.TryEvaluateEntity(entities, unit, T1, Income, out var other);
		AssertThat(other).IsEqual(1f);
		AssertThat(ctx.TryEvaluateEntity(entities, new EntityId(99, 1), T1, BuildSpeed, out _)).IsFalse();

		// The entity changes team (the host passes the new team): the read follows, nothing was copied.
		ctx.TryEvaluateEntity(entities, unit, T2, BuildSpeed, out var moved);
		AssertThat(moved).IsEqual(7f);
		AssertThat(entities.ModifierCount).IsEqual(1);

		// Remapping the team's grants changes the entity read; eliminating the team removes its effect.
		ctx.StageRevoke(T2, 10);
		ctx.StageRemap(T1, T2);
		ctx.Commit(3);
		ctx.TryEvaluateEntity(entities, unit, T2, BuildSpeed, out var remapped);
		AssertThat(remapped).IsEqual(6f);
		ctx.TryEvaluateEntity(entities, unit, T1, BuildSpeed, out var emptied);
		AssertThat(emptied).IsEqual(3f);
		ctx.StageEliminate(T2);
		ctx.Commit(4);
		ctx.TryEvaluateEntity(entities, unit, T2, BuildSpeed, out var eliminated);
		AssertThat(eliminated).IsEqual(3f);
		AssertThat(ctx.ModifierCount).IsEqual(0);
	}

	[TestCase]
	public void EntityAdapterClampsOnceAfterTheTeamModifiers()
	{
		var registry = Registry(); // bounds 0..10
		var entities = new AttributeSet(registry);
		var unit = new EntityId(5, 1);
		entities.SetBase(unit, BuildSpeed, 8f);
		entities.AddModifier(new ModifierSpec(unit, BuildSpeed, ModifierOp.Add, 8f, ModifierSource.FromOwner(1)), out _); // 16, over the bound
		var ctx = new TeamContext(registry);
		ctx.StageGrant(T1, 10, Passive(0.5f));
		ctx.Commit(2);
		ctx.TryEvaluateEntity(entities, unit, T1, BuildSpeed, out var withTeam);
		AssertThat(withTeam).IsEqual(8f); // 16 * 0.5, clamped once at the end
		ctx.TryEvaluateEntity(entities, unit, T3, BuildSpeed, out var without);
		AssertThat(without).IsEqual(10f); // no team: the entity's own clamped read
	}

	[TestCase]
	public void RemapOfNothingChangesNoRevisionAndExpiredModifiersAreNotMoved()
	{
		var ctx = new TeamContext(Registry());
		ctx.StageRemap(T1, T2); // neither team holds anything
		ctx.Commit(1);
		AssertThat(ctx.Revision).IsEqual(0L);

		ctx.StageGrant(T1, 10, new TeamGrant(new[] { new TeamModifier(Income, ModifierOp.Add, 1f, ExpiresAtTick: 10) }, new[] { "radar" }));
		ctx.Commit(2);
		ctx.StageRemap(T1, T2);
		ctx.Commit(10); // the modifier expires in this commit, before the remap runs
		AssertThat(Get(ctx, T2, Income)).IsEqual(1f);
		AssertThat(ctx.ModifierCount).IsEqual(0);
		AssertThat(ctx.HasCapability(T2, "radar")).IsTrue();
	}

	[TestCase]
	public void ThrowingReleaseIsContainedAndTheCommitStillReportsEverything()
	{
		var executor = new RecordingExecutor { ThrowOnRelease = true };
		var ctx = new TeamContext(Registry(), executor);
		ctx.StageGrant(T1, 10, Passive(2f));
		ctx.StageGrant(T2, 10, Passive(2f));
		ctx.Commit(1);
		var revision = ctx.Revision;
		ctx.StageEliminate(T1);
		ctx.StageRemap(T2, T3);
		ctx.StageGrant(T2, 11, Passive(4f));
		var results = ctx.Commit(2);
		AssertThat(results.Count).IsEqual(3);
		AssertThat(results[0].Succeeded).IsTrue();
		AssertThat(results[0].Detail.StartsWith("release failed")).IsTrue();
		AssertThat(results[1].Succeeded).IsTrue();
		AssertThat(results[1].Detail.StartsWith("release failed")).IsTrue();
		AssertThat(results[2].Succeeded).IsTrue();
		AssertThat(ctx.IsEliminated(T1)).IsTrue();
		AssertThat(Get(ctx, T3, BuildSpeed)).IsEqual(2f);
		AssertThat(Get(ctx, T2, BuildSpeed)).IsEqual(4f);
		AssertThat(ctx.Revision).IsEqual(revision + 1);
		AssertThat(ctx.PendingCount).IsEqual(0);
	}

	[TestCase]
	public void BatchEvaluationReadsOneRevisionAndMarksMissingTeams()
	{
		var ctx = new TeamContext(Registry());
		ctx.StageGrant(T1, 10, Passive(2f));
		ctx.StageEliminate(T3);
		ctx.Commit(2);
		var output = new float[6];
		var result = ctx.EvaluateBatch(new[] { T1, T2, T3 }, new[] { BuildSpeed, Income }, output);
		AssertThat(result.Error).IsEqual(AttributeError.None);
		AssertThat(result.Revision).IsEqual(ctx.Revision);
		AssertThat(result.Missing).IsEqual(1);
		AssertThat(output[0]).IsEqual(2f);
		AssertThat(output[1]).IsEqual(1f);
		AssertThat(output[2]).IsEqual(1f);
		AssertThat(float.IsNaN(output[4])).IsTrue();
	}

	[TestCase]
	public void TwoContextsReplayingTheSameStagingAgree()
	{
		float Run()
		{
			var ctx = new TeamContext(Registry());
			ctx.StageGrant(T2, 5, Passive(1.3f));
			ctx.StageGrant(T2, 6, new TeamGrant(new[] { new TeamModifier(BuildSpeed, ModifierOp.Add, 0.4f) }));
			ctx.StageGrant(T2, 7, new TeamGrant(new[] { new TeamModifier(BuildSpeed, ModifierOp.Override, 9f, 3) }));
			ctx.Commit(2);
			ctx.TryEvaluate(T2, BuildSpeed, out var v);
			return v;
		}
		AssertThat(Run()).IsEqual(Run());
	}

	private sealed class NoTargets : ITargetSource
	{
		public bool TryGetTarget(EntityId id, out TargetState state)
		{
			state = default;
			return false;
		}
	}

	private sealed class Strike : IAbilityHandler
	{
		public readonly List<AbilityExecution> Runs = new();

		public AbilityHandlerResult Execute(in AbilityExecution execution)
		{
			Runs.Add(execution);
			return AbilityHandlerResult.Ok("boom");
		}
	}

	private sealed class Budget : IAbilityCostPolicy
	{
		public int Balance = 50;
		private int _open;

		public bool TryReserve(EntityId owner, AbilitySpec spec, out long reservation)
		{
			reservation = 1;
			if (Balance < (int)spec.Cost!)
			{
				return false;
			}
			_open = (int)spec.Cost!;
			return true;
		}

		public void Commit(long reservation) => Balance -= _open;

		public void Release(long reservation) { }
	}

	[TestCase]
	public void StrategicActivationRunsThroughTheAbilityRuntimeWithCostCooldownAndResult()
	{
		var strike = new Strike();
		var budget = new Budget();
		var runtime = new AbilityRuntime(new NoTargets(), costs: budget);
		AssertThat(runtime.Register(new AbilitySpec { Id = "airstrike", TargetKind = AbilityTargetKind.None, CooldownTicks = 3, Cost = 30 }, strike)).IsTrue();
		var executor = new AbilityStrategicExecutor(runtime);
		var ctx = new TeamContext(Registry(), executor);
		ctx.StageGrant(T1, 1, new TeamGrant(null, new[] { "airstrike" }));
		ctx.Commit(1);
		AssertThat(executor.TryGetSlot(T1, "airstrike", out _, out _)).IsFalse(); // no slot before the first activation

		void Tick(long tick)
		{
			runtime.ClearResults();
			ctx.Commit(tick);
			runtime.Tick(tick);
		}

		ctx.StageActivate(T1, "airstrike", 7);
		ctx.StageActivate(T2, "airstrike"); // T2 holds no such capability: refused before the runtime
		Tick(2);
		AssertThat(runtime.Results.Count).IsEqual(1);
		AssertThat(runtime.Results[0].Outcome).IsEqual(AbilityOutcome.Succeeded);
		AssertThat(runtime.Results[0].Payload).IsEqual("boom");
		AssertThat(strike.Runs.Count).IsEqual(1);
		AssertThat(strike.Runs[0].Owner).IsEqual(AbilityStrategicExecutor.DefaultOwner(T1));
		AssertThat(budget.Balance).IsEqual(20); // cost committed by the runtime
		AssertThat(executor.TryGetSlot(T1, "airstrike", out var slotOwner, out var slot)).IsTrue();
		AssertThat(slotOwner).IsEqual(AbilityStrategicExecutor.DefaultOwner(T1));
		AssertThat(runtime.CooldownRemaining(slotOwner, slot)).IsEqual(3);

		ctx.StageActivate(T1, "airstrike");
		Tick(3);
		AssertThat(runtime.Results[0].Outcome).IsEqual(AbilityOutcome.OnCooldown);
		AssertThat(budget.Balance).IsEqual(20);

		// Revoking and re-granting the capability does not reset the cooldown.
		ctx.StageRevoke(T1, 1);
		ctx.StageGrant(T1, 2, new TeamGrant(null, new[] { "airstrike" }));
		ctx.StageActivate(T1, "airstrike");
		Tick(4);
		AssertThat(runtime.Results[0].Outcome).IsEqual(AbilityOutcome.OnCooldown);

		ctx.StageActivate(T1, "airstrike"); // cooldown over, but 20 < 30
		Tick(5);
		AssertThat(runtime.Results[0].Outcome).IsEqual(AbilityOutcome.CostRejected);
		AssertThat(strike.Runs.Count).IsEqual(1);

		budget.Balance = 100;
		ctx.StageActivate(T1, "airstrike");
		Tick(6);
		AssertThat(runtime.Results[0].Outcome).IsEqual(AbilityOutcome.Succeeded);
		AssertThat(budget.Balance).IsEqual(70);

		// An unregistered capability is refused by the adapter; elimination drops the team's runtime slots.
		ctx.StageGrant(T1, 3, new TeamGrant(null, new[] { "ghost" }));
		ctx.StageActivate(T1, "ghost");
		AssertThat(ctx.Commit(7)[1].Error).IsEqual(TeamError.ExecutorRefused);
		ctx.StageEliminate(T1);
		ctx.Commit(8);
		AssertThat(executor.TryGetSlot(T1, "airstrike", out _, out _)).IsFalse();
		// The runtime no longer holds T1's slots: a fresh grant under its owner gets slot 0 (a leak would refuse the duplicate).
		var probe = AbilityStrategicExecutor.DefaultOwner(T1);
		AssertThat(runtime.Grant(probe, "airstrike")).IsEqual(0);
		runtime.RemoveOwner(probe);
		ctx.StageGrant(T2, 1, new TeamGrant(null, new[] { "airstrike" }));
		ctx.StageActivate(T2, "airstrike");
		Tick(9);
		AssertThat(runtime.Results[0].Outcome).IsEqual(AbilityOutcome.Succeeded);
		AssertThat(strike.Runs[^1].Owner).IsEqual(AbilityStrategicExecutor.DefaultOwner(T2));
	}

	[TestCase]
	public void PassiveAbilitiesAreRefusedAndPendingRequestsDieWithTheReleasedTeam()
	{
		PassiveProbe.Granted = 0;
		var a = new Strike();
		var b = new Strike();
		var runtime = new AbilityRuntime(new NoTargets());
		runtime.Register(new AbilitySpec { Id = "a", TargetKind = AbilityTargetKind.None }, a);
		runtime.Register(new AbilitySpec { Id = "b", TargetKind = AbilityTargetKind.None }, b);
		runtime.Register(new AbilitySpec { Id = "aura", Passive = true, TargetKind = AbilityTargetKind.None }, new PassiveProbe());
		var ctx = new TeamContext(Registry(), new AbilityStrategicExecutor(runtime));
		ctx.StageGrant(T1, 1, new TeamGrant(null, new[] { "a", "aura" }));
		ctx.Commit(1);

		// A passive is refused before a slot is created, so its effect is never applied.
		ctx.StageActivate(T1, "aura");
		AssertThat(ctx.Commit(2)[0].Error).IsEqual(TeamError.ExecutorRefused);
		AssertThat(PassiveProbe.Granted).IsEqual(0);

		// A request staged before a remap must not run against a slot granted after it.
		ctx.StageActivate(T1, "a");
		ctx.StageRemap(T1, T2);
		ctx.StageGrant(T1, 5, new TeamGrant(null, new[] { "b" }));
		ctx.StageActivate(T1, "b");
		runtime.ClearResults();
		ctx.Commit(3);
		runtime.Tick(3);
		AssertThat(a.Runs.Count).IsEqual(0);
		AssertThat(b.Runs.Count).IsEqual(1);
		AssertThat(runtime.Results.Count).IsEqual(2);
		AssertThat(runtime.Results[0].Outcome).IsEqual(AbilityOutcome.Cancelled);
		AssertThat(runtime.Results[1].Outcome).IsEqual(AbilityOutcome.Succeeded);
	}

	private sealed class PassiveProbe : IAbilityHandler
	{
		public static int Granted;

		public AbilityHandlerResult Execute(in AbilityExecution execution) => AbilityHandlerResult.Ok();

		public void Grant(AbilitySpec spec, EntityId owner) => Granted++;

		public void Revoke(AbilitySpec spec, EntityId owner) { }
	}
}
