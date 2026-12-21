namespace RTSFramework.Combat;

using System;
using RTSFramework.Core;
using RTSFramework.Movement;

/// <summary>Outcome of one direct-fire query. Only <see cref="Clear"/> authorizes a shot.</summary>
public enum LineOfFireOutcome : byte
{
	/// <summary>Nothing in the snapshot obstructs the segment.</summary>
	Clear = 0,
	/// <summary>An occluder is in the way; <see cref="LineOfFireResult.BlockedCellX"/>/<c>Y</c> name the first one.</summary>
	Blocked,
	/// <summary>A coordinate is NaN or infinite.</summary>
	InvalidInput,
	/// <summary>An endpoint lies outside the snapshot grid.</summary>
	OutOfBounds,
	/// <summary>The segment crosses a cell flagged as an occluder whose top height is unknown, so no answer can be given.</summary>
	UnsupportedGeometry,
}

/// <summary>
/// Collision policy of a direct-fire query. <see cref="IgnoreEndpointCells"/> (default true) skips the
/// cells that contain the start and end points: a unit standing in a cell, or a target that is itself
/// a building occupying one, is not blocked by that cell. Everything between is tested.
/// </summary>
public readonly record struct LineOfFirePolicy(bool IgnoreEndpointCells)
{
	/// <summary>The documented default (endpoint cells ignored), so <c>new LineOfFirePolicy()</c> matches <see cref="Default"/>.</summary>
	public LineOfFirePolicy() : this(true)
	{
	}

	public static readonly LineOfFirePolicy Default = new(true);
}

/// <summary>
/// One direct-fire segment. Ground positions use the combat convention (2D: x,y; 3D: x,z); heights are
/// absolute world heights (3D: y). 2D has no height axis: use <see cref="From2D"/>, which puts both
/// endpoints on one constant-height plane that is compared against occluder tops. Source and target
/// IDs are carried through for the caller; they take no part in the geometry test.
/// </summary>
public readonly record struct LineOfFireQuery(
	Vec2 StartGround, float StartHeight, Vec2 EndGround, float EndHeight,
	EntityId Source = default, EntityId Target = default)
{
	public static LineOfFireQuery From2D(Vec2 start, Vec2 end, float planeHeight,
		EntityId source = default, EntityId target = default) =>
		new(start, planeHeight, end, planeHeight, source, target);
}

/// <summary>
/// Answer to one query. <see cref="Revision"/> is the snapshot revision that produced it: a cached
/// result is valid only while the current snapshot has the same revision. <see cref="Blocker"/> is
/// set only when the blocking cell carries a source entity; binary blocked cells have none.
/// </summary>
public readonly record struct LineOfFireResult(
	LineOfFireOutcome Outcome, int BlockedCellX, int BlockedCellY, EntityId Blocker, long Revision)
{
	public bool IsClear => Outcome == LineOfFireOutcome.Clear;
}

/// <summary>
/// Immutable occlusion grid (the data the direct-fire query reads). Each cell either has no occluder
/// or an occluder with a top height in world units; a cell can also be flagged as an occluder with
/// unknown height. A snapshot never changes after <see cref="OcclusionBuilder.Commit"/>, so a batch
/// that captures one sees a single revision. Cell mapping follows C-08: floor((p - origin) / cellSize).
/// </summary>
public sealed class OcclusionSnapshot
{
	private readonly float[] _tops;
	private readonly EntityId[] _blockers;

	internal OcclusionSnapshot(int width, int height, Vec2 origin, float cellSize, float[] tops, EntityId[] blockers, long revision)
	{
		Width = width;
		Height = height;
		Origin = origin;
		CellSize = cellSize;
		_tops = tops;
		_blockers = blockers;
		Revision = revision;
	}

	public int Width { get; }
	public int Height { get; }
	public Vec2 Origin { get; }
	public float CellSize { get; }
	/// <summary>Increases by one per commit that changed anything.</summary>
	public long Revision { get; }

