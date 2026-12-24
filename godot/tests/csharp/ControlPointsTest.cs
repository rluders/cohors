namespace Cohors.Tests;

using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Gameplay;
using Cohors.Spatial;
using static GdUnit4.Assertions;

/// <summary>M11-02: discrete control points and capture progress over the ownership authority (M9-03).</summary>
[TestSuite]
public class ControlPointsTest
{
	private static readonly ControlPointId P = new(1);
	private static readonly ControlPointId Q = new(2);

	private static EntityId E(uint index) => new(index, 1);

	private sealed class Owners : IControlPointOwnership
	{
		public readonly Dictionary<int, int> Map = new();
		public bool Reject;
		public int Transfers;
		public int OwnerOf(ControlPointId point) => Map.TryGetValue(point.Value, out var o) ? o : IControlPointOwnership.NoOwner;
		public bool TryTransfer(ControlPointId point, int newOwner, long tick, out string reason)
		{
			reason = Reject ? "immune" : "";
			if (Reject)
			{
				return false;
			}
			Map[point.Value] = newOwner;
			Transfers++;
			return true;
		}
	}

	// Threshold 10, capture 5/tick, neutralize 5/tick, no decay.
	private static readonly ControlPointPolicy Basic = new(10, 5, 5);

	private static (ControlPoints Points, Owners Owners) Make(ControlPointPolicy? policy = null, HashSet<EntityId>? dead = null, int teams = 8)
	{
		var owners = new Owners();
		var points = new ControlPoints(owners, t => t >= 0 && t < teams, id => dead == null || !dead.Contains(id));
		points.Add(P, policy ?? Basic);
		return (points, owners);
	}

	private static List<ControlPointPresence> At(ControlPointId point, int team, params uint[] entities) =>
		entities.Select(i => new ControlPointPresence(point, E(i), team)).ToList();

	[TestCase]
	public void UncontestedCaptureTakesThresholdAndEmitsOnce()
	{
		var (points, owners) = Make();
		points.Evaluate(1, At(P, 2, 1));
		AssertThat(points.Progress(P)).IsEqual(5);
		AssertThat(points.CapturedEvents.Count).IsEqual(0);
		points.Evaluate(2, At(P, 2, 1));
		AssertThat(owners.OwnerOf(P)).IsEqual(2);
		AssertThat(points.CapturedEvents.Count).IsEqual(1);
		AssertThat(points.CapturedEvents[0].Team).IsEqual(2);
		AssertThat(points.TryGetState(P, out var state) && state == ControlPointState.Owned).IsTrue();
		// Holding it changes nothing and emits nothing.
		points.Evaluate(3, At(P, 2, 1));
		AssertThat(points.CapturedEvents.Count).IsEqual(1);
		AssertThat(owners.Transfers).IsEqual(1);
	}

	[TestCase]
	public void ContestedPointPausesAndDoesNotReverse()
	{
		var (points, _) = Make();
		points.Evaluate(1, At(P, 1, 1));
		var both = At(P, 1, 1).Concat(At(P, 2, 2)).ToList();
		points.Evaluate(2, both);
		AssertThat(points.Progress(P)).IsEqual(5);
		AssertThat(points.TryGetState(P, out var state) && state == ControlPointState.Contested).IsTrue();
		points.Evaluate(3, both);
		AssertThat(points.Progress(P)).IsEqual(5);
		// One transition into contested, one out of it.
		points.Evaluate(4, At(P, 1, 1));
		AssertThat(points.StateEvents.Count(e => e.To == ControlPointState.Contested)).IsEqual(1);
		AssertThat(points.Progress(P)).IsEqual(10);
		AssertThat(points.CapturedEvents.Count).IsEqual(1);
		AssertThat(points.CapturedEvents[0].Team).IsEqual(1);
	}

