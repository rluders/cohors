namespace RTSFramework.Combat;

using System;
using System.Numerics;
using RTSFramework.Core;
using RTSFramework.Environment;
using RTSFramework.Movement;
using RTSFramework.Navigation.Grid;

/// <summary>Outcome of one direct-fire query. Only <see cref="Clear"/> authorizes a shot.</summary>
public enum LineOfFireOutcome : byte
{
	/// <summary>Nothing in the snapshot obstructs the segment. Open and Unknown cells never obstruct.</summary>
	Clear = 0,
	/// <summary>An occluder with a known top is in the way; <see cref="LineOfFireResult.BlockedCellX"/>/<c>Y</c> name the first one.</summary>
	Blocked,
	/// <summary>A coordinate is NaN or infinite.</summary>
	InvalidInput,
	/// <summary>An endpoint lies outside the snapshot grid.</summary>
	OutOfBounds,
	/// <summary>The segment crosses an occluder cell whose top height is unknown (including a navigation-blocked cell), so no answer can be given.</summary>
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
/// Answer to one query. <see cref="Generation"/> is the <see cref="EnvironmentGeometrySnapshot.Generation"/>
/// that produced it: a cached result is valid only while the current snapshot has the same generation.
/// The snapshot stores no blocker identity, so a blocked result names the cell only.
/// </summary>
public readonly record struct LineOfFireResult(
	LineOfFireOutcome Outcome, int BlockedCellX, int BlockedCellY, ulong Generation)
{
	public bool IsClear => Outcome == LineOfFireOutcome.Clear;
}

/// <summary>
/// The authoritative direct-fire query (M8-08): is the straight segment between two points free of
/// occluders in an <see cref="EnvironmentGeometrySnapshot"/> (M8-10)? Pure managed code, no Godot types, no physics or SceneTree calls, no allocation per query,
/// so a whole batch crosses any language boundary once. Fog of War, team and explored state are never
/// inputs: a target a team can see may still be unshootable.
/// </summary>
/// <remarks>
/// Algorithm: a deterministic grid traversal (Amanatides-Woo) from start to end. For every visited
/// cell the segment's height interval over the part inside that cell is compared with the occluder
/// top; the cell blocks when the lowest segment height in it is strictly below the top, so a segment
/// grazing exactly at the top height is clear. When the segment passes exactly through a cell corner
/// both side cells are tested as well (conservative: a shot cannot squeeze between two diagonal walls).
/// Endpoint cells are skipped under <see cref="LineOfFirePolicy.IgnoreEndpointCells"/>. The snapshot is the only geometry source: Occluder cells with a top height are tested, Occluder cells
/// without one are <see cref="LineOfFireOutcome.UnsupportedGeometry"/>, Open and Unknown cells are passable. Revalidation:
/// this is the pre-attack / launch-time check. It does not guarantee a later hit; a projectile in flight
/// is resolved by <see cref="ProjectileSimulation"/> and a future swept-collision step must re-query.
/// </remarks>
public static class LineOfFire
{
	// tMax is recomputed from the cell index (never accumulated). When the two crossing times are this close
	// (far beyond rounding error) their order is decided exactly instead, so no fixed tolerance can
	// misclassify a near-corner pass; see CrossingOrder.
	private const double CloseCrossings = 1e-9;

