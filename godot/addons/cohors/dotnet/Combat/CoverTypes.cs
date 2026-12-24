namespace Cohors.Combat;

using Cohors.Environment;
using Cohors.Movement;

/// <summary>
/// Cover classification of an attacker-target pair (M8-09). A descriptor of geometry only: the
/// framework attaches no damage, accuracy or penetration meaning; the consuming game's
/// <see cref="ICombatFactsPolicy{TModifier}"/> does. Thresholds are in <see cref="CoverQuery"/>.
/// </summary>
public enum CoverClass : byte
{
	/// <summary>Every sample ray reaches the target.</summary>
	None = 0,
	/// <summary>Some rays are blocked and at least <see cref="CoverQuery.LightExposureThreshold"/> of them get through.</summary>
	Light,
	/// <summary>Most rays are blocked but at least one gets through.</summary>
	Heavy,
	/// <summary>Every sample ray is blocked.</summary>
	Full,
}

/// <summary>Outcome of a query. Anything other than <see cref="Ok"/> leaves the value fields at their defaults.</summary>
public enum EnvironmentQueryStatus : byte
{
	Ok = 0,
	/// <summary>A coordinate or radius is NaN/infinite, or the radius is negative.</summary>
	InvalidInput,
	/// <summary>A position lies outside the grid (the same floor/boundary rule as NavigationWorld, C-08).</summary>
	OutOfBounds,
}

/// <summary>
/// Read-only environment data for the combat queries, in the shared <see cref="EnvironmentCell"/> form.
/// <see cref="Revision"/> changes whenever any cell would read differently; a batch reads it once. The
/// shipped implementation is <see cref="SnapshotCoverGeometry"/> over the shared geometry snapshot.
/// An occluder with unknown top height blocks rays at every height; <c>Unknown</c> occlusion and
/// <c>Open</c> contribute no cover.
/// 2D uses (x, y) ground coordinates; 3D uses (x, z) with height in a separate value.
/// </summary>
public interface ICoverGeometry
{
	ulong Revision { get; }
	float CellSize { get; }
	/// <summary>The cell index containing a ground position: floor semantics, negative coordinates included (C-08).</summary>
	(int X, int Y) WorldToCell(Vec2 ground);
	EnvironmentCell GetCell(int x, int y);
}

/// <summary>An attacker-target pair. Heights are absolute world heights (3D y; 0 in 2D). Radius is the target footprint.</summary>
public readonly record struct CoverRequest(Vec2 AttackerGround, float AttackerHeight, Vec2 TargetGround, float TargetHeight, float TargetRadius);

/// <summary>
/// Directional exposure of a target from one attacker. <see cref="Exposure"/> is the fraction of
/// sample rays that reach the target, in [0,1]. <see cref="FirstBlockingCell"/> is the blocker hit by
/// the first blocked sample in sample order (centre first), or (-1,-1) when nothing blocks.
/// </summary>
public readonly record struct CoverResult(
	EnvironmentQueryStatus Status,
	ulong Revision,
	float Exposure,
	CoverClass Class,
	int SampleCount,
	int BlockedSamples,
	int FirstBlockingCellX,
	int FirstBlockingCellY);

/// <summary>Generic terrain facts for one position. No balance values; navigation cost is deliberately absent.</summary>
public readonly record struct TerrainFacts(
	EnvironmentQueryStatus Status,
	ulong Revision,
	float Elevation,
	/// <summary>Steepest-gradient angle in degrees from the neighbouring elevations, in [0,90).</summary>
	float SlopeDegrees,
	/// <summary>True when the cell is a known occluder (authored or navigation-derived).</summary>
	bool Occludes,
	/// <summary>Opaque map-owned id from the snapshot; 0 when the map supplies none (never inferred from cost).</summary>
	ushort Tag);

/// <summary>
/// The game-owned extension point: maps generic facts to the game's own modifier type (damage
/// multiplier, accuracy, a struct, anything). Cohors ships no implementation with numbers.
/// </summary>
public interface ICombatFactsPolicy<out TModifier>
{
	TModifier Evaluate(in CoverResult cover, in TerrainFacts attackerTerrain, in TerrainFacts targetTerrain);
}
