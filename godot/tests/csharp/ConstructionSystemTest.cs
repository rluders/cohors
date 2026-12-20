namespace RTSFramework.Tests;

using System;
using System.Collections.Generic;
using GdUnit4;
using RTSFramework.Construction;
using RTSFramework.Core;
using static GdUnit4.Assertions;

/// <summary>M8-04: placement validation, atomic reservation and the construction-site lifecycle.</summary>
[TestSuite]
public class ConstructionSystemTest
{
	/// <summary>A cell grid adapter: a footprint covers every cell its bounds touch.</summary>
	private sealed class GridWorld : IPlacementWorld
	{
		private readonly int _size;
		private readonly Dictionary<(int, int), long> _cells = new();
		private readonly HashSet<(int, int)> _water = new();
		private long _nextToken = 1;
		public int Queries;

		public GridWorld(int size) { _size = size; }

		public long Revision { get; private set; }

		public int OccupiedCells => _cells.Count;

		public void AddWater(int x, int y) { _water.Add((x, y)); Revision++; }

		private List<(int, int)> Cover(PlacementShape s)
		{
			var cells = new List<(int, int)>();
			var x0 = (int)Math.Floor(s.BoundsMin.X + 1e-9);
			var y0 = (int)Math.Floor(s.BoundsMin.Y + 1e-9);
			var x1 = (int)Math.Ceiling(s.BoundsMax.X - 1e-9);
			var y1 = (int)Math.Ceiling(s.BoundsMax.Y - 1e-9);
			for (var x = x0; x < x1; x++) { for (var y = y0; y < y1; y++) { cells.Add((x, y)); } }
			return cells;
		}

		public FootprintStatus Query(PlacementShape shape)
		{
			Queries++;
			foreach (var c in Cover(shape))
			{
				if (c.Item1 < 0 || c.Item2 < 0 || c.Item1 >= _size || c.Item2 >= _size) { return FootprintStatus.OutOfBounds; }
			}
			foreach (var c in Cover(shape))
			{
				if (_cells.ContainsKey(c) || _water.Contains(c)) { return FootprintStatus.Blocked; }
			}
			return FootprintStatus.Free;
		}

		public bool TryReserve(PlacementShape shape, out ReservationToken token)
		{
			token = ReservationToken.None;
			if (Query(shape) != FootprintStatus.Free) { return false; }
			var id = _nextToken++;
			foreach (var c in Cover(shape)) { _cells[c] = id; }
			Revision++;
			token = new ReservationToken(id);
			return true;
		}

		public bool Release(ReservationToken token)
		{
			var gone = new List<(int, int)>();
			foreach (var kv in _cells) { if (kv.Value == token.Value) { gone.Add(kv.Key); } }
			foreach (var c in gone) { _cells.Remove(c); }
			if (gone.Count > 0) { Revision++; }
			return gone.Count > 0;
		}

		public bool IsReserved(ReservationToken token)
		{
			foreach (var v in _cells.Values) { if (v == token.Value) { return true; } }
			return false;
		}
	}

	/// <summary>A continuous adapter with no grid at all: reservations are boxes.</summary>
	private sealed class BoxWorld : IPlacementWorld
	{
		private readonly Dictionary<long, (PlacementPoint Min, PlacementPoint Max)> _boxes = new();
		private long _next = 100;
		public long Revision { get; private set; }

		public FootprintStatus Query(PlacementShape s)
		{
			foreach (var b in _boxes.Values)
			{
				if (s.BoundsMin.X < b.Max.X && s.BoundsMax.X > b.Min.X && s.BoundsMin.Y < b.Max.Y && s.BoundsMax.Y > b.Min.Y)
				{
					return FootprintStatus.Blocked;
				}
			}
			return FootprintStatus.Free;
		}

		public bool TryReserve(PlacementShape s, out ReservationToken token)
		{
			token = ReservationToken.None;
			if (Query(s) != FootprintStatus.Free) { return false; }
			_boxes[_next] = (s.BoundsMin, s.BoundsMax);
			token = new ReservationToken(_next++);
			Revision++;
			return true;
		}

		public bool Release(ReservationToken t) { var ok = _boxes.Remove(t.Value); if (ok) { Revision++; } return ok; }

		public bool IsReserved(ReservationToken t) => _boxes.ContainsKey(t.Value);
	}