	/// <summary>Answers one query. Prefer <see cref="QueryBatch"/> for more than one.</summary>
	public static LineOfFireResult Query(EnvironmentGeometrySnapshot snapshot, in LineOfFireQuery query, in LineOfFirePolicy policy)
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
	public static void QueryBatch(EnvironmentGeometrySnapshot snapshot, ReadOnlySpan<LineOfFireQuery> queries,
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

	private static LineOfFireResult Evaluate(EnvironmentGeometrySnapshot s, in LineOfFireQuery q, in LineOfFirePolicy policy)
	{
		ulong rev = s.Generation;
		if (!float.IsFinite(q.StartGround.X) || !float.IsFinite(q.StartGround.Y) || !float.IsFinite(q.StartHeight)
			|| !float.IsFinite(q.EndGround.X) || !float.IsFinite(q.EndGround.Y) || !float.IsFinite(q.EndHeight))
		{
			return new LineOfFireResult(LineOfFireOutcome.InvalidInput, -1, -1, rev);
		}
		// Layout from the snapshot: cell (0,0) centre minus half a cell is the grid origin (C-08 mapping).
		var c0 = s.CellToWorld(new CellCoord(0, 0));
		double cell = s.CellToWorld(new CellCoord(1, 0)).X - c0.X;
		double ox = c0.X - cell * 0.5, oy = c0.Y - cell * 0.5;
		double inv = 1.0 / cell;
		double sx = (q.StartGround.X - ox) * inv, sy = (q.StartGround.Y - oy) * inv;
		double ex = (q.EndGround.X - ox) * inv, ey = (q.EndGround.Y - oy) * inv;
		int width = s.WidthCells, height = s.HeightCells;
		if (sx < 0 || sy < 0 || ex < 0 || ey < 0 || sx >= width || ex >= width || sy >= height || ey >= height)
		{
			return new LineOfFireResult(LineOfFireOutcome.OutOfBounds, -1, -1, rev);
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
		int guard = width + height + 2;
		while (guard-- > 0)
		{
			bool atEnd = cx == endX && cy == endY;
			double tExit = atEnd ? 1.0 : Math.Min(Math.Min(tMaxX, tMaxY), 1.0);
			int order = 0; // sign of tx - ty: -1 vertical line first, 1 horizontal line first, 0 exact corner
			if (!atEnd && Math.Abs(tMaxX - tMaxY) <= CloseCrossings)
			{
				order = CrossingOrder(dx > 0 ? cx + 1 : cx, dy > 0 ? cy + 1 : cy, sx, sy, dx, dy);
			}
			else
			{
				order = tMaxX < tMaxY ? -1 : 1;
			}
			bool corner = !atEnd && order == 0 && tMaxX <= 1.0;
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
			else if (order < 0)
			{
				cx += stepX;
				tMaxX = dx == 0 ? double.PositiveInfinity : ((dx > 0 ? cx + 1 : cx) - sx) / dx;
			}
			else
			{
				cy += stepY;
				tMaxY = dy == 0 ? double.PositiveInfinity : ((dy > 0 ? cy + 1 : cy) - sy) / dy;
			}
			if ((uint)cx >= (uint)width || (uint)cy >= (uint)height)
			{
				break; // float rounding at the far edge; the end cell was reached
			}
		}
		return new LineOfFireResult(LineOfFireOutcome.Clear, -1, -1, rev);
	}

	/// <summary>
	/// Exact sign of (tx - ty): tx/ty are the parameters at which the segment from (sx,sy) with extent (dx,dy)
	/// reaches grid lines gx and gy. Decided by exact integer arithmetic on the doubles' own values
	/// (|gx-sx|*|dy| versus |gy-sy|*|dx|), so rounding never flips it. Only called when the times are
	/// already within 1e-9, which is rare.
	/// </summary>
	private static int CrossingOrder(double gx, double gy, double sx, double sy, double dx, double dy)
	{
		var a = BigInteger.Abs(Exact(gx) - Exact(sx));
		var b = BigInteger.Abs(Exact(gy) - Exact(sy));
		var ddx = BigInteger.Abs(Exact(dx));
		var ddy = BigInteger.Abs(Exact(dy));
		return (a * ddy).CompareTo(b * ddx);
	}

	// A finite double as an integer multiple of 2^-1074 (exact). dx/dy are differences of doubles that may
	// themselves have rounded; they are taken as the values the traversal uses.
	private static BigInteger Exact(double v)
	{
		long bits = BitConverter.DoubleToInt64Bits(v);
		int e = (int)((bits >> 52) & 0x7FF);
		long m = bits & 0xFFFFFFFFFFFFFL;
		if (e == 0)
		{
			e = 1;
		}
		else
		{
			m |= 1L << 52;
		}
		var r = new BigInteger(m) << (e - 1);
		return bits < 0 ? -r : r;
	}

	private static LineOfFireResult? TestCell(EnvironmentGeometrySnapshot s, int x, int y, double h0, double dh,
		double t0, double t1, ulong rev)
	{
		var cell = s.GetCell(new CellCoord(x, y));
		if (!cell.InBounds || !cell.IsOccluder)
		{
			return null; // out of range, Open and Unknown cells never obstruct
		}
		if (!cell.HasTopHeight)
		{
			return new LineOfFireResult(LineOfFireOutcome.UnsupportedGeometry, x, y, rev);
		}
		double low = Math.Min(h0 + dh * t0, h0 + dh * t1);
		return low < cell.OccluderTopHeight ? new LineOfFireResult(LineOfFireOutcome.Blocked, x, y, rev) : null;
	}
}
