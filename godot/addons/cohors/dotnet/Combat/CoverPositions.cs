namespace Cohors.Combat;

using System;
using System.Collections.Generic;
using Cohors.Core;
using Cohors.Environment;
using Cohors.Movement;
using Cohors.Navigation.Grid;

/// <summary>A position a unit wants cover from: ground position and absolute height (3D y; 0 in 2D).</summary>
public readonly record struct CoverThreat(Vec2 Ground, float Height);

/// <summary>
/// How a cover search ranks its candidates (#452). Score = <see cref="Exposure"/> × exposure +
/// <see cref="WalkDistance"/> × walking distance + <see cref="TargetDistance"/> × distance to the target;
/// lower is better. Cohors ships no balance: <see cref="Default"/> ranks by exposure alone. A negative weight
/// prefers the larger value (a negative <see cref="TargetDistance"/> keeps away from the target).
/// </summary>
public readonly record struct CoverPositionWeights(float Exposure, float WalkDistance, float TargetDistance)
{
	public static readonly CoverPositionWeights Default = new(1f, 0f, 0f);

	public bool IsFinite => float.IsFinite(Exposure) && float.IsFinite(WalkDistance) && float.IsFinite(TargetDistance);
}

/// <summary>
/// One cover search (#452). <see cref="Ground"/> is where the unit is; <see cref="SearchRadius"/> is the
/// farthest walking distance to a candidate. <see cref="CoverHeight"/> is the height above the ground of the
/// body to hide; <see cref="UnitRadius"/> its footprint (both feed <see cref="CoverQuery"/> from each threat).
/// With <see cref="HasTarget"/>, a candidate must be within <see cref="WeaponRange"/> of the target and have a
/// line of fire to it from <see cref="FireHeight"/> above the ground. <see cref="MaxCandidates"/> caps the answer.
/// <see cref="Unit"/> owns the search: cells claimed by any other entity are skipped, its own claim is not.
/// </summary>
public readonly record struct CoverPositionRequest(
	EntityId Unit,
	Vec2 Ground,
	float SearchRadius,
	float CoverHeight,
	float FireHeight,
	float UnitRadius,
	bool HasTarget,
	Vec2 TargetGround,
	float TargetHeight,
	float WeaponRange,
	int MaxCandidates,
	CoverPositionWeights Weights);

/// <summary>
/// A candidate position: a cell, its centre on the ground plane and its ground elevation, the worst exposure
/// over all threats (in [0,1]; 0 without threats), the walking distance from the unit, the straight distance
/// to the target (0 without one) and the score it was ranked by.
/// </summary>
public readonly record struct CoverCandidate(
	int CellX, int CellY, Vec2 Ground, float Elevation, float Exposure, float WalkDistance, float TargetDistance, float Score);

/// <summary>A claimed cell, with the body it protects (for <see cref="CoverPositionFinder.CheckClaim"/>).</summary>
public readonly record struct CoverClaim(int CellX, int CellY, float CoverHeight, float UnitRadius);

/// <summary>Whether a claimed position still protects: the worst exposure now, and whether it is at most the limit.</summary>
public readonly record struct CoverClaimCheck(EnvironmentQueryStatus Status, float Exposure, bool Protects);

/// <summary>
/// Claimed cover positions (#452): at most one cell per entity and one entity per cell. A new claim by the same
/// entity (a new order) replaces its old one; <see cref="Release"/> frees it on death or on request. Searches
/// skip cells claimed by others. Plain state, no events; main thread only.
/// </summary>
public sealed class CoverReservations
{
	private readonly Dictionary<long, EntityId> _byCell = new();
	private readonly Dictionary<EntityId, CoverClaim> _byEntity = new();

	public int Count => _byEntity.Count;