	private static readonly EntityId Owner = new(1, 1);
	private static readonly EntityId BuilderA = new(2, 1);
	private static readonly EntityId BuilderB = new(3, 1);

	private static PlacementRequest Req(long id, double x, double y, double w = 2, double d = 2, double rot = 0, long work = 10) => new()
	{
		RequestId = id, Owner = Owner, DefinitionKey = "barracks", Footprint = Footprint.Rectangle(w, d),
		Position = new PlacementPoint(x, y), RotationRadians = rot, RequiredWork = work,
	};

	private static (ConstructionSystem System, List<ConstructionEvent> Events) Make(IPlacementWorld? world, Func<EntityId, bool>? live = null)
	{
		var events = new List<ConstructionEvent>();
		var system = new ConstructionSystem(new PlacementValidator(world, live), (in ConstructionEvent e) => events.Add(e));
		return (system, events);
	}

	private static int Count(List<ConstructionEvent> events, ConstructionEventKind kind)
	{
		var n = 0;
		foreach (var e in events) { if (e.Kind == kind) { n++; } }
		return n;
	}

	[TestCase]
	public void PreviewDoesNotMutateWorldOrSites()
	{
		var world = new GridWorld(10);
		var (system, events) = Make(world);
		var revision = world.Revision;
		var result = system.Preview(Req(1, 2, 2));
		AssertThat(result.Accepted).IsTrue();
		AssertThat(world.OccupiedCells).IsEqual(0);
		AssertThat(world.Revision).IsEqual(revision);
		AssertThat(system.ActiveSiteCount).IsEqual(0);
		AssertThat(events.Count).IsEqual(0);
		AssertThat(world.Queries).IsGreater(0);
	}

	[TestCase]
	public void CommitReservesTheExactFootprint()
	{
		var world = new GridWorld(10);
		var (system, events) = Make(world);
		var result = system.Commit(Req(1, 2, 2, 2, 2));
		AssertThat(result.Accepted).IsTrue();
		AssertThat(world.OccupiedCells).IsEqual(4);
		system.TryGetSite(result.Site, out var site);
		AssertThat(site.State).IsEqual(ConstructionState.Reserved);
		AssertThat(world.IsReserved(site.Reservation)).IsTrue();
		AssertThat(Count(events, ConstructionEventKind.Placed)).IsEqual(1);
	}

	[TestCase]
	public void OverlapAndAdjacencyAreJudgedConsistently()
	{
		var world = new GridWorld(10);
		var (system, _) = Make(world);
		system.Commit(Req(1, 2, 2));
		var overlap = system.Preview(Req(2, 3, 2));
		AssertThat(overlap.Accepted).IsFalse();
		AssertThat(overlap.Reason).IsEqual(PlacementReason.Occupied);
		// Touching edges is not overlap.
		AssertThat(system.Preview(Req(3, 4, 2)).Accepted).IsTrue();
		// Preview and commit agree.
		AssertThat(system.Commit(Req(2, 3, 2)).Reason).IsEqual(PlacementReason.Occupied);
		AssertThat(system.Commit(Req(3, 4, 2)).Accepted).IsTrue();
	}

	[TestCase]
	public void OutOfBoundsIsReported()
	{
		var (system, _) = Make(new GridWorld(4));
		AssertThat(system.Preview(Req(1, 0, 0)).Reason).IsEqual(PlacementReason.OutOfBounds);
		AssertThat(system.Preview(Req(1, 3.5, 2)).Reason).IsEqual(PlacementReason.OutOfBounds);
	}

	[TestCase]
	public void RotatedFootprintCoversTheRotatedCells()
	{
		var world = new GridWorld(10);
		var (system, _) = Make(world);
		// A 4x2 footprint turned a quarter: 2 wide, 4 tall.
		var result = system.Commit(Req(1, 5, 5, 4, 2, Math.PI / 2));
		AssertThat(result.Accepted).IsTrue();
		AssertThat(world.OccupiedCells).IsEqual(8);
		AssertThat(system.Preview(Req(2, 5, 7.5, 2, 1)).Accepted).IsTrue();   // above the rotated box
		AssertThat(system.Preview(Req(3, 5, 6.5, 2, 1)).Accepted).IsFalse();  // inside the rotated box
		// Unrotated, the same box would have covered x 3..7 only at y 4..6.
		AssertThat(system.Preview(Req(4, 6.5, 5, 1, 1)).Accepted).IsTrue();
	}

