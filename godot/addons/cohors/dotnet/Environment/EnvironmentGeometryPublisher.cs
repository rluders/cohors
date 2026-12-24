using System;
using Cohors.Navigation.Grid;

namespace Cohors.Environment;

/// <summary>
/// Builds and publishes <see cref="EnvironmentGeometrySnapshot"/>s from a <see cref="NavigationWorld"/>
/// plus optional authored occlusion/terrain data (M8-10). The world is only read: its layout, elevation,
/// blocked flags and chunk revisions are the source of truth and are never written.
///
/// Per cell: authored occlusion (Open/Occluder) wins; otherwise a navigation-blocked cell is an
/// occluder with unknown top height and source <see cref="OcclusionSource.NavigationBlocked"/>; otherwise
/// the cell is Unknown. No blocker identity is invented for blocked cells.
///
/// Staging (<see cref="StageOcclusion"/>, <see cref="StageTerrainTag"/>) and changes to the world are
/// invisible to readers until <see cref="Commit"/>, which the host calls at the simulation-tick
/// boundary. Commit rebuilds only chunks whose source chunk revision or authored data changed and
/// publishes all of them in one new generation; with nothing changed it returns the current
/// snapshot and the generation stays. Main thread only.
/// </summary>
public sealed class EnvironmentGeometryPublisher
{
	private readonly NavigationWorld _world;
	private readonly EnvironmentGeometryData _authored;

	/// <param name="world">The grid to read; its layout defines the geometry's layout.</param>
	/// <param name="authored">Optional companion data. It is copied; later changes to the argument are not seen.</param>
	/// <param name="previousGeneration">
	/// The generation of a snapshot this publisher replaces (a rebind to a new world); the first
	/// snapshot is the next one, so a stale token can never equal a new generation.
	/// </param>
	public EnvironmentGeometryPublisher(NavigationWorld world, EnvironmentGeometryData? authored = null, ulong previousGeneration = 0)
	{
		ArgumentNullException.ThrowIfNull(world);
		_world = world;
		if (authored == null)
		{
			_authored = new EnvironmentGeometryData(world.WidthCells, world.HeightCells, world.ChunkSize);
		}
		else
		{
			if (!authored.Matches(world))
			{
				throw new EnvironmentGeometryFormatException(
					$"environment geometry was authored for {authored.WidthCells}x{authored.HeightCells} cells with chunk size {authored.ChunkSize}; " +
					$"the grid is {world.WidthCells}x{world.HeightCells} with chunk size {world.ChunkSize}");
			}
			_authored = EnvironmentGeometryData.Deserialize(authored.Serialize());
		}
		Current = Build(null, previousGeneration + 1)!;
	}

	/// <summary>The grid this publisher reads.</summary>
	public NavigationWorld World => _world;

	/// <summary>The last committed snapshot. Read it once per batch and use that reference throughout.</summary>
	public EnvironmentGeometrySnapshot Current { get; private set; }

	/// <summary>Stages an occlusion edit for the next commit. False outside the grid.</summary>
	public bool StageOcclusion(CellCoord cell, OcclusionState state, float topHeight = float.NaN) =>
		_authored.SetOcclusion(cell, state, topHeight);

	/// <summary>Stages a terrain tag (0 = none) for the next commit. False outside the grid.</summary>
	public bool StageTerrainTag(CellCoord cell, ushort tag) => _authored.SetTerrainTag(cell, tag);

	/// <summary>
	/// Publishes everything staged and every world change since the last commit as one generation.
	/// Returns the new snapshot, or the unchanged current one when there was nothing to publish.
	/// </summary>
	public EnvironmentGeometrySnapshot Commit()
	{
		if (Build(Current, Current.Generation + 1) is { } next)
		{
			Current = next;
		}
		return Current;
	}

	/// <summary>Null when <paramref name="previous"/> is still up to date.</summary>
	private EnvironmentGeometrySnapshot? Build(EnvironmentGeometrySnapshot? previous, ulong generation)
	{
		var chunks = new EnvironmentChunk[_world.ChunksX * _world.ChunksY];
		var changed = previous == null;
		for (var cy = 0; cy < _world.ChunksY; cy++)
		{
			for (var cx = 0; cx < _world.ChunksX; cx++)
			{
				var coord = new ChunkCoord(cx, cy);
				var slot = cy * _world.ChunksX + cx;
				var revision = _world.ChunkRevision(coord);
				var version = _authored.ChunkVersion(coord);
				var old = previous?.ChunkAt(slot);
				if (old != null && old.SourceRevision == revision && old.AuthoredVersion == version)
				{
					chunks[slot] = old;
					continue;
				}
				chunks[slot] = BuildChunk(coord, revision, version);
				changed = true;
			}
		}
		return changed ? new EnvironmentGeometrySnapshot(_world, chunks, generation, _world.Revision) : null;
	}

	private EnvironmentChunk BuildChunk(ChunkCoord coord, uint revision, uint version)
	{
		var size = _world.ChunkSize;
		var cells = size * size;
		var occlusion = new byte[cells];
		var source = new byte[cells];
		var top = new float[cells];
		var tag = new ushort[cells];
		var elevation = new float[cells];
		Array.Fill(top, float.NaN);
		for (var i = 0; i < cells; i++)
		{
			var cell = new CellCoord(coord.X * size + i % size, coord.Y * size + i / size);
			if (!_world.InBounds(cell))
			{
				continue;
			}
			var nav = _world.GetCell(cell);
			elevation[i] = nav.Elevation;
			tag[i] = _authored.GetTerrainTag(cell);
			var state = _authored.GetOcclusion(cell, out var height);
			if (state != OcclusionState.Unknown)
			{
				occlusion[i] = (byte)state;
				source[i] = (byte)OcclusionSource.Authored;
				top[i] = height;
			}
			else if (nav.Blocked)
			{
				occlusion[i] = (byte)OcclusionState.Occluder;
				source[i] = (byte)OcclusionSource.NavigationBlocked;
			}
		}
		return new EnvironmentChunk(occlusion, source, top, tag, elevation, revision, version);
	}
}