	/// <summary>Claims a cell for <paramref name="entity"/>. False for an invalid entity or a cell another entity holds.</summary>
	public bool TryClaim(EntityId entity, in CoverClaim claim)
	{
		if (!entity.IsValid) return false;
		var key = Key(claim.CellX, claim.CellY);
		if (_byCell.TryGetValue(key, out var holder) && holder != entity) return false;
		Release(entity);
		_byCell[key] = entity;
		_byEntity[entity] = claim;
		return true;
	}

	/// <summary>Frees the entity's claim. False when it held none.</summary>
	public bool Release(EntityId entity)
	{
		if (!_byEntity.Remove(entity, out var old)) return false;
		_byCell.Remove(Key(old.CellX, old.CellY));
		return true;
	}

	public void Clear()
	{
		_byCell.Clear();
		_byEntity.Clear();
	}

	public bool TryGetClaim(EntityId entity, out CoverClaim claim) => _byEntity.TryGetValue(entity, out claim);

	/// <summary>The entity holding a cell, or <see cref="EntityId.Invalid"/>.</summary>
	public EntityId ClaimantOf(int x, int y) => _byCell.TryGetValue(Key(x, y), out var e) ? e : EntityId.Invalid;

	/// <summary>True when an entity other than <paramref name="self"/> holds the cell.</summary>
	public bool IsClaimedByOther(int x, int y, EntityId self) =>
		_byCell.Count > 0 && _byCell.TryGetValue(Key(x, y), out var e) && e != self;

	private static long Key(int x, int y) => ((long)x << 32) | (uint)y;
}

/// <summary>
/// Finds positions in cover (#452) over the existing cover geometry. A pure query apart from its reusable scratch
/// buffers (one finder per thread; no allocation once they have grown): it reads the geometry, the walk grid and
/// the reservations, and never mutates them.
///
/// Reach: a Dijkstra search from the unit's cell over the walk grid (the unit's movement domain, same layout as
/// the geometry), eight neighbours with no corner cutting, step length = cell size (√2 diagonally), bounded by
/// the search radius. Only walkable cells are candidates; the unit's own cell is searched from even when it is
/// blocked. Navigation cost multipliers are not read: walking distance is geometric.
///
/// Exposure: <see cref="CoverQuery.Evaluate"/> from every threat to the candidate's centre, at the cell's ground
/// elevation plus <c>CoverHeight</c>, footprint <c>UnitRadius</c>; the candidate keeps the worst (largest)
/// exposure. Target: within range and a clear centre ray (<see cref="CoverQuery"/> exposure &gt; 0) from the
/// cell at elevation plus <c>FireHeight</c> to the target height.
///
/// Order: ascending score, then walking distance, then cell (y, then x). Candidates are scored cheapest bound
/// first and the search stops once no unscored cell can beat the last kept one; a candidate stops tracing threats once
/// its score already loses. The result equals a full scan.
/// </summary>
public sealed class CoverPositionFinder
{
	private static readonly (int Dx, int Dy)[] Steps = { (1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, 1), (1, -1), (-1, -1) };
	private const float Sqrt2 = 1.41421356f;

	private readonly PriorityQueue<int, (float Distance, int Index)> _open = new();
	private float[] _distance = Array.Empty<float>();
	private bool[] _settled = Array.Empty<bool>();
	private int[] _order = Array.Empty<int>();
	private Bound[] _bounds = Array.Empty<Bound>();
	private CoverCandidate[] _kept = Array.Empty<CoverCandidate>();

	/// <summary>Cells whose exposure was evaluated by the last search (for benchmarks and tests).</summary>
	public int LastEvaluated { get; private set; }