	[TestCase]
	public void InvalidTerrainFromAdapterAndConstraintsRejects()
	{
		var world = new GridWorld(10);
		world.AddWater(2, 2);
		var (system, _) = Make(world);
		AssertThat(system.Preview(Req(1, 2.5, 2.5, 1, 1)).Reason).IsEqual(PlacementReason.Occupied);

		system.Validator.AddConstraint(new DelegatePlacementConstraint("slope",
			(r, s) => s.Position.X > 6 ? "too steep" : null));
		system.Validator.AddConstraint(new DelegatePlacementConstraint("territory",
			(r, s) => s.Position.Y < 3 ? "outside territory" : null));
		var result = system.Preview(Req(2, 8, 1, 1, 1));
		AssertThat(result.Accepted).IsFalse();
		AssertThat(result.Reason).IsEqual(PlacementReason.Constraint);
		AssertThat(result.Violations.Count).IsEqual(2);
		AssertThat(result.Violations[0].Source).IsEqual("slope");
		AssertThat(result.Violations[0].Detail).IsEqual("too steep");
		AssertThat(result.Violations[1].Source).IsEqual("territory");
		AssertThat(system.Preview(Req(3, 5, 5, 1, 1)).Accepted).IsTrue();
	}

	[TestCase]
	public void ConstraintsAreEvaluatedForCommitToo()
	{
		var world = new GridWorld(10);
		var (system, _) = Make(world);
		system.Validator.AddConstraint(new DelegatePlacementConstraint("never", (r, s) => "no"));
		AssertThat(system.Commit(Req(1, 5, 5)).Reason).IsEqual(PlacementReason.Constraint);
		AssertThat(world.OccupiedCells).IsEqual(0);
		AssertThat(system.ActiveSiteCount).IsEqual(0);
	}

	[TestCase]
	public void OverlappingCommitsExactlyOneSucceedsAndBatchOrderIsDeterministic()
	{
		var world = new GridWorld(10);
		var (system, _) = Make(world);
		var results = system.CommitBatch(new[] { Req(9, 3, 3), Req(4, 4, 3), Req(7, 8, 8) });
		AssertThat(results.Count).IsEqual(3);
		// Ascending request ID: 4 wins over 9; 7 does not overlap.
		AssertThat(results[0].Accepted).IsTrue();
		AssertThat(results[1].Accepted).IsTrue();
		AssertThat(results[2].Reason).IsEqual(PlacementReason.Occupied);
		AssertThat(results[0].Site.Value).IsEqual(1);
		AssertThat(results[1].Site.Value).IsEqual(2);
		AssertThat(world.OccupiedCells).IsEqual(8);
	}

	[TestCase]
	public void StalePreviewRevisionIsRejectedOnCommit()
	{
		var world = new GridWorld(10);
		var (system, _) = Make(world);
		var preview = system.Preview(Req(1, 2, 2));
		world.AddWater(8, 8); // the world moves on
		var stale = Req(1, 2, 2) with { ExpectedRevision = preview.WorldRevision };
		var result = system.Commit(stale);
		AssertThat(result.Reason).IsEqual(PlacementReason.StaleRevision);
		AssertThat(world.OccupiedCells).IsEqual(0);
		// Pinned to the current revision it goes through.
		AssertThat(system.Commit(stale with { ExpectedRevision = world.Revision }).Accepted).IsTrue();
	}

	[TestCase]
	public void CommitRevalidatesEvenAfterAnAcceptedPreview()
	{
		var world = new GridWorld(10);
		var (system, _) = Make(world);
		AssertThat(system.Preview(Req(1, 2, 2)).Accepted).IsTrue();
		world.AddWater(2, 2);
		AssertThat(system.Commit(Req(1, 2, 2)).Reason).IsEqual(PlacementReason.Occupied);
	}

