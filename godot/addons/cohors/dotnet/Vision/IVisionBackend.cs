using System;
using System.Collections.Generic;
using Cohors.Core;
using Cohors.Navigation.Grid;

namespace Cohors.Vision;

/// <summary>
/// A unit that sees (C-15, M5-01). Position is in world units on the grid plane ((x, z) in 3D);
/// <see cref="Radius"/> is the sight radius in world units. The facing cone is optional: with a
/// <see cref="ConeAngle"/> of 0 (or 2π and above) the viewer sees all around, otherwise it sees only
/// cells whose direction is within ConeAngle / 2 of (<see cref="FacingX"/>, <see cref="FacingY"/>).
/// <see cref="Height"/> is the viewer's own absolute world height (3D: y; an aircraft's altitude), or NaN for a
/// viewer standing on the ground of its cell; <see cref="EyeHeight"/> is the eye's offset in world units above that
/// (the eye is at max(ground, Height) + EyeHeight). Only the opt-in height-aware policy of
/// <see cref="GridVisionBackend"/> reads them.
/// </summary>
public readonly record struct VisionViewer(
	EntityId Id,
	ushort Team,
	float X,
	float Y,
	float Radius,
	float FacingX = 0f,
	float FacingY = 0f,
	float ConeAngle = 0f,
	float EyeHeight = 0f,
	float Height = float.NaN);

/// <summary>
/// An entity whose visibility is tracked: it is revealed to a team when its cell is visible to it. Under the
/// height-aware policy a target with a finite absolute world <see cref="Height"/> (3D: y) above its cell's sample
/// height is also revealed when a viewer of the team has a clear line from its eye to that height (an aircraft
/// behind a ridge); NaN means a target on the ground. The Flat policy ignores the height.
/// </summary>
public readonly record struct VisionTarget(EntityId Id, float X, float Y, float Height = float.NaN);

/// <summary>E-07 <c>VisionChanged</c>: the cells one team gained or lost sight of in a tick (cell index = y * width + x).</summary>
public sealed record VisionChanged(ulong Tick, ushort Team, int[] RevealedCells, int[] HiddenCells, int NewlyExploredCount);

/// <summary>E-07 <c>EntityRevealed</c>: tracked entities that entered a team's sight (ascending packed ID).</summary>
public sealed record EntityRevealed(ulong Tick, ushort Team, EntityId[] Entities);

/// <summary>E-07 <c>EntityHidden</c>: tracked entities that left a team's sight (ascending packed ID).</summary>
public sealed record EntityHidden(ulong Tick, ushort Team, EntityId[] Entities);

/// <summary>
/// Everything one <see cref="IVisionBackend.Compute"/> changed: at most one event of each kind per
/// team, never one per cell or per viewer. Empty when nothing changed.
/// </summary>
public sealed record VisionBatch(
	ulong Tick,
	IReadOnlyList<VisionChanged> VisionChanged,
	IReadOnlyList<EntityRevealed> EntityRevealed,
	IReadOnlyList<EntityHidden> EntityHidden)
{
	public bool IsEmpty => VisionChanged.Count == 0 && EntityRevealed.Count == 0 && EntityHidden.Count == 0;
}

/// <summary>
/// IVisionBackend (C-15, M5-01): batched grid visibility per team. The backend owns separate
/// visibility state (visible now, explored ever) over the geometry of a <see cref="NavigationWorld"/>
/// (C-08); it never writes to the world. Callers push viewer and target positions in batches, call
/// <see cref="Compute"/> once per tick, and read the changes from the returned batch.
///
/// Rules (the C++ port, M5-02, must match them exactly):
/// - Cells are the world's cells. A viewer acts from the centre of its own cell; a cell is in range when
///   its centre is within Radius of that centre (dx² + dy² ≤ (Radius / CellSize)² in cell units).
/// - The viewer's own cell is always seen. An out-of-grid viewer sees nothing.
/// - Line of sight: the cells strictly between viewer cell and target cell on the integer Bresenham line
///   (error term err = dx + dy, both axes step when e2 ≥ dy and e2 ≤ dx, i.e. diagonal ties step both)
///   must not be blockers. A blocker cell itself can be seen, so walls are visible, not what is behind them.
/// - Cone: a cell is inside when dot(d, facing) ≥ |d| · cos(ConeAngle / 2) (inclusive, with a 1e-9 tolerance), d being the cell
///   offset from the viewer cell; a zero facing vector disables the cone.
/// - Height: by default (policy <c>Flat</c>) the grid is 2D in both modes: elevation never affects visibility;
///   only blockers occlude. <see cref="GridVisionBackend"/> offers an opt-in <c>HeightAware2_5D</c> policy
///   (M8-07, docs/vision.md "Height-aware line of sight"); the native backend stays Flat.
/// - Visibility is not shared between teams.
/// </summary>
public interface IVisionBackend
{
	int WidthCells { get; }
	int HeightCells { get; }
	int TeamCount { get; }

	/// <summary>Sets the grid geometry from <paramref name="world"/> and the number of teams, and clears all state. Blockers are the world's blocked cells.</summary>
	void Configure(NavigationWorld world, int teamCount);

	/// <summary>Re-reads the world's blocked cells; call after the navigation grid changed. Visibility is recomputed on the next tick.</summary>
	void SyncBlockers(NavigationWorld world);

	/// <summary>Adds or updates viewers. Returns how many were accepted (team in range, finite values).</summary>
	int UpdateViewers(ReadOnlySpan<VisionViewer> viewers);

	/// <summary>Removes a viewer; false when unknown.</summary>
	bool RemoveViewer(EntityId id);

	/// <summary>Adds or updates tracked entities. Returns how many were accepted.</summary>
	int UpdateTargets(ReadOnlySpan<VisionTarget> targets);

	/// <summary>Stops tracking an entity; teams that saw it get an <c>EntityHidden</c> on the next tick.</summary>
	bool RemoveTarget(EntityId id);

	/// <summary>Recomputes visibility for every team and returns what changed since the last call.</summary>
	VisionBatch Compute(ulong tick);

	bool IsVisible(ushort team, CellCoord cell);

	/// <summary>True if the team has ever seen the cell (visible cells are explored too).</summary>
	bool IsExplored(ushort team, CellCoord cell);

	/// <summary>True if the tracked entity is currently visible to the team.</summary>
	bool IsEntityVisible(ushort team, EntityId id);
}