	/// <summary>
	/// Writes the best candidates, best first, into <paramref name="results"/> and returns how many. The count is
	/// at most <c>MaxCandidates</c> and the span length. A non-Ok status writes nothing.
	/// </summary>
	public EnvironmentQueryStatus Find(ICoverGeometry geometry, NavigationWorld walk, CoverReservations? reservations,
		in CoverPositionRequest request, ReadOnlySpan<CoverThreat> threats, Span<CoverCandidate> results, out int count)
	{
		count = 0;
		LastEvaluated = 0;
		var status = Validate(geometry, walk, request, threats);
		if (status != EnvironmentQueryStatus.Ok) return status;
		var limit = Math.Min(request.MaxCandidates, results.Length);
		if (limit <= 0) return EnvironmentQueryStatus.Ok;

		var start = walk.WorldToCell(request.Ground.X, request.Ground.Y);
		var size = walk.CellSize;
		var reach = (int)MathF.Ceiling(request.SearchRadius / size);
		var minX = Math.Max(0, start.X - reach);
		var minY = Math.Max(0, start.Y - reach);
		var width = Math.Min(walk.WidthCells - 1, start.X + reach) - minX + 1;
		var height = Math.Min(walk.HeightCells - 1, start.Y + reach) - minY + 1;
		var reached = Reach(walk, start, minX, minY, width, height, request.SearchRadius);

		// Bound every reachable candidate by the score it would have at its best exposure.
		var bounds = 0;
		var bestExposure = request.Weights.Exposure >= 0f ? 0f : 1f;
		for (var i = 0; i < reached; i++)
		{
			var local = _order[i];
			var x = minX + local % width;
			var y = minY + local / width;
			if (reservations != null && reservations.IsClaimedByOther(x, y, request.Unit)) continue;
			var centre = Centre(walk, x, y);
			var targetDistance = 0f;
			if (request.HasTarget)
			{
				targetDistance = Distance(centre, request.TargetGround);
				if (targetDistance > request.WeaponRange) continue;
			}
			var walked = _distance[local];
			var partial = request.Weights.WalkDistance * walked + request.Weights.TargetDistance * targetDistance;
			Grow(ref _bounds, bounds + 1);
			_bounds[bounds++] = new Bound(partial + request.Weights.Exposure * bestExposure, partial, walked, targetDistance, y * walk.WidthCells + x, x, y);
		}
		Array.Sort(_bounds, 0, bounds, BoundOrder.Instance);

		Grow(ref _kept, limit);
		var kept = 0;
		for (var i = 0; i < bounds; i++)
		{
			ref readonly var b = ref _bounds[i];
			if (kept == limit && b.LowerScore > _kept[kept - 1].Score) break;
			var centre = Centre(walk, b.X, b.Y);
			var elevation = geometry.GetCell(b.X, b.Y).GroundElevation;
			if (request.HasTarget && !HasLineOfFire(geometry, centre, elevation + request.FireHeight, request.TargetGround, request.TargetHeight)) continue;
			LastEvaluated++;
			// Once the list is full, a candidate whose score already exceeds the last kept one cannot get in: exposure
			// only grows with more threats, so the remaining threats need not be traced.
			var cutoff = kept == limit && request.Weights.Exposure > 0f ? _kept[kept - 1].Score : float.PositiveInfinity;
			var exposure = WorstExposure(geometry, centre, elevation + request.CoverHeight, request.UnitRadius, threats,
				b.Partial, request.Weights.Exposure, cutoff);
			var candidate = new CoverCandidate(b.X, b.Y, centre, elevation, exposure, b.Walk, b.Target, b.Partial + request.Weights.Exposure * exposure);
			kept = Insert(candidate, kept, limit, walk.WidthCells);
		}

		for (var i = 0; i < kept; i++) results[i] = _kept[i];
		count = kept;
		return EnvironmentQueryStatus.Ok;
	}