	[TestCase]
	public void MissingWorldInvalidRequestAndStaleOwnerAreRejected()
	{
		var (none, _) = Make(null);
		AssertThat(none.Preview(Req(1, 2, 2)).Reason).IsEqual(PlacementReason.NoWorld);
		AssertThat(none.Commit(Req(1, 2, 2)).Reason).IsEqual(PlacementReason.NoWorld);

		var (system, _) = Make(new GridWorld(10), id => id != Owner);
		AssertThat(system.Preview(Req(1, 2, 2)).Reason).IsEqual(PlacementReason.StaleOwner);
		var (valid, _) = Make(new GridWorld(10));
		AssertThat(valid.Preview(Req(1, 2, 2, 2, 2) with { RequiredWork = 0 }).Reason).IsEqual(PlacementReason.InvalidRequest);
		AssertThat(valid.Preview(Req(1, 2, 2) with { Footprint = null }).Reason).IsEqual(PlacementReason.InvalidRequest);
		AssertThat(valid.Preview(Req(1, 2, 2) with { DefinitionKey = "" }).Reason).IsEqual(PlacementReason.InvalidRequest);
		AssertThat(valid.Preview(Req(1, double.NaN, 2)).Reason).IsEqual(PlacementReason.InvalidRequest);
	}

	[TestCase]
	public void DuplicateLiveRequestIdIsRejectedUntilTheSiteEnds()
	{
		var world = new GridWorld(10);
		var (system, _) = Make(world);
		var first = system.Commit(Req(1, 2, 2));
		AssertThat(system.Commit(Req(1, 7, 7)).Reason).IsEqual(PlacementReason.DuplicateRequest);
		system.Cancel(first.Site);
		AssertThat(system.Commit(Req(1, 7, 7)).Accepted).IsTrue();
	}

	[TestCase]
	public void CancelReleasesTheReservationOnce()
	{
		var world = new GridWorld(10);
		var (system, events) = Make(world);
		var site = system.Commit(Req(1, 2, 2)).Site;
		AssertThat(system.Cancel(site, "changed mind")).IsTrue();
		AssertThat(world.OccupiedCells).IsEqual(0);
		AssertThat(system.Cancel(site)).IsFalse();
		AssertThat(system.Fail(site)).IsFalse();
		AssertThat(Count(events, ConstructionEventKind.Cancelled)).IsEqual(1);
		AssertThat(events[^1].ReservationReleased).IsTrue();
		AssertThat(events[^1].Detail).IsEqual("changed mind");
		AssertThat(system.ActiveSiteCount).IsEqual(0);
		// The space is free again.
		AssertThat(system.Commit(Req(2, 2, 2)).Accepted).IsTrue();
	}

	[TestCase]
	public void FailureMidConstructionReleasesTheReservation()
	{
		var world = new GridWorld(10);
		var (system, events) = Make(world);
		var site = system.Commit(Req(1, 2, 2)).Site;
		system.Contribute(site, BuilderA, 3, 1);
		AssertThat(system.Fail(site, "destroyed")).IsTrue();
		AssertThat(world.OccupiedCells).IsEqual(0);
		AssertThat(Count(events, ConstructionEventKind.Failed)).IsEqual(1);
		AssertThat(events[^1].Site.State).IsEqual(ConstructionState.Failed);
		AssertThat(events[^1].Site.CompletedWork).IsEqual(3);
		AssertThat(system.Contribute(site, BuilderA, 1, 2).Status).IsEqual(ContributionStatus.UnknownSite);
	}

	[TestCase]
	public void BuilderContributionsProgressAndCompleteOnce()
	{
		var world = new GridWorld(10);
		var (system, events) = Make(world);
		var site = system.Commit(Req(1, 2, 2, work: 10)).Site;
		var first = system.Contribute(site, BuilderA, 4, 1);
		AssertThat(first.Ok).IsTrue();
		AssertThat(first.Site.State).IsEqual(ConstructionState.UnderConstruction);
		AssertThat(first.Site.Progress).IsEqual(0.4);
		AssertThat(system.Contribute(site, BuilderB, 4, 1).Ok).IsTrue();   // other builder, same tick
		var last = system.Contribute(site, BuilderA, 50, 2);               // clamped to the 2 left
		AssertThat(last.Applied).IsEqual(2);
		AssertThat(last.Site.State).IsEqual(ConstructionState.Completed);
		AssertThat(Count(events, ConstructionEventKind.Started)).IsEqual(1);
		AssertThat(Count(events, ConstructionEventKind.Completed)).IsEqual(1);
		// Completion keeps the occupancy for the host and never releases it.
		AssertThat(events[^1].Site.CompletedWork).IsEqual(10);
		AssertThat(events[^1].ReservationReleased).IsFalse();
		AssertThat(world.IsReserved(events[^1].Site.Reservation)).IsTrue();
		AssertThat(world.OccupiedCells).IsEqual(4);
		// Nothing more can happen to it.
		AssertThat(system.Contribute(site, BuilderA, 1, 3).Status).IsEqual(ContributionStatus.UnknownSite);
		AssertThat(system.Cancel(site)).IsFalse();
		AssertThat(world.OccupiedCells).IsEqual(4);
		AssertThat(Count(events, ConstructionEventKind.Completed)).IsEqual(1);
	}