	[TestCase]
	public void ContestResultIsIndependentOfInputOrderAndTeamCount()
	{
		// Five teams, shuffled two ways: same outcome, then one team left wins.
		var forward = new List<ControlPointPresence>();
		for (var t = 0; t < 5; t++) { forward.AddRange(At(P, t, (uint)(10 + t))); }
		var reverse = Enumerable.Reverse(forward).ToList();
		var (a, _) = Make();
		var (b, _) = Make();
		a.Evaluate(1, forward);
		b.Evaluate(1, reverse);
		AssertThat(a.Progress(P)).IsEqual(b.Progress(P));
		AssertThat(a.Progress(P)).IsEqual(0);
		AssertThat(a.StateEvents.Count).IsEqual(1);
		a.Evaluate(2, At(P, 4, 14));
		a.Evaluate(3, At(P, 4, 14));
		AssertThat(a.Owner(P)).IsEqual(4);
	}

	[TestCase]
	public void NeutralizationThenCaptureByEnemy()
	{
		var (held, heldOwners) = Make();
		held.Evaluate(1, At(P, 1, 1));
		held.Evaluate(2, At(P, 1, 1));
		AssertThat(heldOwners.OwnerOf(P)).IsEqual(1);
		held.Evaluate(3, At(P, 2, 2));
		AssertThat(heldOwners.OwnerOf(P)).IsEqual(1);
		AssertThat(held.NeutralizedEvents.Count).IsEqual(0);
		held.Evaluate(4, At(P, 2, 2));
		AssertThat(heldOwners.OwnerOf(P)).IsEqual(IControlPointOwnership.NoOwner);
		AssertThat(held.NeutralizedEvents.Count).IsEqual(1);
		AssertThat(held.NeutralizedEvents[0].PreviousOwner).IsEqual(1);
		held.Evaluate(5, At(P, 2, 2));
		held.Evaluate(6, At(P, 2, 2));
		AssertThat(heldOwners.OwnerOf(P)).IsEqual(2);
		AssertThat(held.CapturedEvents.Count).IsEqual(2);
		AssertThat(held.CapturedEvents[1].PreviousOwner).IsEqual(IControlPointOwnership.NoOwner);
	}

	[TestCase]
	public void OwnerPresenceRestoresPartialProgress()
	{
		var (points, owners) = Make();
		points.Evaluate(1, At(P, 1, 1));
		points.Evaluate(2, At(P, 1, 1));
		points.Evaluate(3, At(P, 2, 2));
		AssertThat(points.Progress(P)).IsEqual(5);
		points.Evaluate(4, At(P, 1, 1));
		AssertThat(points.Progress(P)).IsEqual(10);
		AssertThat(owners.OwnerOf(P)).IsEqual(1);
		AssertThat(points.NeutralizedEvents.Count).IsEqual(0);
	}

	[TestCase]
	public void OtherTeamUndoesProgressBeforeBuildingItsOwn()
	{
		var (points, _) = Make();
		points.Evaluate(1, At(P, 1, 1));
		points.Evaluate(2, At(P, 2, 2));
		AssertThat(points.Progress(P)).IsEqual(0);
		points.Evaluate(3, At(P, 2, 2));
		AssertThat(points.Capturer(P)).IsEqual(2);
		AssertThat(points.Progress(P)).IsEqual(5);
	}

	[TestCase]
	public void InvalidTeamsAndStaleEntitiesAreIgnored()
	{
		var dead = new HashSet<EntityId> { E(3) };
		var (points, _) = Make(null, dead, teams: 4);
		var snapshot = At(P, 9, 1)                        // team out of range
			.Concat(At(P, -1, 2))                         // negative team
			.Concat(At(P, 1, 3))                          // destroyed entity
			.Concat(new[] { new ControlPointPresence(P, EntityId.Invalid, 1) })
			.Concat(At(new ControlPointId(99), 1, 4))     // unknown point
			.ToList();
		points.Evaluate(1, snapshot);
		AssertThat(points.Progress(P)).IsEqual(0);
		AssertThat(points.StateEvents.Count).IsEqual(0);
		// A valid team alone is not contested by the ignored ones.
		points.Evaluate(2, snapshot.Concat(At(P, 2, 5)).ToList());
		AssertThat(points.Progress(P)).IsEqual(5);
	}