	/// <summary>
	/// The cheap re-check of a claim: the worst exposure of the claimed cell from the present threats, and whether
	/// it is at most <paramref name="maxExposure"/>. A removed occluder or a threat on the flank raises it.
	/// </summary>
	public static CoverClaimCheck CheckClaim(ICoverGeometry geometry, NavigationWorld walk, in CoverClaim claim,
		ReadOnlySpan<CoverThreat> threats, float maxExposure)
	{
		if (!float.IsFinite(maxExposure)) return new CoverClaimCheck(EnvironmentQueryStatus.InvalidInput, 0f, false);
		var status = ValidateThreats(geometry, threats);
		if (status != EnvironmentQueryStatus.Ok) return new CoverClaimCheck(status, 0f, false);
		if (!walk.InBounds(new CellCoord(claim.CellX, claim.CellY))) return new CoverClaimCheck(EnvironmentQueryStatus.OutOfBounds, 0f, false);
		var centre = Centre(walk, claim.CellX, claim.CellY);
		var elevation = geometry.GetCell(claim.CellX, claim.CellY).GroundElevation;
		var exposure = WorstExposure(geometry, centre, elevation + claim.CoverHeight, claim.UnitRadius, threats);
		return new CoverClaimCheck(EnvironmentQueryStatus.Ok, exposure, exposure <= maxExposure);
	}

	/// <summary>The worst (largest) exposure of a body at <paramref name="ground"/> and absolute <paramref name="height"/> over the threats; 0 without threats.</summary>
	public static float WorstExposure(ICoverGeometry geometry, Vec2 ground, float height, float radius, ReadOnlySpan<CoverThreat> threats) =>
		WorstExposure(geometry, ground, height, radius, threats, 0f, 0f, float.PositiveInfinity);

	/// <summary>As above, but stops early once <c>partial + weight × worst</c> exceeds <paramref name="cutoff"/> (the result is then a lower bound that already loses).</summary>
	private static float WorstExposure(ICoverGeometry geometry, Vec2 ground, float height, float radius, ReadOnlySpan<CoverThreat> threats,
		float partial, float weight, float cutoff)
	{
		var worst = 0f;
		foreach (var threat in threats)
		{
			var r = CoverQuery.Evaluate(geometry, new CoverRequest(threat.Ground, threat.Height, ground, height, radius));
			if (r.Status == EnvironmentQueryStatus.Ok && r.Exposure > worst)
			{
				worst = r.Exposure;
				if (worst >= 1f || partial + weight * worst > cutoff) break;
			}
		}
		return worst;
	}

	/// <summary>Dijkstra over the window; fills <see cref="_order"/> with the walkable cells reached, returns how many.</summary>
	private int Reach(NavigationWorld walk, CellCoord start, int minX, int minY, int width, int height, float radius)
	{
		var cells = width * height;
		Grow(ref _distance, cells);
		Grow(ref _settled, cells);
		Grow(ref _order, cells);
		Array.Fill(_distance, float.PositiveInfinity, 0, cells);
		Array.Clear(_settled, 0, cells);
		_open.Clear();
		var size = walk.CellSize;
		var first = (start.Y - minY) * width + (start.X - minX);
		_distance[first] = 0f;
		_open.Enqueue(first, (0f, first));
		var reached = 0;
		while (_open.TryDequeue(out var local, out var key))
		{
			if (_settled[local]) continue;
			_settled[local] = true;
			var x = minX + local % width;
			var y = minY + local / width;
			var walkable = walk.IsWalkable(new CellCoord(x, y));
			if (walkable) _order[reached++] = local;
			else if (local != first) continue;
			for (var s = 0; s < Steps.Length; s++)
			{
				var (dx, dy) = Steps[s];
				var nx = x + dx;
				var ny = y + dy;
				if (nx < minX || ny < minY || nx >= minX + width || ny >= minY + height) continue;
				if (!walk.IsWalkable(new CellCoord(nx, ny))) continue;
				var diagonal = dx != 0 && dy != 0;
				if (diagonal && (!walk.IsWalkable(new CellCoord(x + dx, y)) || !walk.IsWalkable(new CellCoord(x, y + dy)))) continue;
				var next = key.Distance + (diagonal ? size * Sqrt2 : size);
				if (next > radius) continue;
				var n = (ny - minY) * width + (nx - minX);
				if (_settled[n] || next >= _distance[n]) continue;
				_distance[n] = next;
				_open.Enqueue(n, (next, n));
			}
		}
		return reached;
	}