	[TestCase]
	public void ContributionsRejectBadInputAndDeduplicate()
	{
		var (system, _) = Make(new GridWorld(10));
		var site = system.Commit(Req(1, 2, 2, work: 10)).Site;
		AssertThat(system.Contribute(site, BuilderA, 0, 1).Status).IsEqual(ContributionStatus.InvalidAmount);
		AssertThat(system.Contribute(site, BuilderA, -5, 1).Status).IsEqual(ContributionStatus.InvalidAmount);
		AssertThat(system.Contribute(site, EntityId.Invalid, 1, 1).Status).IsEqual(ContributionStatus.InvalidBuilder);
		AssertThat(system.Contribute(new ConstructionSiteId(99), BuilderA, 1, 1).Status).IsEqual(ContributionStatus.UnknownSite);
		AssertThat(system.Contribute(site, BuilderA, 3, 5).Ok).IsTrue();
		AssertThat(system.Contribute(site, BuilderA, 3, 5).Status).IsEqual(ContributionStatus.Duplicate);
		AssertThat(system.Contribute(site, BuilderA, 3, 4).Status).IsEqual(ContributionStatus.StaleTick);
		system.TryGetSite(site, out var info);
		AssertThat(info.CompletedWork).IsEqual(3);
		AssertThat(info.State).IsEqual(ConstructionState.UnderConstruction);
	}

	[TestCase]
	public void SimulationStepsAdvancePassiveSitesDeterministically()
	{
		var world = new GridWorld(10);
		var (system, events) = Make(world);
		var a = system.Commit(Req(1, 2, 2, work: 6) with { PassiveWorkPerTick = 2 }).Site;
		var b = system.Commit(Req(2, 6, 6, work: 3) with { PassiveWorkPerTick = 2 }).Site;
		var idle = system.Commit(Req(3, 8, 2, work: 3)).Site;
		AssertThat(system.Step()).IsEqual(0);
		AssertThat(system.Step()).IsEqual(1); // b: 2+1 clamped -> done
		AssertThat(system.Step()).IsEqual(1); // a: 6
		AssertThat(system.Tick).IsEqual(3UL);
		AssertThat(system.TryGetSite(idle, out var idleInfo)).IsTrue();
		AssertThat(idleInfo.CompletedWork).IsEqual(0);
		var completed = new List<ConstructionSiteId>();
		foreach (var e in events) { if (e.Kind == ConstructionEventKind.Completed) { completed.Add(e.Site.Id); } }
		AssertThat(completed).ContainsExactly(b, a);
		AssertThat(system.ActiveSiteCount).IsEqual(1);
		// A tick stamp on the completion event.
		AssertThat(events[^1].Tick).IsEqual(2UL);
	}

	[TestCase]
	public void SitesCompleteInIdOrderWithinOneStep()
	{
		var (system, events) = Make(new GridWorld(10));
		system.Commit(Req(1, 2, 2, work: 1) with { PassiveWorkPerTick = 1 });
		system.Commit(Req(2, 5, 5, work: 1) with { PassiveWorkPerTick = 1 });
		system.Commit(Req(3, 8, 8, work: 1) with { PassiveWorkPerTick = 1 });
		AssertThat(system.Step()).IsEqual(3);
		var ids = new List<long>();
		foreach (var e in events) { if (e.Kind == ConstructionEventKind.Completed) { ids.Add(e.Site.Id.Value); } }
		AssertThat(ids).ContainsExactly(1L, 2L, 3L);
	}

	[TestCase]
	public void SinkCancellingOnStartedPreventsCompletion()
	{
		var world = new GridWorld(10);
		var events = new List<ConstructionEvent>();
		ConstructionSystem? system = null;
		system = new ConstructionSystem(new PlacementValidator(world), (in ConstructionEvent e) =>
		{
			events.Add(e);
			if (e.Kind == ConstructionEventKind.Started) { system!.Cancel(e.Site.Id); }
		});
		var site = system.Commit(Req(1, 2, 2, work: 10)).Site;
		system.Contribute(site, BuilderA, 10, 1); // the full amount in one go
		var kinds = new List<ConstructionEventKind>();
		foreach (var e in events) { kinds.Add(e.Kind); }
		AssertThat(kinds).ContainsExactly(ConstructionEventKind.Placed, ConstructionEventKind.Started, ConstructionEventKind.Cancelled);
		AssertThat(world.OccupiedCells).IsEqual(0);
	}

