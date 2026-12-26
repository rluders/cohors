namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using GdUnit4;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Environment;
using Cohors.Movement;
using Cohors.Navigation.Grid;
using static GdUnit4.Assertions;

/// <summary>#452: finding, claiming and re-checking positions in cover over the cover geometry.</summary>
[TestSuite]
public class CoverPositionsTest
{
	// 20x20 grid of 1-unit cells. A wall (blocked cells, unknown height = full occluder) runs along x = 10 from
	// y = 6 to 14. The threat stands west of it; the unit starts east of it, in the open north of the wall's shadow.
	private static readonly CoverThreat West = new(new Vec2(2.5f, 10.5f), 1f);
	// A second threat on the unit's east flank; the flank tests add a second wall along x = 16, y = 5..9, against it.
	private static readonly CoverThreat East = new(new Vec2(19.5f, 4.5f), 1f);
	private static readonly Vec2 Start = new(13.5f, 1.5f);

	private sealed class Fixture
	{
		public readonly NavigationWorld World = new(20, 20, 1f, 8);
		public readonly EnvironmentGeometryPublisher Publisher;
		public readonly CoverReservations Reservations = new();
		public readonly CoverPositionFinder Finder = new();

		public Fixture()
		{
			Publisher = new EnvironmentGeometryPublisher(World);
			for (var y = 6; y <= 14; y++) World.SetBlocked(new CellCoord(10, y), true);
		}

		public SnapshotCoverGeometry Geo => new(Publisher.Commit());

		public void Block(int x, int y, bool blocked = true) => World.SetBlocked(new CellCoord(x, y), blocked);

		public CoverCandidate[] Find(ICoverGeometry geo, CoverPositionRequest request, params CoverThreat[] threats)
		{
			var results = new CoverCandidate[Math.Max(1, request.MaxCandidates)];
			var status = Finder.Find(geo, World, Reservations, request, threats, results, out var count);
			AssertThat(status).IsEqual(EnvironmentQueryStatus.Ok);
			return results.AsSpan(0, count).ToArray();
		}
	}

	private static CoverPositionRequest Request(long unit = 1, float radius = 14f, int max = 8, CoverPositionWeights? weights = null) =>
		new(new EntityId((uint)unit, 1), Start, radius, 1f, 1f, 0f, false, default, 0f, float.PositiveInfinity, max,
			weights ?? new CoverPositionWeights(1f, 0f, 0f));

	private static float ExposureFrom(ICoverGeometry geo, in CoverThreat threat, in CoverCandidate c) =>
		CoverQuery.Evaluate(geo, new CoverRequest(threat.Ground, threat.Height, c.Ground, c.Elevation + 1f, 0f)).Exposure;

	[TestCase]
	public void AWallBetweenUnitAndThreatGivesAPositionBehindIt()
	{
		var f = new Fixture();
		var geo = f.Geo;
		var here = CoverQuery.Evaluate(geo, new CoverRequest(West.Ground, West.Height, Start, 1f, 0f));
		AssertThat(here.Exposure).IsEqual(1f); // the unit starts in the open

		var best = f.Find(geo, Request(), West);
		AssertThat(best.Length).IsEqual(8);
		AssertThat(best[0].Exposure).IsEqual(0f);
		AssertThat(best[0].CellX).IsGreater(10); // on the far side of the wall from the threat
		AssertThat(ExposureFrom(geo, West, best[0])).IsEqual(0f);
		for (var i = 1; i < best.Length; i++)
		{
			// Best first: by score, then by walking distance.
			AssertThat(best[i].Score >= best[i - 1].Score).IsTrue();
			if (best[i].Score == best[i - 1].Score) AssertThat(best[i].WalkDistance >= best[i - 1].WalkDistance).IsTrue();
		}
	}