	/// <summary>Insertion into the kept list (best first, at most <paramref name="limit"/>); returns the new count.</summary>
	private int Insert(in CoverCandidate c, int kept, int limit, int gridWidth)
	{
		var at = kept;
		while (at > 0 && Better(c, _kept[at - 1], gridWidth)) at--;
		if (at >= limit) return kept;
		var last = Math.Min(kept, limit - 1);
		for (var i = last; i > at; i--) _kept[i] = _kept[i - 1];
		_kept[at] = c;
		return Math.Min(kept + 1, limit);
	}

	private static bool Better(in CoverCandidate a, in CoverCandidate b, int gridWidth)
	{
		if (a.Score != b.Score) return a.Score < b.Score;
		if (a.WalkDistance != b.WalkDistance) return a.WalkDistance < b.WalkDistance;
		return a.CellY * gridWidth + a.CellX < b.CellY * gridWidth + b.CellX;
	}

	private static bool HasLineOfFire(ICoverGeometry geometry, Vec2 from, float fromHeight, Vec2 target, float targetHeight)
	{
		var r = CoverQuery.Evaluate(geometry, new CoverRequest(from, fromHeight, target, targetHeight, 0f));
		return r.Status == EnvironmentQueryStatus.Ok && r.Exposure > 0f;
	}

	private static EnvironmentQueryStatus Validate(ICoverGeometry geometry, NavigationWorld walk, in CoverPositionRequest r, ReadOnlySpan<CoverThreat> threats)
	{
		if (!Finite(r.Ground) || !float.IsFinite(r.SearchRadius) || r.SearchRadius < 0f
			|| !float.IsFinite(r.CoverHeight) || !float.IsFinite(r.FireHeight)
			|| !float.IsFinite(r.UnitRadius) || r.UnitRadius < 0f || !r.Weights.IsFinite
			|| (r.HasTarget && (!Finite(r.TargetGround) || !float.IsFinite(r.TargetHeight) || float.IsNaN(r.WeaponRange) || r.WeaponRange < 0f)))
			return EnvironmentQueryStatus.InvalidInput;
		var status = ValidateThreats(geometry, threats);
		if (status != EnvironmentQueryStatus.Ok) return status;
		var start = walk.WorldToCell(r.Ground.X, r.Ground.Y);
		var cell = geometry.WorldToCell(r.Ground);
		if (!walk.InBounds(start) || !geometry.GetCell(cell.X, cell.Y).InBounds) return EnvironmentQueryStatus.OutOfBounds;
		if (r.HasTarget)
		{
			var t = geometry.WorldToCell(r.TargetGround);
			if (!geometry.GetCell(t.X, t.Y).InBounds) return EnvironmentQueryStatus.OutOfBounds;
		}
		return EnvironmentQueryStatus.Ok;
	}

	private static EnvironmentQueryStatus ValidateThreats(ICoverGeometry geometry, ReadOnlySpan<CoverThreat> threats)
	{
		foreach (var t in threats)
		{
			if (!Finite(t.Ground) || !float.IsFinite(t.Height)) return EnvironmentQueryStatus.InvalidInput;
			var c = geometry.WorldToCell(t.Ground);
			if (!geometry.GetCell(c.X, c.Y).InBounds) return EnvironmentQueryStatus.OutOfBounds;
		}
		return EnvironmentQueryStatus.Ok;
	}

	private static Vec2 Centre(NavigationWorld walk, int x, int y)
	{
		var (cx, cy) = walk.CellToWorld(new CellCoord(x, y));
		return new Vec2(cx, cy);
	}

	private static float Distance(Vec2 a, Vec2 b)
	{
		var dx = a.X - b.X;
		var dy = a.Y - b.Y;
		return MathF.Sqrt(dx * dx + dy * dy);
	}

	private static bool Finite(Vec2 v) => float.IsFinite(v.X) && float.IsFinite(v.Y);

	private static void Grow<T>(ref T[] array, int length)
	{
		if (array.Length < length) Array.Resize(ref array, Math.Max(length, array.Length * 2));
	}