	internal float TopAt(int x, int y) => _tops[y * Width + x];
	internal EntityId BlockerAt(int x, int y) => _blockers[y * Width + x];

	/// <summary>True when the cell holds an occluder; <paramref name="top"/> is NaN if its height is unknown.</summary>
	public bool TryGetOccluder(int x, int y, out float top)
	{
		top = (uint)x < (uint)Width && (uint)y < (uint)Height ? TopAt(x, y) : float.NegativeInfinity;
		return !float.IsNegativeInfinity(top);
	}
}

/// <summary>
/// Stages occlusion edits and publishes them as a new <see cref="OcclusionSnapshot"/> at the tick
/// boundary. Edits made between commits are invisible to every reader until <see cref="Commit"/>;
/// a commit with no net change returns the same snapshot and revision.
/// </summary>
public sealed class OcclusionBuilder
{
	private readonly float[] _tops;
	private readonly EntityId[] _blockers;
	private readonly int _width;
	private readonly int _height;
	private readonly Vec2 _origin;
	private readonly float _cellSize;
	private bool _dirty;

	public OcclusionBuilder(int width, int height, Vec2 origin, float cellSize)
	{
		if (width <= 0 || height <= 0 || !(cellSize > 0f) || !float.IsFinite(cellSize))
		{
			throw new ArgumentException("Grid size and cell size must be positive.");
		}
		_width = width;
		_height = height;
		_origin = origin;
		_cellSize = cellSize;
		_tops = new float[width * height];
		_blockers = new EntityId[width * height];
		Array.Fill(_tops, float.NegativeInfinity);
		Current = new OcclusionSnapshot(width, height, origin, cellSize, (float[])_tops.Clone(), (EntityId[])_blockers.Clone(), 0);
	}

	/// <summary>The last committed snapshot.</summary>
	public OcclusionSnapshot Current { get; private set; }

	/// <summary>Stages an occluder with a known top height. <paramref name="blocker"/> is optional provenance.</summary>
	public void SetOccluder(int x, int y, float topHeight, EntityId blocker = default)
	{
		if (float.IsNaN(topHeight) || float.IsInfinity(topHeight))
		{
			throw new ArgumentException("Top height must be finite; use SetOccluderUnknownHeight.", nameof(topHeight));
		}
		Stage(x, y, topHeight, blocker);
	}

	/// <summary>Stages an occluder whose height is unknown: queries crossing it report <see cref="LineOfFireOutcome.UnsupportedGeometry"/>.</summary>
	public void SetOccluderUnknownHeight(int x, int y, EntityId blocker = default) => Stage(x, y, float.NaN, blocker);

	public void ClearOccluder(int x, int y) => Stage(x, y, float.NegativeInfinity, default);

	private void Stage(int x, int y, float top, EntityId blocker)
	{
		if ((uint)x >= (uint)_width || (uint)y >= (uint)_height)
		{
			throw new ArgumentOutOfRangeException(nameof(x), "Cell is outside the grid.");
		}
		int i = y * _width + x;
		if (_tops[i].Equals(top) && _blockers[i] == blocker)
		{
			return;
		}
		_tops[i] = top;
		_blockers[i] = blocker;
		_dirty = true;
	}

	private bool MatchesCurrent()
	{
		for (int i = 0; i < _tops.Length; i++)
		{
			if (!_tops[i].Equals(Current.TopAt(i % _width, i / _width)) || _blockers[i] != Current.BlockerAt(i % _width, i / _width))
			{
				return false;
			}
		}
		return true;
	}

	/// <summary>Publishes the staged edits as one immutable snapshot. Call once per tick, before queries run.</summary>
	public OcclusionSnapshot Commit()
	{
		if (!_dirty)
		{
			return Current;
		}
		_dirty = false;
		if (MatchesCurrent())
		{
			return Current; // staged edits cancelled out: no net change, same revision
		}
		Current = new OcclusionSnapshot(_width, _height, _origin, _cellSize,
			(float[])_tops.Clone(), (EntityId[])_blockers.Clone(), Current.Revision + 1);
		return Current;
	}
}