	[TestCase]
	public void ASecondThreatOnTheFlankChangesTheAnswer()
	{
		var f = new Fixture();
		for (var y = 5; y <= 9; y++) f.Block(16, y);
		var geo = f.Geo;
		var alone = f.Find(geo, Request(), West)[0];
		AssertThat(ExposureFrom(geo, East, alone)).IsGreater(0f); // the first answer is open to the flank

		var both = f.Find(geo, Request(), West, East)[0];
		AssertThat(both.Exposure).IsEqual(0f);
		AssertThat((both.CellX, both.CellY)).IsNotEqual((alone.CellX, alone.CellY));
		AssertThat(ExposureFrom(geo, West, both)).IsEqual(0f);
		AssertThat(ExposureFrom(geo, East, both)).IsEqual(0f);
	}

	[TestCase]
	public void UnreachableCellsAreNeverReturned()
	{
		var f = new Fixture();
		// Box the unit in: x 12..14, y 0..2 is open, the ring around it (and the grid edge) is closed. The wall's
		// shadow stays out of reach.
		for (var x = 11; x <= 15; x++) f.Block(x, 3);
		for (var y = 0; y <= 3; y++)
		{
			f.Block(11, y);
			f.Block(15, y);
		}
		var geo = f.Geo;
		var found = f.Find(geo, Request(max: 400), West);
		AssertThat(found.Length).IsEqual(9);
		foreach (var c in found)
		{
			AssertThat(c.CellX >= 12 && c.CellX <= 14 && c.CellY >= 0 && c.CellY <= 2).IsTrue();
			AssertThat(f.World.IsWalkable(new CellCoord(c.CellX, c.CellY))).IsTrue();
		}
	}

	[TestCase]
	public void TheSearchRadiusIsAWalkingDistance()
	{
		var f = new Fixture();
		var geo = f.Geo;
		var found = f.Find(geo, Request(radius: 2f, max: 400), West);
		AssertThat(found.Length).IsGreater(0);
		foreach (var c in found) AssertThat(c.WalkDistance <= 2f).IsTrue();
		// Nothing within 2 units of walking is behind the wall: the best is still exposed.
		AssertThat(found[0].Exposure).IsGreater(0f);
	}

	[TestCase]
	public void TwoUnitsNeverGetTheSamePosition()
	{
		var f = new Fixture();
		var geo = f.Geo;
		var first = f.Find(geo, Request(unit: 1), West)[0];
		AssertThat(f.Reservations.TryClaim(new EntityId(1, 1), new CoverClaim(first.CellX, first.CellY, 1f, 0f))).IsTrue();
		AssertThat(f.Reservations.TryClaim(new EntityId(2, 1), new CoverClaim(first.CellX, first.CellY, 1f, 0f))).IsFalse();
		var second = f.Find(geo, Request(unit: 2, max: 400), West);
		foreach (var c in second) AssertThat((c.CellX, c.CellY)).IsNotEqual((first.CellX, first.CellY));
		// The unit's own claim is not skipped for itself.
		var own = f.Find(geo, Request(unit: 1), West)[0];
		AssertThat((own.CellX, own.CellY)).IsEqual((first.CellX, first.CellY));

		// Many units through the scheduler, all from the same spot: every one gets its own cell.
		var scheduler = new CoverPositionScheduler();
		for (var i = 10; i < 40; i++) AssertThat(scheduler.Enqueue(Request(unit: i), f.World)).IsTrue();
		var output = new List<CoverAssignment>();
		AssertThat(scheduler.Process(geo, f.Reservations, new[] { West }, 1000, output)).IsEqual(30);
		var cells = new HashSet<(int, int)> { (first.CellX, first.CellY) };
		foreach (var a in output)
		{
			AssertThat(a.Claimed).IsTrue();
			AssertThat(cells.Add((a.Best.CellX, a.Best.CellY))).IsTrue();
			AssertThat(f.Reservations.ClaimantOf(a.Best.CellX, a.Best.CellY)).IsEqual(a.Unit);
		}
	}