	[TestCase]
	public void EntityRemovalEndsPresenceAndContest()
	{
		var dead = new HashSet<EntityId>();
		var (points, _) = Make(null, dead);
		var both = At(P, 1, 1).Concat(At(P, 2, 2)).ToList();
		points.Evaluate(1, both);
		AssertThat(points.TryGetState(P, out var s1) && s1 == ControlPointState.Contested).IsTrue();
		dead.Add(E(2));
		points.Evaluate(2, both);
		AssertThat(points.TryGetState(P, out var s2) && s2 == ControlPointState.Neutral).IsTrue();
		AssertThat(points.Progress(P)).IsEqual(5);
	}

	[TestCase]
	public void DuplicateEntityCountsOnceAndMinPresenceApplies()
	{
		var (points, _) = Make(new ControlPointPolicy(10, 5, 5, MinPresence: 2));
		points.Evaluate(1, At(P, 1, 1, 1));
		AssertThat(points.Progress(P)).IsEqual(0);
		points.Evaluate(2, At(P, 1, 1, 2));
		AssertThat(points.Progress(P)).IsEqual(5);
	}

	[TestCase]
	public void AdvantageScalesRateWithCap()
	{
		var (points, _) = Make(new ControlPointPolicy(100, 1, 1, RatePerExtraUnit: 2, MaxCountedUnits: 3));
		points.Evaluate(1, At(P, 1, 1, 2, 3, 4, 5));
		AssertThat(points.Progress(P)).IsEqual(5); // 1 + 2 * (3 - 1)
	}

	[TestCase]
	public void DecayReturnsPartialProgressToRest()
	{
		var (points, _) = Make(new ControlPointPolicy(10, 5, 5, DecayRate: 2));
		points.Evaluate(1, At(P, 1, 1));
		points.Evaluate(2, new List<ControlPointPresence>());
		AssertThat(points.Progress(P)).IsEqual(3);
		points.Evaluate(3, new List<ControlPointPresence>());
		points.Evaluate(4, new List<ControlPointPresence>());
		AssertThat(points.Progress(P)).IsEqual(0);
		AssertThat(points.Capturer(P)).IsEqual(IControlPointOwnership.NoOwner);
	}

	[TestCase]
	public void RejectedTransferKeepsOwnerAndRetries()
	{
		var (points, owners) = Make();
		owners.Reject = true;
		points.Evaluate(1, At(P, 1, 1));
		points.Evaluate(2, At(P, 1, 1));
		AssertThat(owners.OwnerOf(P)).IsEqual(IControlPointOwnership.NoOwner);
		AssertThat(points.CapturedEvents.Count).IsEqual(0);
		AssertThat(points.RejectedEvents.Count).IsEqual(1);
		AssertThat(points.RejectedEvents[0].Reason).IsEqual("immune");
		owners.Reject = false;
		points.Evaluate(3, At(P, 1, 1));
		AssertThat(owners.OwnerOf(P)).IsEqual(1);
		AssertThat(points.CapturedEvents.Count).IsEqual(1);
	}

	[TestCase]
	public void OwnerComesFromTheAuthorityNotTheCapturePoint()
	{
		var (points, owners) = Make();
		owners.Map[P.Value] = 3; // changed by another system (e.g. an engineer capture)
		AssertThat(points.Owner(P)).IsEqual(3);
		points.Evaluate(1, At(P, 3, 1));
		AssertThat(points.Progress(P)).IsEqual(10);
		AssertThat(points.CapturedEvents.Count).IsEqual(0);
	}

