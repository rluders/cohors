using System;
using System.Collections.Generic;
using Godot;
using RTSFramework.Navigation.Grid;

namespace RTSFramework.Navigation;

/// <summary>
/// A native flow field (M2-10): a CohorsFlowField built by the C++ core, with the managed cache
/// rules. The dependency chunks come from the native build; their revisions are read from the
/// world at build time, exactly as for <see cref="FlowField"/>.
/// </summary>
public sealed class NativeFlowField : ICachedFlowField
{
	private readonly GodotObject _native;
	private readonly (ChunkCoord Chunk, uint Revision)[] _dependencies;

	internal NativeFlowField(GodotObject native, NavigationWorld world, CellCoord goal, DiagonalPolicy diagonals)
	{
		_native = native;
		Goal = goal;
		Diagonals = diagonals;
		Width = world.WidthCells;
		Height = world.HeightCells;
		var chunks = native.Call("get_dependencies").AsInt32Array();
		_dependencies = new (ChunkCoord, uint)[chunks.Length];
		for (var i = 0; i < chunks.Length; i++)
		{
			var chunk = new ChunkCoord(chunks[i] % world.ChunksX, chunks[i] / world.ChunksX);
			_dependencies[i] = (chunk, world.ChunkRevision(chunk));
		}
		Bytes = native.Call("get_bytes").AsInt64();
		Expanded = native.Call("get_expanded").AsInt32();
	}

	public CellCoord Goal { get; }
	public DiagonalPolicy Diagonals { get; }
	public long Bytes { get; }
	public int Expanded { get; }
	public int Width { get; }
	public int Height { get; }
	public IReadOnlyList<(ChunkCoord Chunk, uint Revision)> Dependencies => _dependencies;

	public bool IsCurrent(NavigationWorld world) => FlowField.DependenciesCurrent(world, Width, Height, _dependencies);

	/// <summary>One boundary call for the whole batch.</summary>
	public Vector2[] Sample2D(Vector2[] positions) => _native.Call("sample_2d", positions).AsVector2Array();

	public Vector3[] Sample3D(Vector3[] positions) => _native.Call("sample_3d", positions).AsVector3Array();

	/// <summary>Per cell: 0..7, 8 at the goal, -1 with no direction (for equivalence checks).</summary>
	public sbyte[] DirectionCodes()
	{
		var bytes = _native.Call("get_direction_codes").AsByteArray();
		var codes = new sbyte[bytes.Length];
		Buffer.BlockCopy(bytes, 0, codes, 0, bytes.Length);
		return codes;
	}

	public long[] Costs() => _native.Call("get_costs").AsInt64Array();
}