	[TestCase]
	public void ReleaseAndANewClaimFreeTheCell()
	{
		var r = new CoverReservations();
		var a = new EntityId(1, 1);
		var b = new EntityId(2, 1);
		AssertThat(r.TryClaim(a, new CoverClaim(3, 3, 1f, 0f))).IsTrue();
		AssertThat(r.TryClaim(a, new CoverClaim(4, 3, 1f, 0f))).IsTrue(); // a new order moves the claim
		AssertThat(r.ClaimantOf(3, 3).IsValid).IsFalse();
		AssertThat(r.TryClaim(b, new CoverClaim(3, 3, 1f, 0f))).IsTrue();
		AssertThat(r.Release(a)).IsTrue();
		AssertThat(r.Release(a)).IsFalse();
		AssertThat(r.ClaimantOf(4, 3).IsValid).IsFalse();
		AssertThat(r.Count).IsEqual(1);
		AssertThat(r.TryClaim(EntityId.Invalid, new CoverClaim(5, 5, 1f, 0f))).IsFalse();
	}

	[TestCase]
	public void ARemovedOccluderInvalidatesThePosition()
	{
		var f = new Fixture();
		var geo = f.Geo;
		var best = f.Find(geo, Request(), West)[0];
		var claim = new CoverClaim(best.CellX, best.CellY, 1f, 0f);
		var held = CoverPositionFinder.CheckClaim(geo, f.World, claim, new[] { West }, 0f);
		AssertThat(held.Status).IsEqual(EnvironmentQueryStatus.Ok);
		AssertThat(held.Protects).IsTrue();

		for (var y = 6; y <= 14; y++) f.Block(10, y, false); // the wall is destroyed
		var after = CoverPositionFinder.CheckClaim(f.Geo, f.World, claim, new[] { West }, 0f);
		AssertThat(after.Protects).IsFalse();
		AssertThat(after.Exposure).IsEqual(1f);
	}

	[TestCase]
	public void AFlankingThreatInvalidatesTheClaim()
	{
		var f = new Fixture();
		var geo = f.Geo;
		var best = f.Find(geo, Request(), West)[0];
		var claim = new CoverClaim(best.CellX, best.CellY, 1f, 0f);
		var flank = new CoverThreat(new Vec2(18.5f, best.Ground.Y), 1f);
		AssertThat(CoverPositionFinder.CheckClaim(geo, f.World, claim, new[] { West }, 0.25f).Protects).IsTrue();
		AssertThat(CoverPositionFinder.CheckClaim(geo, f.World, claim, new[] { West, flank }, 0.25f).Protects).IsFalse();
	}

	[TestCase]
	public void SameInputSameResult()
	{
		var a = new Fixture();
		var b = new Fixture();
		var request = Request(max: 50);
		var first = a.Find(a.Geo, request, West);
		var again = a.Find(a.Geo, request, West);
		var other = b.Find(b.Geo, request, West);
		AssertThat(first.Length).IsEqual(50);
		for (var i = 0; i < first.Length; i++)
		{
			AssertThat(again[i]).IsEqual(first[i]);
			AssertThat(other[i]).IsEqual(first[i]);
		}
		// Equal scores keep a fixed order: walking distance, then cell (y, then x).
		for (var i = 1; i < first.Length; i++)
		{
			var p = first[i - 1];
			var c = first[i];
			if (p.Score == c.Score && p.WalkDistance == c.WalkDistance)
				AssertThat(c.CellY > p.CellY || (c.CellY == p.CellY && c.CellX > p.CellX)).IsTrue();
		}
	}

	[TestCase]
	public void PruningMatchesAFullScan()
	{
		var f = new Fixture();
		for (var y = 5; y <= 9; y++) f.Block(16, y);
		var geo = f.Geo;
		var weights = new CoverPositionWeights(10f, 0.3f, 0f);
		var few = f.Find(geo, Request(max: 5, weights: weights), West, East);
		var all = f.Find(geo, Request(max: 400, weights: weights), West, East);
		AssertThat(all.Length).IsGreater(100);
		for (var i = 0; i < few.Length; i++) AssertThat(few[i]).IsEqual(all[i]);
	}

