namespace Cohors.Tests;

using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using Cohors.Unlocks;
using static GdUnit4.Assertions;

/// <summary>M10-06: owner-scoped unlock state.</summary>
[TestSuite]
public class UnlockStateTest
{
	private static readonly TeamId T1 = new(1);
	private static readonly TeamId T2 = new(2);
	private static readonly UnlockId Bow = new("bow");
	private static readonly UnlockId Wall = new("wall");
	private static readonly UnlockId Nope = new("nope");

	private static UnlockState Make(List<UnlockEvent>? events = null) =>
		new(new[] { Bow, Wall }, events == null ? null : (in UnlockEvent e) => events.Add(e));

	[TestCase]
	public void UnlockAndRevokeCommitWithRevisions()
	{
		var s = Make();
		s.Submit(UnlockRequest.Unlocking(T1, Bow));
		var r = s.Step(1)[0];
		AssertThat(r.Status).IsEqual(UnlockStatus.Unlocked);
		AssertThat(r.Revision).IsEqual(1UL);
		AssertThat(s.IsUnlocked(T1, Bow)).IsTrue();
		s.Submit(UnlockRequest.Revoking(T1, Bow));
		r = s.Step(2)[0];
		AssertThat(r.Status).IsEqual(UnlockStatus.Revoked);
		AssertThat(r.Revision).IsEqual(2UL);
		AssertThat(s.IsUnlocked(T1, Bow)).IsFalse();
	}

	[TestCase]
	public void RequestsApplyOnlyAtStep()
	{
		var s = Make();
		s.Submit(UnlockRequest.Unlocking(T1, Bow));
		AssertThat(s.IsUnlocked(T1, Bow)).IsFalse();
		AssertThat(s.StagedCount).IsEqual(1);
		s.Step(1);
		AssertThat(s.IsUnlocked(T1, Bow)).IsTrue();
		AssertThat(s.StagedCount).IsEqual(0);
	}

	[TestCase]
	public void DuplicateRequestsAreIdempotentAndKeepRevision()
	{
		var events = new List<UnlockEvent>();
		var s = Make(events);
		s.SubmitBatch(new[]
		{
			UnlockRequest.Revoking(T1, Bow),
			UnlockRequest.Unlocking(T1, Bow),
			UnlockRequest.Unlocking(T1, Bow),
		});
		var r = s.Step(1);
		AssertThat(r[0].Status).IsEqual(UnlockStatus.AlreadyLocked);
		AssertThat(r[1].Status).IsEqual(UnlockStatus.Unlocked);
		AssertThat(r[2].Status).IsEqual(UnlockStatus.AlreadyUnlocked);
		AssertThat(r[2].Revision).IsEqual(1UL);
		AssertThat(s.GetRevision(T1, Bow)).IsEqual(1UL);
		AssertThat(events.Count).IsEqual(1);
	}

	[TestCase]
	public void UnknownIdFailsWithoutStateOrEvent()
	{
		var events = new List<UnlockEvent>();
		var s = Make(events);
		s.Submit(UnlockRequest.Unlocking(T1, Nope));
		var r = s.Step(1)[0];
		AssertThat(r.Status).IsEqual(UnlockStatus.UnknownUnlock);
		AssertThat(r.Changed).IsFalse();
		AssertThat(s.IsUnlocked(T1, Nope)).IsFalse();
		AssertThat(events.Count).IsEqual(0);
		AssertThat(s.StateHash()).IsEqual(Make().StateHash());
	}

	[TestCase]
	public void StaleRevisionFailsAndReportsCurrent()
	{
		var events = new List<UnlockEvent>();
		var s = Make(events);
		s.Submit(UnlockRequest.Unlocking(T1, Bow, 0));
		s.Step(1);
		s.Submit(UnlockRequest.Revoking(T1, Bow, 0));
		var r = s.Step(2)[0];
		AssertThat(r.Status).IsEqual(UnlockStatus.StaleRevision);
		AssertThat(r.Revision).IsEqual(1UL);
		AssertThat(s.IsUnlocked(T1, Bow)).IsTrue();
		AssertThat(events.Count).IsEqual(1);
		s.Submit(UnlockRequest.Revoking(T1, Bow, r.Revision));
		AssertThat(s.Step(3)[0].Status).IsEqual(UnlockStatus.Revoked);
	}

	[TestCase]
	public void StaleRevisionIsCheckedBeforeDuplicate()
	{
		var s = Make();
		s.Submit(UnlockRequest.Unlocking(T1, Bow));
		s.Step(1);
		s.Submit(UnlockRequest.Unlocking(T1, Bow, 0));
		AssertThat(s.Step(2)[0].Status).IsEqual(UnlockStatus.StaleRevision);
	}

