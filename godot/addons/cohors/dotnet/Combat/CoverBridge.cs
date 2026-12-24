namespace Cohors.Combat;

using Godot;
using Cohors.Environment;
using Cohors.Movement;
using Cohors.Navigation.Grid;

/// <summary>
/// GDScript-facing handle on the cover and terrain queries (M8-09): the same contract as
/// <see cref="CoverQuery"/>, over a grid and shared geometry publisher this bridge owns. Edits
/// (<c>SetElevation</c>, <c>SetOccluder</c>, <c>ClearOccluder</c>, <c>SetTerrainTag</c>) are staged and
/// become visible to queries at <c>commit()</c>, as for any other snapshot consumer. GDScript passes ground positions
/// (3D: x,z; 2D: x,y) and heights, and gets plain Dictionaries of facts back; mapping them to damage
/// or accuracy stays in the game's script. One call per pair or per batch, never per entity per frame.
/// </summary>
[GlobalClass]
public partial class CoverBridge : RefCounted
{
	private NavigationWorld _world = new(1, 1, 1f, 1);
	private EnvironmentGeometryPublisher _publisher;
	private SnapshotCoverGeometry _geometry;

	public CoverBridge()
	{
		_publisher = new EnvironmentGeometryPublisher(_world);
		_geometry = new SnapshotCoverGeometry(_publisher.Current);
	}

	/// <summary>Builds an empty grid. Replaces any earlier data.</summary>
	public void configure(int widthCells, int heightCells, float cellSize, Vector2 origin)
	{
		_world = new NavigationWorld(widthCells, heightCells, cellSize, 16, origin.X, origin.Y);
		_publisher = new EnvironmentGeometryPublisher(_world);
		_geometry = new SnapshotCoverGeometry(_publisher.Current);
	}

	public bool set_elevation(Vector2I cell, float elevation) => _world.SetElevation(new CellCoord(cell.X, cell.Y), elevation);

	/// <summary>Stages an occluder with a known top height (≥ 0; false otherwise or outside the grid).</summary>
	public bool set_occluder(Vector2I cell, float topHeight) =>
		float.IsFinite(topHeight) && topHeight >= 0f
		&& _publisher.StageOcclusion(new CellCoord(cell.X, cell.Y), OcclusionState.Occluder, topHeight);

	/// <summary>Stages "no occlusion data" for the cell (the authored data is removed).</summary>
	public bool clear_occluder(Vector2I cell) => _publisher.StageOcclusion(new CellCoord(cell.X, cell.Y), OcclusionState.Unknown);

	/// <summary>Stages an opaque terrain tag id (1..65535; 0 clears it).</summary>
	public bool set_terrain_tag(Vector2I cell, int tag) =>
		tag >= 0 && tag <= ushort.MaxValue && _publisher.StageTerrainTag(new CellCoord(cell.X, cell.Y), (ushort)tag);

	/// <summary>Publishes staged edits as one snapshot generation; queries read it from now on.</summary>
	public void commit()
	{
		_geometry = new SnapshotCoverGeometry(_publisher.Commit());
	}

	public long get_revision() => (long)_geometry.Revision;

	/// <summary>Keys: status ("ok", "invalid_input", "out_of_bounds"), revision, exposure, cover_class ("none","light","heavy","full"), samples, blocked_samples, first_blocking_cell.</summary>
	public Godot.Collections.Dictionary query(Vector2 attackerGround, float attackerHeight, Vector2 targetGround, float targetHeight, float targetRadius)
	{
		var r = CoverQuery.Evaluate(_geometry, new CoverRequest(
			new Vec2(attackerGround.X, attackerGround.Y), attackerHeight,
			new Vec2(targetGround.X, targetGround.Y), targetHeight, targetRadius));
		return new Godot.Collections.Dictionary
		{
			["status"] = StatusName(r.Status),
			["revision"] = (long)r.Revision,
			["exposure"] = r.Exposure,
			["cover_class"] = r.Class.ToString().ToLowerInvariant(),
			["samples"] = r.SampleCount,
			["blocked_samples"] = r.BlockedSamples,
			["first_blocking_cell"] = new Vector2I(r.FirstBlockingCellX, r.FirstBlockingCellY),
		};
	}

	/// <summary>Keys: status, revision, elevation, slope_degrees, occludes, tag (0 when none).</summary>
	public Godot.Collections.Dictionary get_terrain_facts(Vector2 ground)
	{
		var f = CoverQuery.GetTerrainFacts(_geometry, new Vec2(ground.X, ground.Y));
		return new Godot.Collections.Dictionary
		{
			["status"] = StatusName(f.Status),
			["revision"] = (long)f.Revision,
			["elevation"] = f.Elevation,
			["slope_degrees"] = f.SlopeDegrees,
			["occludes"] = f.Occludes,
			["tag"] = (int)f.Tag,
		};
	}

	private static string StatusName(EnvironmentQueryStatus s) => s switch
	{
		EnvironmentQueryStatus.Ok => "ok",
		EnvironmentQueryStatus.InvalidInput => "invalid_input",
		_ => "out_of_bounds",
	};
}