	private readonly record struct Bound(float LowerScore, float Partial, float Walk, float Target, int CellIndex, int X, int Y);

	private sealed class BoundOrder : IComparer<Bound>
	{
		public static readonly BoundOrder Instance = new();

		public int Compare(Bound a, Bound b)
		{
			var c = a.LowerScore.CompareTo(b.LowerScore);
			if (c != 0) return c;
			c = a.Walk.CompareTo(b.Walk);
			return c != 0 ? c : a.CellIndex.CompareTo(b.CellIndex);
		}
	}
}

/// <summary>The answer to one scheduled search: the unit, the status, and the best candidate, which the unit now holds when <see cref="Claimed"/> is true (false: nothing found).</summary>
public readonly record struct CoverAssignment(EntityId Unit, EnvironmentQueryStatus Status, bool Claimed, CoverCandidate Best);

/// <summary>
/// Cover searches for many units with a budget per tick (#452). <see cref="Enqueue"/> queues one request per unit
/// with the walk grid of its movement domain (a second request from the same unit replaces the first: a new order);
/// <see cref="Process"/> runs at most <c>budget</c> of them in queue order against one geometry and one threat list,
/// claims each unit's best candidate before the next search runs (so two units never get the same cell) and leaves
/// the rest queued for the next tick. Main thread only.
/// </summary>
public sealed class CoverPositionScheduler
{
	private readonly LinkedList<(CoverPositionRequest Request, NavigationWorld Walk)> _queue = new();
	private readonly Dictionary<EntityId, LinkedListNode<(CoverPositionRequest Request, NavigationWorld Walk)>> _pending = new();
	private readonly CoverPositionFinder _finder = new();
	private readonly CoverCandidate[] _best = new CoverCandidate[1];

	public int Pending => _queue.Count;

	/// <summary>Cells evaluated by the last <see cref="Process"/> call, summed over its searches.</summary>
	public int LastEvaluated { get; private set; }

	/// <summary>Queues a search. False for an invalid unit or a null grid. A pending request of the same unit is replaced in place.</summary>
	public bool Enqueue(in CoverPositionRequest request, NavigationWorld walk)
	{
		if (!request.Unit.IsValid || walk == null) return false;
		if (_pending.TryGetValue(request.Unit, out var node))
		{
			node.Value = (request, walk);
			return true;
		}
		_pending[request.Unit] = _queue.AddLast((request, walk));
		return true;
	}

	/// <summary>Drops a pending search (death, a new order). False when none was queued.</summary>
	public bool Cancel(EntityId unit)
	{
		if (!_pending.Remove(unit, out var node)) return false;
		_queue.Remove(node);
		return true;
	}

	public void Clear()
	{
		_queue.Clear();
		_pending.Clear();
	}

	/// <summary>Runs up to <paramref name="budget"/> queued searches and appends one assignment per search to <paramref name="output"/>; returns how many ran.</summary>
	public int Process(ICoverGeometry geometry, CoverReservations reservations, ReadOnlySpan<CoverThreat> threats, int budget, List<CoverAssignment> output)
	{
		LastEvaluated = 0;
		var ran = 0;
		while (ran < budget && _queue.First is { } node)
		{
			var (request, walk) = node.Value;
			_queue.RemoveFirst();
			_pending.Remove(request.Unit);
			ran++;
			// Only the best candidate is claimed, so the search keeps one (MaxCandidates is not read here).
			var status = _finder.Find(geometry, walk, reservations, request with { MaxCandidates = 1 }, threats, _best, out var count);
			LastEvaluated += _finder.LastEvaluated;
			var best = count > 0 ? _best[0] : default;
			var claimed = count > 0 && reservations.TryClaim(request.Unit, new CoverClaim(best.CellX, best.CellY, request.CoverHeight, request.UnitRadius));
			output.Add(new CoverAssignment(request.Unit, status, claimed, best));
		}
		return ran;
	}
}