	[TestCase]
	public void TeamsAreIsolated()
	{
		var s = Make();
		s.Submit(UnlockRequest.Unlocking(T1, Bow));
		s.Step(1);
		AssertThat(s.IsUnlocked(T2, Bow)).IsFalse();
		AssertThat(s.GetRevision(T2, Bow)).IsEqual(0UL);
		s.Submit(UnlockRequest.Unlocking(T2, Bow, 0));
		AssertThat(s.Step(2)[0].Status).IsEqual(UnlockStatus.Unlocked);
		s.Submit(UnlockRequest.Revoking(T1, Bow));
		s.Step(3);
		AssertThat(s.IsUnlocked(T1, Bow)).IsFalse();
		AssertThat(s.IsUnlocked(T2, Bow)).IsTrue();
		AssertThat(s.GetUnlocked(T2).Select(u => u.Value).ToArray()).IsEqual(new[] { "bow" });
	}

	[TestCase]
	public void BatchKeepsInputOrderAndFailureDoesNotStopLaterRequests()
	{
		var events = new List<UnlockEvent>();
		var s = Make(events);
		s.SubmitBatch(new[]
		{
			UnlockRequest.Unlocking(T1, Wall),
			UnlockRequest.Unlocking(T1, Nope),
			UnlockRequest.Unlocking(T1, Bow, 5),
			UnlockRequest.Unlocking(T2, Bow),
			UnlockRequest.Revoking(T1, Wall),
		});
		var r = s.Step(7);
		AssertThat(r.Select(x => x.Index).ToArray()).IsEqual(new[] { 0, 1, 2, 3, 4 });
		AssertThat(r.Select(x => x.Status).ToArray()).IsEqual(new[]
		{
			UnlockStatus.Unlocked, UnlockStatus.UnknownUnlock, UnlockStatus.StaleRevision,
			UnlockStatus.Unlocked, UnlockStatus.Revoked,
		});
		AssertThat(r[4].Request).IsEqual(UnlockRequest.Revoking(T1, Wall));
		AssertThat(s.IsUnlocked(T1, Bow)).IsFalse();
		AssertThat(s.IsUnlocked(T2, Bow)).IsTrue();
	}

	[TestCase]
	public void EventsFireOncePerTransitionAfterCommit()
	{
		var seenInSink = new List<bool>();
		UnlockState? s = null;
		var events = new List<UnlockEvent>();
		s = new UnlockState(new[] { Bow, Wall }, (in UnlockEvent e) =>
		{
			events.Add(e);
			// Both transitions are committed before the first event is delivered.
			seenInSink.Add(s!.IsUnlocked(T1, Wall));
		});
		s.SubmitBatch(new[]
		{
			UnlockRequest.Unlocking(T1, Bow),
			UnlockRequest.Unlocking(T1, Wall),
			UnlockRequest.Unlocking(T1, Wall),
		});
		s.Step(4);
		s.Step(5);
		AssertThat(events.Count).IsEqual(2);
		AssertThat(seenInSink.All(x => x)).IsTrue();
		AssertThat(events[0]).IsEqual(new UnlockEvent(1, 4, T1, Bow, true, 1));
		AssertThat(events[1]).IsEqual(new UnlockEvent(2, 4, T1, Wall, true, 1));
	}

	[TestCase]
	public void ReplayWithSameRequestsGivesSameHashEventsAndResults()
	{
		var script = new List<UnlockRequest[]>
		{
			new[] { UnlockRequest.Unlocking(T2, Wall), UnlockRequest.Unlocking(T1, Bow) },
			new[] { UnlockRequest.Revoking(T2, Wall), UnlockRequest.Unlocking(T1, Nope) },
			new[] { UnlockRequest.Unlocking(T1, Wall, 0), UnlockRequest.Unlocking(T2, Wall, 1) },
		};
		(ulong, List<UnlockEvent>, List<UnlockStatus>) Run()
		{
			var events = new List<UnlockEvent>();
			var statuses = new List<UnlockStatus>();
			var s = Make(events);
			for (var tick = 0; tick < script.Count; tick++)
			{
				s.SubmitBatch(script[tick]);
				statuses.AddRange(s.Step((ulong)tick + 1).Select(r => r.Status));
			}
			return (s.StateHash(), events, statuses);
		}
		var a = Run();
		var b = Run();
		AssertThat(a.Item1).IsEqual(b.Item1);
		AssertThat(a.Item2).IsEqual(b.Item2);
		AssertThat(a.Item3).IsEqual(b.Item3);
		AssertThat(a.Item2.Count).IsEqual(4);
	}

	[TestCase]
	public void HashDiffersWhenStateDiffers()
	{
		var a = Make();
		var b = Make();
		a.Submit(UnlockRequest.Unlocking(T1, Bow));
		b.Submit(UnlockRequest.Unlocking(T2, Bow));
		a.Step(1);
		b.Step(1);
		AssertThat(a.StateHash()).IsNotEqual(b.StateHash());
	}
}