	[TestCase]
	public void WeightsAreParameters()
	{
		var f = new Fixture();
		var geo = f.Geo;
		// With walking cost alone the unit's own cell wins; with exposure it walks behind the wall.
		var lazy = f.Find(geo, Request(weights: new CoverPositionWeights(0f, 1f, 0f)), West)[0];
		AssertThat(lazy.WalkDistance).IsEqual(0f);
		var careful = f.Find(geo, Request(weights: new CoverPositionWeights(100f, 1f, 0f)), West)[0];
		AssertThat(careful.Exposure).IsEqual(0f);
		AssertThat(careful.WalkDistance).IsGreater(0f);
	}

	[TestCase]
	public void ATargetMustStayInRangeAndInLineOfFire()
	{
		var f = new Fixture();
		var geo = f.Geo;
		// The target stands east; positions must be within 6 units of it and see it from fire height 1.
		var target = new Vec2(17.5f, 8.5f);
		var request = Request(max: 400) with { HasTarget = true, TargetGround = target, TargetHeight = 1f, WeaponRange = 6f };
		var found = f.Find(geo, request, West);
		AssertThat(found.Length).IsGreater(0);
		foreach (var c in found)
		{
			AssertThat(c.TargetDistance <= 6f).IsTrue();
			var line = CoverQuery.Evaluate(geo, new CoverRequest(c.Ground, c.Elevation + 1f, target, 1f, 0f));
			AssertThat(line.Exposure).IsGreater(0f);
		}
		AssertThat(found[0].Exposure).IsEqual(0f);
		// A target out of range of every cell within reach: no candidate at all.
		var hidden = Request(radius: 2f, max: 400) with { HasTarget = true, TargetGround = new Vec2(9.5f, 10.5f), TargetHeight = 1f, WeaponRange = 3f };
		AssertThat(f.Find(geo, hidden, West).Length).IsEqual(0);
	}

	[TestCase]
	public void TheSchedulerKeepsToItsBudget()
	{
		var f = new Fixture();
		var geo = f.Geo;
		var scheduler = new CoverPositionScheduler();
		for (var i = 1; i <= 5; i++) scheduler.Enqueue(Request(unit: i), f.World);
		scheduler.Enqueue(Request(unit: 2, radius: 2f), f.World); // a new order replaces the pending one in place
		AssertThat(scheduler.Pending).IsEqual(5);
		AssertThat(scheduler.Cancel(new EntityId(4, 1))).IsTrue();
		var output = new List<CoverAssignment>();
		AssertThat(scheduler.Process(geo, f.Reservations, new[] { West }, 2, output)).IsEqual(2);
		AssertThat(scheduler.Pending).IsEqual(2);
		AssertThat(output[0].Unit).IsEqual(new EntityId(1, 1));
		AssertThat(output[1].Unit).IsEqual(new EntityId(2, 1));
		AssertThat(output[1].Best.WalkDistance <= 2f).IsTrue();
		output.Clear();
		AssertThat(scheduler.Process(geo, f.Reservations, new[] { West }, 10, output)).IsEqual(2);
		AssertThat(output[0].Unit).IsEqual(new EntityId(3, 1));
		AssertThat(output[1].Unit).IsEqual(new EntityId(5, 1));
		AssertThat(scheduler.Pending).IsEqual(0);
	}

	[TestCase]
	public void InvalidInputIsAStatus()
	{
		var f = new Fixture();
		var geo = f.Geo;
		var results = new CoverCandidate[4];
		AssertThat(f.Finder.Find(geo, f.World, null, Request() with { SearchRadius = float.NaN }, new[] { West }, results, out _))
			.IsEqual(EnvironmentQueryStatus.InvalidInput);
		AssertThat(f.Finder.Find(geo, f.World, null, Request() with { Ground = new Vec2(-4f, 3f) }, new[] { West }, results, out _))
			.IsEqual(EnvironmentQueryStatus.OutOfBounds);
		AssertThat(f.Finder.Find(geo, f.World, null, Request(), new[] { new CoverThreat(new Vec2(50f, 50f), 0f) }, results, out var n))
			.IsEqual(EnvironmentQueryStatus.OutOfBounds);
		AssertThat(n).IsEqual(0);
	}
}
