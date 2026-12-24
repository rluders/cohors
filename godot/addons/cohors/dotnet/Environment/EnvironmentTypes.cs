using System;

namespace Cohors.Environment;

/// <summary>
/// What is known about whether a cell occludes. <see cref="Unknown"/> is the absence of data: it is
/// never an implicit wall and never an implicit open cell, so consumers pick their own policy.
/// </summary>
public enum OcclusionState : byte
{
	/// <summary>No occlusion data for this cell (and for every cell outside the grid).</summary>
	Unknown = 0,
	/// <summary>Known not to occlude.</summary>
	Open = 1,
	/// <summary>Occludes. The top height may or may not be known; see <see cref="EnvironmentCell.HasTopHeight"/>.</summary>
	Occluder = 2,
}

/// <summary>Where a cell's occlusion data came from. Only provenance that exists is recorded.</summary>
public enum OcclusionSource : byte
{
	/// <summary>No occlusion data, so no source.</summary>
	None = 0,
	/// <summary>Authored in the companion data (baked) or staged by the host.</summary>
	Authored = 1,
	/// <summary>Derived from the navigation grid's binary blocked flag. No blocker identity exists.</summary>
	NavigationBlocked = 2,
}

/// <summary>
/// One cell of an <see cref="EnvironmentGeometrySnapshot"/>. <see cref="OccluderTopHeight"/> is the
/// occluder's top in world units above the world plane (height 0 is a real, zero-height occluder);
/// it is NaN when unknown, so read it through <see cref="HasTopHeight"/>. <see cref="TerrainTag"/> is
/// an opaque stable id, 0 = none, independent of navigation cost. <see cref="GroundElevation"/> is the
/// navigation grid's elevation as of the snapshot's source revision.
/// </summary>
public readonly record struct EnvironmentCell(
	bool InBounds,
	OcclusionState Occlusion,
	OcclusionSource Source,
	float OccluderTopHeight,
	ushort TerrainTag,
	float GroundElevation)
{
	/// <summary>What reads outside the grid return: no data, no tag, height 0.</summary>
	public static readonly EnvironmentCell OutOfBounds = new(false, OcclusionState.Unknown, OcclusionSource.None, float.NaN, 0, 0f);

	/// <summary>True when the cell occludes and its top height is known.</summary>
	public bool HasTopHeight => Occlusion == OcclusionState.Occluder && !float.IsNaN(OccluderTopHeight);

	public bool IsOccluder => Occlusion == OcclusionState.Occluder;
}

/// <summary>Raised when serialized environment-geometry data is malformed, unsupported, or does not fit its grid.</summary>
public sealed class EnvironmentGeometryFormatException : Exception
{
	public EnvironmentGeometryFormatException(string message) : base(message) { }
}
