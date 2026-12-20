namespace RTSFramework.Tests;

using System.Collections.Generic;
using GdUnit4;
using RTSFramework.Attributes;
using RTSFramework.Players;
using static GdUnit4.Assertions;

/// <summary>M10-04: player/team-scoped modifiers and capability slots, staged at the tick boundary.</summary>
[TestSuite]
[RequireGodotRuntime]
public class PlayerContextTest
{
	private static readonly AttributeId BuildSpeed = new(0);
	private static readonly AttributeId Income = new(1);
	private static readonly PlayerId P1 = new(1);
	private static readonly PlayerId P2 = new(2);
	private static readonly PlayerId P3 = new(3);

	private sealed class RecordingExecutor : IStrategicExecutor
	{
		public readonly List<StrategicActivation> Calls = new();
		public bool Accept = true;

		public bool TryExecute(in StrategicActivation activation, out string reason)
		{
			Calls.Add(activation);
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

	private static PlayerGrant Passive(float factor, AttributeId? attribute = null, params string[] capabilities) =>
		new(new[] { new PlayerModifier(attribute ?? BuildSpeed, ModifierOp.Multiply, factor) }, capabilities);

	/// <summary>P1 and P2 on team 1, P3 on team 2, all committed at tick 1.</summary>
	private static PlayerContext Match(IStrategicExecutor? executor = null)
	{
		var ctx = new PlayerContext(Registry(), executor);
		ctx.StageJoin(P1, 1);
		ctx.StageJoin(P2, 1);
		ctx.StageJoin(P3, 2);
		ctx.Commit(1);
		return ctx;
	}

	private static float Get(PlayerContext ctx, PlayerId p, AttributeId a)
	{
		AssertThat(ctx.TryEvaluate(p, a, out var v)).IsTrue();
		return v;
	}

	[TestCase]
	public void ModifiersAreIsolatedPerPlayerAndPerAttribute()
	{
		var ctx = Match();
		ctx.StageGrant(P1, 10, Passive(1.5f));
		ctx.Commit(2);
		AssertThat(Get(ctx, P1, BuildSpeed)).IsEqual(1.5f);
		AssertThat(Get(ctx, P2, BuildSpeed)).IsEqual(1f); // same team, same "faction": still unaffected
		AssertThat(Get(ctx, P3, BuildSpeed)).IsEqual(1f);
		AssertThat(Get(ctx, P1, Income)).IsEqual(1f);
	}

	[TestCase]
	public void ChangesAreStagedUntilTheTickBoundary()
	{
		var ctx = Match();
		var revision = ctx.Revision;
		ctx.StageGrant(P1, 10, Passive(2f));
		AssertThat(Get(ctx, P1, BuildSpeed)).IsEqual(1f);
		AssertThat(ctx.Revision).IsEqual(revision);
		AssertThat(ctx.PendingCount).IsEqual(1);
		var results = ctx.Commit(2);
		AssertThat(results.Count).IsEqual(1);
		AssertThat(results[0].Succeeded).IsTrue();
		AssertThat(Get(ctx, P1, BuildSpeed)).IsEqual(2f);
		AssertThat(ctx.Revision).IsEqual(revision + 1);
		AssertThat(ctx.PendingCount).IsEqual(0);
	}

	[TestCase]
	public void StagedChangesApplyInStagingOrder()
	{
		var ctx = Match();
		ctx.StageGrant(P1, 10, Passive(2f));
		ctx.StageRevoke(P1, 10);
		ctx.StageGrant(P1, 10, Passive(3f)); // the key is free again
		ctx.Commit(2);
		AssertThat(Get(ctx, P1, BuildSpeed)).IsEqual(3f);

		// Revoke before grant is refused, the later grant still lands.
		var other = Match();
		other.StageRevoke(P1, 10);
		other.StageGrant(P1, 10, Passive(3f));
		var results = other.Commit(2);
		AssertThat(results[0].Error).IsEqual(PlayerError.UnknownGrant);
		AssertThat(results[1].Succeeded).IsTrue();
		AssertThat(Get(other, P1, BuildSpeed)).IsEqual(3f);
	}

	[TestCase]
	public void UnlockAndRevokeCapabilitiesAreRefCountedByGrant()
	{
		var ctx = Match();
		ctx.StageGrant(P1, 10, Passive(1f, null, "airstrike"));
		ctx.StageGrant(P1, 11, new PlayerGrant(null, new[] { "airstrike", "radar" }));
		ctx.Commit(2);
		AssertThat(ctx.HasCapability(P1, "airstrike")).IsTrue();
		AssertThat(ctx.Capabilities(P1)).ContainsExactly("airstrike", "radar");
		AssertThat(ctx.HasCapability(P2, "airstrike")).IsFalse();

		ctx.StageRevoke(P1, 10);
		ctx.Commit(3);
		AssertThat(ctx.HasCapability(P1, "airstrike")).IsTrue(); // still held through grant 11
		ctx.StageRevoke(P1, 11);
		ctx.Commit(4);
		AssertThat(ctx.HasCapability(P1, "airstrike")).IsFalse();
		AssertThat(ctx.Capabilities(P1).Count).IsEqual(0);
		AssertThat(ctx.ModifierCount).IsEqual(0);
	}

	[TestCase]
	public void ActivationRunsAtTheBoundaryInOrderAndNeedsTheCapability()
	{
		var executor = new RecordingExecutor();
		var ctx = Match(executor);
		ctx.StageActivate(P1, "airstrike", 42); // not held yet
		ctx.StageGrant(P1, 10, new PlayerGrant(null, new[] { "airstrike" }));
		ctx.StageActivate(P1, "airstrike", 7);
		ctx.StageRevoke(P1, 10);
		ctx.StageActivate(P1, "airstrike", 8); // revoked in the same boundary, earlier in order
		var results = ctx.Commit(5);
		AssertThat(results[0].Error).IsEqual(PlayerError.CapabilityNotHeld);
		AssertThat(results[2].Succeeded).IsTrue();
		AssertThat(results[4].Error).IsEqual(PlayerError.CapabilityNotHeld);
		AssertThat(executor.Calls.Count).IsEqual(1);
		AssertThat(executor.Calls[0]).IsEqual(new StrategicActivation(5, P1, 1, "airstrike", 7));
	}

	[TestCase]
	public void ExecutorRefusalAndMissingExecutorAreReported()
	{
		var executor = new RecordingExecutor { Accept = false };
		var ctx = Match(executor);
		ctx.StageGrant(P1, 10, new PlayerGrant(null, new[] { "airstrike" }));
		ctx.StageActivate(P1, "airstrike");
		var refused = ctx.Commit(2)[1];
		AssertThat(refused.Error).IsEqual(PlayerError.ExecutorRefused);
		AssertThat(refused.Detail).IsEqual("on cooldown");

		var bare = Match();
		bare.StageGrant(P1, 10, new PlayerGrant(null, new[] { "airstrike" }));
		bare.StageActivate(P1, "airstrike");
		AssertThat(bare.Commit(2)[1].Error).IsEqual(PlayerError.NoExecutor);
	}

	[TestCase]
	public void EliminationRemovesEverythingAndRefusesLaterChanges()
	{
		var executor = new RecordingExecutor();
		var ctx = Match(executor);
		ctx.StageGrant(P1, 10, Passive(2f, null, "airstrike"));
		ctx.StageGrant(P2, 10, Passive(3f));
		ctx.Commit(2);
		AssertThat(ctx.ModifierCount).IsEqual(2);

		ctx.StageEliminate(P1);
		ctx.StageGrant(P1, 11, Passive(2f));
		ctx.StageActivate(P1, "airstrike");
		var results = ctx.Commit(3);
		AssertThat(results[0].Succeeded).IsTrue();
		AssertThat(results[1].Error).IsEqual(PlayerError.PlayerEliminated);
		AssertThat(results[2].Error).IsEqual(PlayerError.PlayerEliminated);
		AssertThat(ctx.ModifierCount).IsEqual(1); // only P2's remains
		AssertThat(ctx.IsActive(P1)).IsFalse();
		AssertThat(ctx.TryEvaluate(P1, BuildSpeed, out _)).IsFalse();
		AssertThat(ctx.HasCapability(P1, "airstrike")).IsFalse();
		AssertThat(executor.Calls.Count).IsEqual(0);
		AssertThat(Get(ctx, P2, BuildSpeed)).IsEqual(3f);

		ctx.StageEliminate(P1);
		AssertThat(ctx.Commit(4)[0].Error).IsEqual(PlayerError.PlayerEliminated);
	}

	[TestCase]
	public void LeaveDeletesTheRecordAndFreesTheId()
	{
		var ctx = Match();
		ctx.StageGrant(P1, 10, Passive(2f));
		ctx.Commit(2);
		ctx.StageLeave(P1);
		ctx.Commit(3);
		AssertThat(ctx.Contains(P1)).IsFalse();
		AssertThat(ctx.ModifierCount).IsEqual(0);
		ctx.StageJoin(P1, 2);
		ctx.Commit(4);
		AssertThat(Get(ctx, P1, BuildSpeed)).IsEqual(1f); // a rejoined id inherits nothing
	}

	[TestCase]
	public void TeamChangeKeepsPlayerGrantsAndSwapsTeamEffects()
	{
		var ctx = Match();
		ctx.StageGrant(P1, 10, Passive(2f, null, "personal"));
		ctx.StageTeamGrant(1, 20, Passive(1.5f, Income, "teamwide"));
		ctx.StageTeamGrant(2, 20, Passive(4f, Income));
		ctx.Commit(2);
		AssertThat(ctx.TryEvaluateTeam(1, Income, out var team1)).IsTrue();
		AssertThat(team1).IsEqual(1.5f);
		AssertThat(ctx.HasCapability(P1, "teamwide")).IsTrue();

		ctx.TryGetPlayerRevision(P1, out var before);
		ctx.TryGetPlayerRevision(P2, out var otherBefore);
		ctx.StageSetTeam(P1, 2);
		ctx.Commit(3);
		AssertThat(ctx.TryGetTeam(P1, out var team)).IsTrue();
		AssertThat(team).IsEqual((ushort)2);
		AssertThat(Get(ctx, P1, BuildSpeed)).IsEqual(2f); // own grant moved with the player
		AssertThat(ctx.HasCapability(P1, "personal")).IsTrue();
		AssertThat(ctx.HasCapability(P1, "teamwide")).IsFalse(); // old team's capability is gone
		AssertThat(ctx.HasCapability(P2, "teamwide")).IsTrue();
		ctx.TryGetPlayerRevision(P1, out var after);
		ctx.TryGetPlayerRevision(P2, out var otherAfter);
		AssertThat(after > before).IsTrue();
		AssertThat(otherAfter).IsEqual(otherBefore); // P2's view did not change
	}

	[TestCase]
	public void TeamScopeIsSweptWhenItsLastActivePlayerLeaves()
	{
		var ctx = Match();
		ctx.StageTeamGrant(2, 20, Passive(4f, Income));
		ctx.Commit(2);
		AssertThat(ctx.ModifierCount).IsEqual(1);
		AssertThat(ctx.TeamScopeCount).IsEqual(1);

		ctx.StageEliminate(P3);
		ctx.Commit(3);
		AssertThat(ctx.ModifierCount).IsEqual(0);
		AssertThat(ctx.TeamScopeCount).IsEqual(0);
		AssertThat(ctx.TryEvaluateTeam(2, Income, out _)).IsFalse();

		// Moving the only member away sweeps too.
		var moved = Match();
		moved.StageTeamGrant(2, 20, Passive(4f, Income));
		moved.StageSetTeam(P3, 1);
		moved.Commit(2);
		AssertThat(moved.ModifierCount).IsEqual(0);
		AssertThat(Get(moved, P3, Income)).IsEqual(1f);
	}

	[TestCase]
	public void TeamGrantNeedsAnActiveMemberAndIsolatesTeams()
	{
		var ctx = Match();
		ctx.StageTeamGrant(9, 20, Passive(2f));
		ctx.StageTeamGrant(1, 20, Passive(2f));
		ctx.StageTeamGrant(1, 20, Passive(2f));
		var results = ctx.Commit(2);
		AssertThat(results[0].Error).IsEqual(PlayerError.UnknownTeam);
		AssertThat(results[1].Succeeded).IsTrue();
		AssertThat(results[2].Error).IsEqual(PlayerError.DuplicateGrant);
		AssertThat(ctx.TryEvaluateTeam(1, BuildSpeed, out var one)).IsTrue();
		AssertThat(one).IsEqual(2f);
		AssertThat(ctx.TryEvaluateTeam(2, BuildSpeed, out var two)).IsTrue();
		AssertThat(two).IsEqual(1f);
	}

	[TestCase]
	public void RevisionsMoveOnlyForAffectedPlayersAndNeverOnReadsOrRefusals()
	{
		var ctx = Match();
		ctx.TryGetPlayerRevision(P1, out var p1);
		ctx.TryGetPlayerRevision(P3, out var p3);
		var revision = ctx.Revision;

		ctx.StageRevoke(P1, 99); // refused
		ctx.Commit(2);
		AssertThat(ctx.Revision).IsEqual(revision);

		ctx.StageTeamGrant(1, 20, Passive(2f));
		ctx.Commit(3);
		ctx.TryGetPlayerRevision(P1, out var p1After);
		ctx.TryGetPlayerRevision(P2, out var p2After);
		ctx.TryGetPlayerRevision(P3, out var p3After);
		AssertThat(p1After > p1).IsTrue();
		AssertThat(p2After).IsEqual(p1After);
		AssertThat(p3After).IsEqual(p3);
		AssertThat(ctx.Revision).IsEqual(revision + 1);
	}

	[TestCase]
	public void ExpiredModifiersLeaveAtTheBoundaryAndBumpTheRevision()
	{
		var ctx = Match();
		var timed = new PlayerGrant(new[] { new PlayerModifier(BuildSpeed, ModifierOp.Multiply, 2f, ExpiresAtTick: 10) });
		ctx.StageGrant(P1, 10, timed);
		ctx.Commit(2);
		ctx.TryGetPlayerRevision(P1, out var before);
		ctx.Commit(9);
		AssertThat(Get(ctx, P1, BuildSpeed)).IsEqual(2f);
		ctx.Commit(10);
		AssertThat(Get(ctx, P1, BuildSpeed)).IsEqual(1f);
		ctx.TryGetPlayerRevision(P1, out var after);
		AssertThat(after > before).IsTrue();
		AssertThat(ctx.ModifierCount).IsEqual(0);
	}

	[TestCase]
	public void InvalidJoinsAndGrantsAreRefusedWithoutChange()
	{
		var ctx = Match();
		var revision = ctx.Revision;
		ctx.StageJoin(PlayerId.None, 1);
		ctx.StageJoin(P1, 1);
		ctx.StageGrant(P1, 10, new PlayerGrant(new[] { new PlayerModifier(new AttributeId(77), ModifierOp.Add, 1f) }));
		ctx.StageGrant(P1, 11, new PlayerGrant(null, new[] { "" }));
		ctx.StageGrant(new PlayerId(50), 12, Passive(2f));
		var results = ctx.Commit(2);
		AssertThat(results[0].Error).IsEqual(PlayerError.InvalidPlayer);
		AssertThat(results[1].Error).IsEqual(PlayerError.PlayerExists);
		AssertThat(results[2].Error).IsEqual(PlayerError.InvalidGrant);
		AssertThat(results[3].Error).IsEqual(PlayerError.InvalidGrant);
		AssertThat(results[4].Error).IsEqual(PlayerError.UnknownPlayer);
		AssertThat(ctx.Revision).IsEqual(revision);
		AssertThat(ctx.ModifierCount).IsEqual(0);
	}

	[TestCase]
	public void BatchEvaluationReadsOneRevisionAndMarksMissingPlayers()
	{
		var ctx = Match();
		ctx.StageGrant(P1, 10, Passive(2f));
		ctx.StageEliminate(P3);
		ctx.Commit(2);
		var players = new[] { P1, P2, P3 };
		var attributes = new[] { BuildSpeed, Income };
		var output = new float[6];
		var result = ctx.EvaluateBatch(players, attributes, output);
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
			var ctx = Match();
			ctx.StageGrant(P2, 5, Passive(1.3f));
			ctx.StageTeamGrant(1, 6, new PlayerGrant(new[] { new PlayerModifier(BuildSpeed, ModifierOp.Add, 0.4f) }));
			ctx.StageGrant(P2, 7, new PlayerGrant(new[] { new PlayerModifier(BuildSpeed, ModifierOp.Override, 9f, 3) }));
			ctx.Commit(2);
			ctx.TryEvaluate(P2, BuildSpeed, out var v);
			return v;
		}
		AssertThat(Run()).IsEqual(Run());
	}
}
