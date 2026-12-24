namespace Cohors.Combat;

using System;
using Cohors.Environment;
using Cohors.Movement;

/// <summary>
/// Directional cover and terrain facts (M8-09). Pure, allocation-free kernels over an
/// <see cref="ICoverGeometry"/>; they read, never mutate, and fire no events.
///
/// Cover: <see cref="SampleCount"/> sample points on the target footprint (centre first, then a ring of
/// <see cref="RingSamples"/> points at the footprint radius, starting along +X and going counter-clockwise;
/// radius 0 gives the centre only). Each sample gets one ray from the attacker. The ray's height rises
/// linearly from the attacker height to the target height. A cell blocks a ray when it is an occluder
/// and its top height is strictly above the ray's height where the ray crosses it, or its top height is
/// unknown (a known occluder of unknown height blocks at every height); cells that are Open or have
/// Unknown occlusion never block (missing data is not cover). The attacker's cell and the target centre's
/// cell are skipped. Exposure = unblocked / total samples, so several blockers simply block more
/// samples, a large target is only partly covered by a narrow blocker, and swapping attacker and target
/// can give a different answer. The geometry's <c>Revision</c> is read once per query.
/// </summary>
public static class CoverQuery
{
	public const int RingSamples = 8;
	public const int SampleCount = 1 + RingSamples;
	/// <summary>Exposure at or above this (and below 1) classifies as <see cref="CoverClass.Light"/>; below it, <see cref="CoverClass.Heavy"/>.</summary>
	public const float LightExposureThreshold = 0.5f;
	/// <summary>Ray marching step as a fraction of the cell size.</summary>
	private const float StepFraction = 0.25f;

	public static CoverClass Classify(int blocked, int total)
	{
		if (blocked <= 0) return CoverClass.None;
		if (blocked >= total) return CoverClass.Full;
		return (total - blocked) / (float)total >= LightExposureThreshold ? CoverClass.Light : CoverClass.Heavy;
	}

	public static CoverResult Evaluate(ICoverGeometry geometry, in CoverRequest request)
	{
		var revision = geometry.Revision;
		if (!IsFinite(request.AttackerGround) || !IsFinite(request.TargetGround)
			|| !float.IsFinite(request.AttackerHeight) || !float.IsFinite(request.TargetHeight)
			|| !float.IsFinite(request.TargetRadius) || request.TargetRadius < 0f)
			return Fail(EnvironmentQueryStatus.InvalidInput, revision);

		var attackerCell = geometry.WorldToCell(request.AttackerGround);
		var targetCell = geometry.WorldToCell(request.TargetGround);
		if (!geometry.GetCell(attackerCell.X, attackerCell.Y).InBounds || !geometry.GetCell(targetCell.X, targetCell.Y).InBounds)
			return Fail(EnvironmentQueryStatus.OutOfBounds, revision);

		var total = request.TargetRadius > 0f ? SampleCount : 1;
		var blocked = 0;
		var firstX = -1;
		var firstY = -1;
		for (var i = 0; i < total; i++)
		{
			var sample = SamplePoint(request.TargetGround, request.TargetRadius, i);
			if (!TraceRay(geometry, request, sample, attackerCell, targetCell, out var cx, out var cy)) continue;
			if (blocked == 0) { firstX = cx; firstY = cy; }
			blocked++;
		}

		var exposure = (total - blocked) / (float)total;
		return new CoverResult(EnvironmentQueryStatus.Ok, revision, exposure, Classify(blocked, total), total, blocked, firstX, firstY);
	}

	/// <summary>Evaluates pairs in order against one geometry revision. <paramref name="results"/> must be at least as long as <paramref name="requests"/>.</summary>
	public static void EvaluateBatch(ICoverGeometry geometry, ReadOnlySpan<CoverRequest> requests, Span<CoverResult> results)
	{
		if (results.Length < requests.Length) throw new ArgumentException("results is shorter than requests", nameof(results));
		for (var i = 0; i < requests.Length; i++) results[i] = Evaluate(geometry, requests[i]);
	}