/// <summary>
/// The authoritative direct-fire query (M8-08): is the straight segment between two points free of
/// occluders? Pure managed code, no Godot types, no physics or SceneTree calls, no allocation per query,
/// so a whole batch crosses any language boundary once. Fog of War, team and explored state are never
/// inputs: a target a team can see may still be unshootable.
/// </summary>
/// <remarks>
/// Algorithm: a deterministic grid traversal (Amanatides-Woo) from start to end. For every visited
/// cell the segment's height interval over the part inside that cell is compared with the occluder
/// top; the cell blocks when the lowest segment height in it is strictly below the top, so a segment
/// grazing exactly at the top height is clear. When the segment passes exactly through a cell corner
/// both side cells are tested as well (conservative: a shot cannot squeeze between two diagonal walls).
/// Endpoint cells are skipped under <see cref="LineOfFirePolicy.IgnoreEndpointCells"/>. Revalidation:
/// this is the pre-attack / launch-time check. It does not guarantee a later hit; a projectile in flight
/// is resolved by <see cref="ProjectileSimulation"/> and a future swept-collision step must re-query.
/// </remarks>
public static class LineOfFire
{
	// tMax is recomputed from the cell index (never accumulated), so it carries about one ulp of error; this
	// tolerance only absorbs that, and stays far below any real near-corner gap.
	private const double CornerEpsilon = 1e-12;

	/// <summary>Answers one query. Prefer <see cref="QueryBatch"/> for more than one.</summary>
	public static LineOfFireResult Query(OcclusionSnapshot snapshot, in LineOfFireQuery query, in LineOfFirePolicy policy)
	{
		if (snapshot == null)
		{
			throw new ArgumentNullException(nameof(snapshot));
		}
		return Evaluate(snapshot, query, policy);
	}

	/// <summary>
	/// Answers every query against one snapshot, in input order. <paramref name="results"/> must be at
	/// least as long as <paramref name="queries"/>. Deterministic: same snapshot and inputs, same output.
	/// </summary>
	public static void QueryBatch(OcclusionSnapshot snapshot, ReadOnlySpan<LineOfFireQuery> queries,
		Span<LineOfFireResult> results, in LineOfFirePolicy policy)
	{
		if (snapshot == null)
		{
			throw new ArgumentNullException(nameof(snapshot));
		}
		if (results.Length < queries.Length)
		{
			throw new ArgumentException("Results span is shorter than the queries span.", nameof(results));
		}
		for (int i = 0; i < queries.Length; i++)
		{
			results[i] = Evaluate(snapshot, queries[i], policy);
		}
	}