	[TestCase]
	public void LockedFreezesAndDisabledSkipsWithTransitionEventsOnly()
	{
		var (points, _) = Make();
		AssertThat(points.SetLocked(P, true, 1)).IsTrue();
		AssertThat(points.SetLocked(P, true, 1)).IsTrue();
		AssertThat(points.StateEvents.Count).IsEqual(1);
		points.Evaluate(2, At(P, 1, 1));
		AssertThat(points.Progress(P)).IsEqual(0);
		points.SetLocked(P, false, 3);
		points.SetDisabled(P, true, 3);
		points.Evaluate(4, At(P, 1, 1));
		AssertThat(points.Progress(P)).IsEqual(0);
		points.SetDisabled(P, false, 5);
		points.Evaluate(5, At(P, 1, 1));
		AssertThat(points.Progress(P)).IsEqual(5);
		AssertThat(points.SetLocked(new ControlPointId(77), true, 1)).IsFalse();
	}

	[TestCase]
	public void BatchEvaluatesEveryPointAndRegistrationIsValidated()
	{
		var (points, owners) = Make();
		AssertThat(points.Add(P, Basic)).IsFalse();
		AssertThat(points.Add(new ControlPointId(5), new ControlPointPolicy(0, 1, 1))).IsFalse();
		AssertThat(points.Add(new ControlPointId(5), new ControlPointPolicy(5, -1, 1))).IsFalse();
		AssertThat(points.Add(Q, Basic, new PlanePointF(1, 2), E(40))).IsTrue();
		AssertThat(points.Anchor(Q) == E(40)).IsTrue();
		var batch = At(P, 1, 1).Concat(At(Q, 2, 2)).Concat(At(P, 1, 3)).ToList();
		points.Evaluate(1, batch);
		points.Evaluate(2, batch);
		AssertThat(owners.OwnerOf(P)).IsEqual(1);
		AssertThat(owners.OwnerOf(Q)).IsEqual(2);
		AssertThat(points.CapturedEvents.Select(e => e.Point.Value).ToArray()).IsEqual(new[] { 1, 2 });
		points.ClearEvents();
		AssertThat(points.CapturedEvents.Count).IsEqual(0);
	}

	[TestCase]
	public void SpatialAdapterGathersPresenceFromTheIndex()
	{
		var owners = new Owners();
		var teams = new Dictionary<long, int>();
		var points = new ControlPoints(owners);
		points.Add(P, new ControlPointPolicy(10, 5, 5, Radius: 5f), new PlanePointF(0, 0));
		var index = new SpatialHash(8f);
		void Place(uint i, int team, float x, float y)
		{
			var id = E(i).ToGodot();
			teams[id] = team;
			index.Insert(id, x, y);
		}
		Place(1, 1, 1, 1);
		Place(2, 1, 3, 0);
		Place(3, 2, 20, 20);
		Place(4, -1, 0, 1);
		var presence = SpatialPresenceAdapter.Gather(points, index, id => teams[id]);
		AssertThat(presence.Count).IsEqual(2);
		AssertThat(presence.All(p => p.Team == 1 && p.Point == P)).IsTrue();
		points.Evaluate(1, presence);
		AssertThat(points.Progress(P)).IsEqual(5);
	}

	[TestCase]
	public void PreOwnedPointRestsAtThresholdAndNeedsTwoEnemyTicks()
	{
		var owners = new Owners();
		owners.Map[P.Value] = 3;
		var points = new ControlPoints(owners);
		points.Add(P, Basic);
		AssertThat(points.Progress(P)).IsEqual(10);
		AssertThat(points.Capturer(P)).IsEqual(3);
		points.Evaluate(1, At(P, 1, 1));
		AssertThat(owners.OwnerOf(P)).IsEqual(3);
		points.Evaluate(2, At(P, 1, 1));
		AssertThat(owners.OwnerOf(P)).IsEqual(IControlPointOwnership.NoOwner);
	}

