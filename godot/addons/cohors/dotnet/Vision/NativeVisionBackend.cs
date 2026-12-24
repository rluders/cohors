namespace Cohors.Vision;

using System;
using System.Collections.Generic;
using Godot;
using Cohors.Core;
using Cohors.Navigation.Grid;

/// <summary>Which <see cref="IVisionBackend"/> <see cref="VisionBackends.Create"/> returns (M5-02).</summary>
public enum VisionImplementation
{
	/// <summary>Native when the cohors_native extension is loaded, else managed.</summary>
	Auto = 0,
	/// <summary>The C# <see cref="GridVisionBackend"/>: the reference and the fallback.</summary>
	Managed = 1,
	/// <summary>The C++ rts_core vision grid through the CohorsVision extension class.</summary>
	Native = 2,
}

/// <summary>The switch between the C# and C++ vision backends (M5-02). Both follow the rules of <see cref="IVisionBackend"/>.</summary>
public static class VisionBackends
{
	/// <summary>
	/// A backend of the requested kind. <see cref="VisionImplementation.Native"/> without the extension
	/// loaded throws <see cref="InvalidOperationException"/>; <see cref="VisionImplementation.Auto"/>
	/// falls back to managed.
	/// </summary>
	public static IVisionBackend Create(VisionImplementation implementation = VisionImplementation.Auto) => implementation switch
	{
		VisionImplementation.Managed => new GridVisionBackend(),
		VisionImplementation.Native => (IVisionBackend?)NativeVisionBackend.Create()
			?? throw new InvalidOperationException("the cohors_native extension is not loaded"),
		_ => (IVisionBackend?)NativeVisionBackend.Create() ?? new GridVisionBackend(),
	};
}

/// <summary>
/// <see cref="IVisionBackend"/> over the native CohorsVision (C-15, M5-02): the C++ port of
/// <see cref="GridVisionBackend"/>, with the same visible cells, explored cells and events for the same
/// calls. <see cref="UpdateViewers"/>, <see cref="UpdateTargets"/> and <see cref="Compute"/> are one call
/// across the language boundary each, however many viewers or cells they carry (ADR-009). Not thread-safe.
/// </summary>
public sealed class NativeVisionBackend : IVisionBackend
{
	public const string ClassName = "CohorsVision";

	private static readonly StringName ConfigureMethod = "configure";
	private static readonly StringName SetBlockersMethod = "set_blockers";
	private static readonly StringName UpdateViewersMethod = "update_viewers";
	private static readonly StringName RemoveViewerMethod = "remove_viewer";
	private static readonly StringName UpdateTargetsMethod = "update_targets";
	private static readonly StringName RemoveTargetMethod = "remove_target";
	private static readonly StringName ComputeMethod = "compute";
	private static readonly StringName IsVisibleMethod = "is_visible";
	private static readonly StringName IsExploredMethod = "is_explored";
	private static readonly StringName IsEntityVisibleMethod = "is_entity_visible";
	private static readonly StringName MemoryMethod = "get_memory_bytes";

	private readonly GodotObject _native;
	private int _width;
	private int _height;
	private int _teamCount;
	private bool _configured;
	private long[] _seenChunkRevisions = Array.Empty<long>();
	private byte[] _blockers = Array.Empty<byte>();

	private NativeVisionBackend(GodotObject native)
	{
		_native = native;
	}

	/// <summary>True when the cohors_native extension, and so CohorsVision, is loaded.</summary>
	public static bool Available => ClassDB.ClassExists(ClassName);

	/// <summary>A new native backend, or null when the extension is not loaded.</summary>
	public static NativeVisionBackend? Create() =>
		Available && ClassDB.Instantiate(ClassName).AsGodotObject() is { } native ? new NativeVisionBackend(native) : null;

	/// <summary>Calls made across the language boundary so far; batch tests and diagnostics read it.</summary>
	public long BoundaryCalls { get; private set; }

	public int WidthCells => _width;
	public int HeightCells => _height;
	public int TeamCount => _teamCount;

	/// <summary>The native estimate: capacities of the C++ bitmaps and tables.</summary>
	public long EstimatedBytes() => Call(MemoryMethod).AsInt64();

	public void Configure(NavigationWorld world, int teamCount)
	{
		ArgumentNullException.ThrowIfNull(world);
		if (teamCount < 1 || teamCount > ushort.MaxValue)
		{
			throw new ArgumentOutOfRangeException(nameof(teamCount), "the backend needs between 1 and 65535 teams");
		}
		if (!Call(ConfigureMethod, world.WidthCells, world.HeightCells, world.CellSize, world.OriginX, world.OriginY, teamCount).AsBool())
		{
			throw new ArgumentException("the native backend rejected the world's geometry", nameof(world));
		}
		_width = world.WidthCells;
		_height = world.HeightCells;
		_teamCount = teamCount;
		_blockers = new byte[_width * _height];
		_seenChunkRevisions = new long[world.ChunksX * world.ChunksY];
		Array.Fill(_seenChunkRevisions, -1L);
		_configured = true;
		SyncBlockers(world);
	}