	[TestCase]
	public void SinkCancellingDuringStepDoesNotSkipOtherSites()
	{
		var world = new GridWorld(10);
		var events = new List<ConstructionEvent>();
		ConstructionSystem? system = null;
		system = new ConstructionSystem(new PlacementValidator(world), (in ConstructionEvent e) =>
		{
			events.Add(e);
			if (e.Kind == ConstructionEventKind.Started && e.Site.Id.Value == 1) { system!.Cancel(e.Site.Id); }
		});
		var a = system.Commit(Req(1, 2, 2, work: 5) with { PassiveWorkPerTick = 1 }).Site;
		var b = system.Commit(Req(2, 5, 5, work: 5) with { PassiveWorkPerTick = 1 }).Site;
		var c = system.Commit(Req(3, 8, 8, work: 5) with { PassiveWorkPerTick = 1 }).Site;
		system.Step();
		AssertThat(system.TryGetSite(a, out _)).IsFalse();
		system.TryGetSite(b, out var bi);
		system.TryGetSite(c, out var ci);
		AssertThat(bi.CompletedWork).IsEqual(1);
		AssertThat(ci.CompletedWork).IsEqual(1);
	}

	[TestCase]
	public void SameLogicRunsOnAGridlessWorldAnd3DGroundPlane()
	{
		var world = new BoxWorld();
		var (system, _) = Make(world);
		// 3D hosts map XZ onto the same ground plane.
		var at = PlacementPoint.FromXZ(10.25, -4.5);
		var first = system.Commit(Req(1, at.X, at.Y, 3, 3));
		AssertThat(first.Accepted).IsTrue();
		AssertThat(system.Commit(Req(2, 11, -4, 3, 3)).Reason).IsEqual(PlacementReason.Occupied);
		AssertThat(system.Commit(Req(3, 14, -4.5, 3, 3)).Accepted).IsTrue();
		system.Cancel(first.Site);
		AssertThat(system.Commit(Req(4, 11, -4, 3, 3)).Accepted).IsTrue();
	}

	[TestCase]
	public void AdapterThatRefusesTheReservationLeavesNothingBehind()
	{
		var world = new RefusingWorld();
		var (system, events) = Make(world);
		var result = system.Commit(Req(1, 2, 2));
		AssertThat(result.Reason).IsEqual(PlacementReason.ReservationFailed);
		AssertThat(system.ActiveSiteCount).IsEqual(0);
		AssertThat(events.Count).IsEqual(0);
		AssertThat(system.Commit(Req(1, 2, 2)).Reason).IsEqual(PlacementReason.ReservationFailed); // id not burned
	}

	/// <summary>Query says free, but another thread/host actor wins the reservation.</summary>
	private sealed class RefusingWorld : IPlacementWorld
	{
		public long Revision => 1;
		public FootprintStatus Query(PlacementShape shape) => FootprintStatus.Free;
		public bool TryReserve(PlacementShape shape, out ReservationToken token) { token = ReservationToken.None; return false; }
		public bool Release(ReservationToken token) => false;
		public bool IsReserved(ReservationToken token) => false;
	}

	[TestCase]
	public void FootprintValidationAndExactQuarterTurns()
	{
		AssertThat(new Footprint(new[] { new PlacementPoint(0, 0), new PlacementPoint(1, 1) }).Validate()).IsNotEmpty();
		AssertThat(new Footprint(new[] { new PlacementPoint(0, 0), new PlacementPoint(1, 1), new PlacementPoint(2, 2) }).Validate()).IsNotEmpty();
		AssertThat(Footprint.Rectangle(2, 4).Validate()).IsEmpty();
		var turned = Footprint.Rectangle(4, 2).ToWorld(new PlacementPoint(10, 10), Math.PI / 2);
		AssertThat(turned.BoundsMin).IsEqual(new PlacementPoint(9, 8));
		AssertThat(turned.BoundsMax).IsEqual(new PlacementPoint(11, 12));
	}
}