	/// <summary>Terrain facts at a ground position. Slope uses the four edge neighbours (a missing neighbour reuses the cell itself).</summary>
	public static TerrainFacts GetTerrainFacts(ICoverGeometry geometry, Vec2 ground)
	{
		var revision = geometry.Revision;
		if (!IsFinite(ground)) return new TerrainFacts(EnvironmentQueryStatus.InvalidInput, revision, 0f, 0f, false, 0);
		var (x, y) = geometry.WorldToCell(ground);
		var cell = geometry.GetCell(x, y);
		if (!cell.InBounds) return new TerrainFacts(EnvironmentQueryStatus.OutOfBounds, revision, 0f, 0f, false, 0);

		var size = geometry.CellSize;
		var dx = (Elevation(geometry, x + 1, y, cell.GroundElevation) - Elevation(geometry, x - 1, y, cell.GroundElevation)) / (2f * size);
		var dy = (Elevation(geometry, x, y + 1, cell.GroundElevation) - Elevation(geometry, x, y - 1, cell.GroundElevation)) / (2f * size);
		var slope = MathF.Atan(MathF.Sqrt(dx * dx + dy * dy)) * (180f / MathF.PI);
		return new TerrainFacts(EnvironmentQueryStatus.Ok, revision, cell.GroundElevation, slope, cell.IsOccluder, cell.TerrainTag);
	}

	public static void GetTerrainFactsBatch(ICoverGeometry geometry, ReadOnlySpan<Vec2> positions, Span<TerrainFacts> results)
	{
		if (results.Length < positions.Length) throw new ArgumentException("results is shorter than positions", nameof(results));
		for (var i = 0; i < positions.Length; i++) results[i] = GetTerrainFacts(geometry, positions[i]);
	}

	private static float Elevation(ICoverGeometry g, int x, int y, float fallback)
	{
		var c = g.GetCell(x, y);
		return c.InBounds ? c.GroundElevation : fallback;
	}

	private static Vec2 SamplePoint(Vec2 centre, float radius, int index)
	{
		if (index == 0) return centre;
		var angle = (index - 1) * (2f * MathF.PI / RingSamples);
		return new Vec2(centre.X + radius * MathF.Cos(angle), centre.Y + radius * MathF.Sin(angle));
	}

	private static bool TraceRay(ICoverGeometry g, in CoverRequest r, Vec2 sample, (int X, int Y) attackerCell, (int X, int Y) targetCell, out int cx, out int cy)
	{
		cx = -1;
		cy = -1;
		var vx = sample.X - r.AttackerGround.X;
		var vy = sample.Y - r.AttackerGround.Y;
		var length = MathF.Sqrt(vx * vx + vy * vy);
		if (length <= Vec2.Epsilon) return false;
		var steps = Math.Max(1, (int)MathF.Ceiling(length / (g.CellSize * StepFraction)));
		var lastX = int.MinValue;
		var lastY = int.MinValue;
		for (var s = 1; s < steps; s++)
		{
			var t = s / (float)steps;
			var cell = g.WorldToCell(new Vec2(r.AttackerGround.X + vx * t, r.AttackerGround.Y + vy * t));
			if (cell == (lastX, lastY)) continue;
			lastX = cell.X;
			lastY = cell.Y;
			if (cell == attackerCell || cell == targetCell) continue;
			var data = g.GetCell(cell.X, cell.Y);
			if (!data.IsOccluder) continue;
			var rayHeight = r.AttackerHeight + (r.TargetHeight - r.AttackerHeight) * t;
			if (data.HasTopHeight && data.OccluderTopHeight <= rayHeight) continue;
			cx = cell.X;
			cy = cell.Y;
			return true;
		}
		return false;
	}

	private static bool IsFinite(Vec2 v) => float.IsFinite(v.X) && float.IsFinite(v.Y);

	private static CoverResult Fail(EnvironmentQueryStatus status, ulong revision) =>
		new(status, revision, 0f, CoverClass.None, 0, 0, -1, -1);
}
