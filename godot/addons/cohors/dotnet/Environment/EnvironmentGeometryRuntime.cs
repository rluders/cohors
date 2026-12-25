#pragma warning disable IDE1006 // Contract method names are snake_case so GDScript can call them.
using System;
using Godot;
using Cohors.Navigation;
using Cohors.Navigation.Grid;

namespace Cohors.Environment;

/// <summary>
/// The host wiring for the environment geometry (M8-10): binds a <see cref="NavigationGridRuntime"/>
/// and an optional <see cref="EnvironmentGeometryResource"/> to an
/// <see cref="EnvironmentGeometryPublisher"/>. Nothing is published until <see cref="commit"/>, which
/// the host calls once per simulation tick boundary; runtime obstacle changes and staged edits become
/// visible together then. C# consumers read <see cref="Snapshot"/> once per batch; the scalar getters
/// below are for GDScript configuration, tests and debug, not for per-entity queries.
/// The node never writes the navigation grid. When the navigation grid is replaced, the geometry is
/// rebound on the next commit from the companion resource: edits staged and committed on the old
/// binding are not carried over (the host replays them), and a failed rebind withdraws the old
/// geometry so reads report no snapshot and staging is refused until a commit succeeds.
/// </summary>
[GlobalClass]
[Icon("res://addons/cohors/icons/environment_geometry.svg")]
public partial class EnvironmentGeometryRuntime : Node
{
	private NavigationGridRuntime? _navigation;
	private EnvironmentGeometryResource? _geometry;
	private EnvironmentGeometryPublisher? _publisher;
	private ulong _lastGeneration;

	/// <summary>The navigation runtime that owns the grid. Setting it drops the published geometry.</summary>
	[Export]
	public NavigationGridRuntime? Navigation
	{
		get => _navigation;
		set
		{
			_navigation = value;
			Drop();
		}
	}

	/// <summary>The authored companion data; optional. Setting it drops the published geometry.</summary>
	[Export]
	public EnvironmentGeometryResource? Geometry
	{
		get => _geometry;
		set
		{
			_geometry = value;
			Drop();
		}
	}

	/// <summary>The current committed snapshot for C# consumers, or null before the first successful commit.</summary>
	public EnvironmentGeometrySnapshot? Snapshot => _publisher?.Current;

	/// <summary>The staging/publishing object for C# hosts, or null before the first successful commit.</summary>
	public EnvironmentGeometryPublisher? Publisher => _publisher;

	/// <summary>
	/// Publishes staged edits and navigation changes as one generation and returns it; 0 when there
	/// is no grid or the companion data does not fit it (an error is pushed). The first call, and the
	/// first after the grid was reset, binds to the navigation world and discards staged edits.
	/// </summary>
	public long commit()
	{
		if (_navigation?.World is not { } world)
		{
			Drop();
			GD.PushError("EnvironmentGeometryRuntime has no navigation grid");
			return 0;
		}
		if (_publisher == null || !ReferenceEquals(_publisher.World, world))
		{
			// The predecessor is withdrawn (reads and staging stop) even when the rebind fails; a
			// reader that already holds its snapshot keeps it.
			Drop();
			try
			{
				_publisher = new EnvironmentGeometryPublisher(world, _geometry?.Decoded, _lastGeneration);
			}
			catch (EnvironmentGeometryFormatException error)
			{
				GD.PushError($"EnvironmentGeometryRuntime: {error.Message}");
				return 0;
			}
		}
		_lastGeneration = _publisher.Commit().Generation;
		return (long)_lastGeneration;
	}

	public bool has_snapshot() => _publisher != null;

	/// <summary>The committed generation token (compare for equality only); 0 before the first commit.</summary>
	public long get_generation() => (long)(_publisher?.Current.Generation ?? 0);

	/// <summary>The navigation revision the committed snapshot was built from.</summary>
	public long get_source_revision() => (long)(_publisher?.Current.SourceRevision ?? 0);

	public long get_chunk_source_revision(Vector2I chunk) =>
		_publisher?.Current.ChunkSourceRevision(new ChunkCoord(chunk.X, chunk.Y)) ?? 0;

	/// <summary>Stages an occlusion edit (0 unknown, 1 open, 2 occluder; top_height NaN = unknown) for the next commit.</summary>
	public bool stage_occlusion(Vector2I cell, int state, float top_height)
	{
		if (_publisher == null || state < 0 || state > (int)OcclusionState.Occluder
			|| (state == (int)OcclusionState.Occluder && (float.IsInfinity(top_height) || top_height < 0f)))
		{
			return false;
		}
		return _publisher.StageOcclusion(new CellCoord(cell.X, cell.Y), (OcclusionState)state, top_height);
	}

	public bool stage_terrain_tag(Vector2I cell, int tag) =>
		_publisher != null && tag >= 0 && tag <= ushort.MaxValue && _publisher.StageTerrainTag(new CellCoord(cell.X, cell.Y), (ushort)tag);

	/// <summary>0 unknown (also out of bounds and before the first commit), 1 open, 2 occluder.</summary>
	public int occlusion_at(Vector2I cell) => (int)Read(cell).Occlusion;

	/// <summary>The occluder top in world units; NaN when unknown, not an occluder, or out of bounds.</summary>
	public float top_height_at(Vector2I cell) => Read(cell).OccluderTopHeight;

	public int terrain_tag_at(Vector2I cell) => Read(cell).TerrainTag;

	public float ground_elevation_at(Vector2I cell) => Read(cell).GroundElevation;

	private EnvironmentCell Read(Vector2I cell) =>
		_publisher?.Current.GetCell(new CellCoord(cell.X, cell.Y)) ?? EnvironmentCell.OutOfBounds;

	/// <summary>Withdraws the publisher, remembering its generation so a successor never reuses one.</summary>
	private void Drop()
	{
		if (_publisher != null)
		{
			_lastGeneration = Math.Max(_lastGeneration, _publisher.Current.Generation);
		}
		_publisher = null;
	}
}