	public void SyncBlockers(NavigationWorld world)
	{
		RequireConfigured();
		if (world.WidthCells != _width || world.HeightCells != _height)
		{
			throw new ArgumentException("the world's size differs from the configured grid", nameof(world));
		}
		var chunkSize = world.ChunkSize;
		var changed = false;
		for (var cy = 0; cy < world.ChunksY; cy++)
		{
			for (var cx = 0; cx < world.ChunksX; cx++)
			{
				var revision = world.ChunkRevision(new ChunkCoord(cx, cy));
				var slot = cy * world.ChunksX + cx;
				if (revision == _seenChunkRevisions[slot])
				{
					continue;
				}
				_seenChunkRevisions[slot] = revision;
				var x1 = Math.Min(_width, (cx + 1) * chunkSize);
				var y1 = Math.Min(_height, (cy + 1) * chunkSize);
				for (var y = cy * chunkSize; y < y1; y++)
				{
					for (var x = cx * chunkSize; x < x1; x++)
					{
						_blockers[y * _width + x] = world.GetCell(new CellCoord(x, y)).Blocked ? (byte)1 : (byte)0;
					}
				}
				changed = true;
			}
		}
		if (changed)
		{
			Call(SetBlockersMethod, _blockers);
		}
	}

	public int UpdateViewers(ReadOnlySpan<VisionViewer> viewers)
	{
		RequireConfigured();
		if (viewers.IsEmpty)
		{
			return 0;
		}
		var ids = new long[viewers.Length];
		var teams = new int[viewers.Length];
		var values = new float[viewers.Length * 7];
		for (var i = 0; i < viewers.Length; i++)
		{
			ref readonly var v = ref viewers[i];
			ids[i] = v.Id.ToGodot();
			teams[i] = v.Team;
			values[i * 7] = v.X;
			values[i * 7 + 1] = v.Y;
			values[i * 7 + 2] = v.Radius;
			values[i * 7 + 3] = v.FacingX;
			values[i * 7 + 4] = v.FacingY;
			values[i * 7 + 5] = v.ConeAngle;
		}
		return Call(UpdateViewersMethod, ids, teams, values).AsInt32();
	}

	public bool RemoveViewer(EntityId id) => Call(RemoveViewerMethod, id.ToGodot()).AsBool();

	public int UpdateTargets(ReadOnlySpan<VisionTarget> targets)
	{
		RequireConfigured();
		if (targets.IsEmpty)
		{
			return 0;
		}
		var ids = new long[targets.Length];
		var positions = new float[targets.Length * 2];
		for (var i = 0; i < targets.Length; i++)
		{
			ids[i] = targets[i].Id.ToGodot();
			positions[i * 2] = targets[i].X;
			positions[i * 2 + 1] = targets[i].Y;
		}
		return Call(UpdateTargetsMethod, ids, positions).AsInt32();
	}

	public bool RemoveTarget(EntityId id) => Call(RemoveTargetMethod, id.ToGodot()).AsBool();

	public VisionBatch Compute(ulong tick)
	{
		RequireConfigured();
		var rows = Call(ComputeMethod).AsGodotDictionary();
		var cellTeams = rows["cell_teams"].AsInt32Array();
		var revealedCells = rows["revealed_cells"].AsInt32Array();
		var revealedOffsets = rows["revealed_offsets"].AsInt32Array();
		var hiddenCells = rows["hidden_cells"].AsInt32Array();
		var hiddenOffsets = rows["hidden_offsets"].AsInt32Array();
		var explored = rows["newly_explored"].AsInt32Array();
		var changed = new List<VisionChanged>(cellTeams.Length);
		for (var g = 0; g < cellTeams.Length; g++)
		{
			changed.Add(new VisionChanged(tick, (ushort)cellTeams[g],
				revealedCells[revealedOffsets[g]..revealedOffsets[g + 1]],
				hiddenCells[hiddenOffsets[g]..hiddenOffsets[g + 1]],
				explored[g]));
		}
		var revealed = new List<EntityRevealed>();
		var revealTeams = rows["reveal_teams"].AsInt32Array();
		var revealedEntities = rows["revealed_entities"].AsInt64Array();
		var revealOffsets = rows["reveal_offsets"].AsInt32Array();
		for (var g = 0; g < revealTeams.Length; g++)
		{
			revealed.Add(new EntityRevealed(tick, (ushort)revealTeams[g], Entities(revealedEntities, revealOffsets[g], revealOffsets[g + 1])));
		}
		var hidden = new List<EntityHidden>();
		var hideTeams = rows["hide_teams"].AsInt32Array();
		var hiddenEntities = rows["hidden_entities"].AsInt64Array();
		var hideOffsets = rows["hide_offsets"].AsInt32Array();
		for (var g = 0; g < hideTeams.Length; g++)
		{
			hidden.Add(new EntityHidden(tick, (ushort)hideTeams[g], Entities(hiddenEntities, hideOffsets[g], hideOffsets[g + 1])));
		}
		return new VisionBatch(tick, changed, revealed, hidden);
	}

	public bool IsVisible(ushort team, CellCoord cell) => Call(IsVisibleMethod, (int)team, cell.X, cell.Y).AsBool();

	public bool IsExplored(ushort team, CellCoord cell) => Call(IsExploredMethod, (int)team, cell.X, cell.Y).AsBool();

	public bool IsEntityVisible(ushort team, EntityId id) => Call(IsEntityVisibleMethod, (int)team, id.ToGodot()).AsBool();

	private static EntityId[] Entities(long[] packed, int start, int end)
	{
		var result = new EntityId[end - start];
		for (var i = 0; i < result.Length; i++)
		{
			result[i] = EntityId.FromGodot(packed[start + i]);
		}
		return result;
	}

	private void RequireConfigured()
	{
		if (!_configured)
		{
			throw new InvalidOperationException("Configure the backend before using it");
		}
	}

	private Variant Call(StringName method, params Variant[] args)
	{
		BoundaryCalls++;
		return _native.Call(method, args);
	}
}