	private static LineOfFireResult Evaluate(OcclusionSnapshot s, in LineOfFireQuery q, in LineOfFirePolicy policy)
	{
		long rev = s.Revision;
		if (!float.IsFinite(q.StartGround.X) || !float.IsFinite(q.StartGround.Y) || !float.IsFinite(q.StartHeight)
			|| !float.IsFinite(q.EndGround.X) || !float.IsFinite(q.EndGround.Y) || !float.IsFinite(q.EndHeight))
		{
			return new LineOfFireResult(LineOfFireOutcome.InvalidInput, -1, -1, default, rev);
		}
		double inv = 1.0 / s.CellSize;
		double sx = (q.StartGround.X - s.Origin.X) * inv, sy = (q.StartGround.Y - s.Origin.Y) * inv;
		double ex = (q.EndGround.X - s.Origin.X) * inv, ey = (q.EndGround.Y - s.Origin.Y) * inv;
		if (sx < 0 || sy < 0 || ex < 0 || ey < 0 || sx >= s.Width || ex >= s.Width || sy >= s.Height || ey >= s.Height)
		{
			return new LineOfFireResult(LineOfFireOutcome.OutOfBounds, -1, -1, default, rev);
		}
		int cx = (int)Math.Floor(sx), cy = (int)Math.Floor(sy);
		int endX = (int)Math.Floor(ex), endY = (int)Math.Floor(ey);
		double dx = ex - sx, dy = ey - sy;
		int stepX = dx > 0 ? 1 : -1, stepY = dy > 0 ? 1 : -1;
		// Parametric t (0..1 along the segment) at which the ray crosses the next vertical / horizontal grid line.
		double tMaxX = dx == 0 ? double.PositiveInfinity : ((dx > 0 ? cx + 1 : cx) - sx) / dx;
		double tMaxY = dy == 0 ? double.PositiveInfinity : ((dy > 0 ? cy + 1 : cy) - sy) / dy;
		double h0 = q.StartHeight, dh = q.EndHeight - q.StartHeight;
		double tEnter = 0.0;
		// Bounded: a segment crosses at most Width + Height cells.
		int guard = s.Width + s.Height + 2;
		while (guard-- > 0)
		{
			bool atEnd = cx == endX && cy == endY;
			double tExit = atEnd ? 1.0 : Math.Min(Math.Min(tMaxX, tMaxY), 1.0);
			bool corner = !atEnd && Math.Abs(tMaxX - tMaxY) <= CornerEpsilon && tMaxX <= 1.0;
			bool skip = policy.IgnoreEndpointCells && (atEnd || (cx == (int)Math.Floor(sx) && cy == (int)Math.Floor(sy)));
			if (!skip)
			{
				var hit = TestCell(s, cx, cy, h0, dh, tEnter, tExit, rev);
				if (hit.HasValue)
				{
					return hit.Value;
				}
			}
			if (corner)
			{
				// Passing exactly through a corner touches both side cells.
				var a = TestCell(s, cx + stepX, cy, h0, dh, tExit, tExit, rev);
				if (a.HasValue)
				{
					return a.Value;
				}
				var b = TestCell(s, cx, cy + stepY, h0, dh, tExit, tExit, rev);
				if (b.HasValue)
				{
					return b.Value;
				}
			}
			if (atEnd)
			{
				break;
			}
			tEnter = tExit;
			if (corner)
			{
				cx += stepX;
				cy += stepY;
				tMaxX = dx == 0 ? double.PositiveInfinity : ((dx > 0 ? cx + 1 : cx) - sx) / dx;
				tMaxY = dy == 0 ? double.PositiveInfinity : ((dy > 0 ? cy + 1 : cy) - sy) / dy;
			}
			else if (tMaxX < tMaxY)
			{
				cx += stepX;
				tMaxX = dx == 0 ? double.PositiveInfinity : ((dx > 0 ? cx + 1 : cx) - sx) / dx;
			}
			else
			{
				cy += stepY;
				tMaxY = dy == 0 ? double.PositiveInfinity : ((dy > 0 ? cy + 1 : cy) - sy) / dy;
			}
			if ((uint)cx >= (uint)s.Width || (uint)cy >= (uint)s.Height)
			{
				break; // float rounding at the far edge; the end cell was reached
			}
		}
		return new LineOfFireResult(LineOfFireOutcome.Clear, -1, -1, default, rev);
	}

	private static LineOfFireResult? TestCell(OcclusionSnapshot s, int x, int y, double h0, double dh,
		double t0, double t1, long rev)
	{
		if ((uint)x >= (uint)s.Width || (uint)y >= (uint)s.Height)
		{
			return null;
		}
		float top = s.TopAt(x, y);
		if (float.IsNegativeInfinity(top))
		{
			return null;
		}
		if (float.IsNaN(top))
		{
			return new LineOfFireResult(LineOfFireOutcome.UnsupportedGeometry, x, y, s.BlockerAt(x, y), rev);
		}
		double low = Math.Min(h0 + dh * t0, h0 + dh * t1);
		return low < top ? new LineOfFireResult(LineOfFireOutcome.Blocked, x, y, s.BlockerAt(x, y), rev) : null;
	}
}