	[TestCase]
	public void OwnerResetOutsideTheModuleNeedsTheFullCaptureTime()
	{
		var (points, owners) = Make();
		points.Evaluate(1, At(P, 1, 1));
		points.Evaluate(2, At(P, 1, 1));
		AssertThat(owners.OwnerOf(P)).IsEqual(1);
		owners.Map[P.Value] = IControlPointOwnership.NoOwner; // reset by another system
		points.Evaluate(3, At(P, 1, 1));
		AssertThat(owners.OwnerOf(P)).IsEqual(IControlPointOwnership.NoOwner);
		AssertThat(points.Progress(P)).IsEqual(5);
		points.Evaluate(4, At(P, 1, 1));
		AssertThat(owners.OwnerOf(P)).IsEqual(1);
	}

	[TestCase]
	public void RefusedTransferReportsOncePerStreak()
	{
		var (points, owners) = Make();
		owners.Reject = true;
		for (var t = 1; t <= 6; t++)
		{
			points.Evaluate(t, At(P, 1, 1));
		}
		AssertThat(points.RejectedEvents.Count).IsEqual(1);
	}

	[TestCase]
	public void UnlockDoesNotRestoreStaleContest()
	{
		var (points, _) = Make();
		points.Evaluate(1, At(P, 1, 1).Concat(At(P, 2, 2)).ToList());
		points.SetLocked(P, true, 2);
		points.SetLocked(P, false, 3);
		points.ClearEvents();
		points.Evaluate(4, At(P, 1, 1));
		AssertThat(points.StateEvents.Any(e => e.From == ControlPointState.Contested)).IsFalse();
	}

	[TestCase]
	public void EntityUnderTwoTeamsIsIgnoredNotDoubleCounted()
	{
		var (points, _) = Make();
		var snapshot = At(P, 1, 1).Concat(At(P, 2, 1)).Concat(At(P, 1, 2)).ToList();
		points.Evaluate(1, snapshot);
		AssertThat(points.Progress(P)).IsEqual(5);
		AssertThat(points.Capturer(P)).IsEqual(1);
	}

	[TestCase]
	public void InvalidTeamSampleDoesNotMakeAValidOneAmbiguous()
	{
		var (points, _) = Make();
		points.Evaluate(1, At(P, 1, 1).Concat(At(P, -1, 1)).ToList());
		AssertThat(points.Progress(P)).IsEqual(5);
	}

	[TestCase]
	public void HugeDecayRateDoesNotOverflow()
	{
		var (points, owners) = Make(new ControlPointPolicy(10, 10, 5, DecayRate: int.MaxValue));
		points.Evaluate(1, At(P, 1, 1));
		AssertThat(owners.OwnerOf(P)).IsEqual(1);
		points.Evaluate(2, new List<ControlPointPresence>());
		AssertThat(points.Progress(P)).IsEqual(10);
	}

	[TestCase]
	public void CrowdedPointStillSeesTheContestingTeam()
	{
		var owners = new Owners();
		var teams = new Dictionary<long, int>();
		var points = new ControlPoints(owners);
		points.Add(P, new ControlPointPolicy(10, 5, 5, Radius: 10f), new PlanePointF(0, 0));
		var index = new SpatialHash(8f) { MaxResults = 4 };
		for (uint i = 1; i <= 5; i++)
		{
			teams[E(i).ToGodot()] = 1;
			index.Insert(E(i).ToGodot(), 1, 0);
		}
		teams[E(9).ToGodot()] = 2;
		index.Insert(E(9).ToGodot(), 9, 0);
		var presence = SpatialPresenceAdapter.Gather(points, index, id => teams[id]);
		AssertThat(index.MaxResults).IsEqual(4);
		points.Evaluate(1, presence);
		AssertThat(points.Progress(P)).IsEqual(0);
		AssertThat(points.TryGetState(P, out var state) && state == ControlPointState.Contested).IsTrue();
	}
}
