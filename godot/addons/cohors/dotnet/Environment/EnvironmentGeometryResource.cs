#pragma warning disable IDE1006 // Contract method names are snake_case so GDScript can call them.
using System;
using Godot;
using Cohors.Navigation.Grid;

namespace Cohors.Environment;

/// <summary>
/// The authored companion layer saved as a resource (M8-10): per-cell occlusion and terrain tags for
/// one <see cref="Cohors.Navigation.NavigationGridResource"/> layout. <see cref="Data"/> holds
/// the versioned binary format (magic CEGM); it never alters the CNWG data. GDScript fills it with
/// <see cref="set_cells"/> and wires it into an <see cref="EnvironmentGeometryRuntime"/>.
/// </summary>
[GlobalClass]
[Icon("res://addons/cohors/icons/environment_geometry.svg")]
public partial class EnvironmentGeometryResource : Resource
{
	private byte[] _data = Array.Empty<byte>();
	private EnvironmentGeometryData? _decoded;

	/// <summary>The serialized companion data. Setting it drops the decoded form.</summary>
	[Export]
	public byte[] Data
	{
		get => _data;
		set
		{
			_data = value ?? Array.Empty<byte>();
			_decoded = null;
		}
	}

	/// <summary>The decoded data, or null when there is none. Throws on malformed data.</summary>
	public EnvironmentGeometryData? Decoded => _decoded ??= _data.Length == 0 ? null : EnvironmentGeometryData.Deserialize(_data);

	/// <summary>
	/// Replaces the data from row-major arrays (index = y * width + x). Occlusion codes: 0 unknown,
	/// 1 open, 2 occluder. A top height is NaN when unknown, otherwise &gt;= 0 (0 is a real zero-height
	/// occluder). Terrain tags are opaque ids, 0 = none. Returns an empty string, or the error.
	/// </summary>
	public string set_cells(int width, int height, int chunkSize, int[] occlusion, float[] topHeight, int[] terrainTag)
	{
		try
		{
			var states = new byte[occlusion.Length];
			for (var i = 0; i < occlusion.Length; i++)
			{
				if (occlusion[i] < 0 || occlusion[i] > (int)OcclusionState.Occluder)
				{
					return $"occlusion code {occlusion[i]} at index {i} is not 0 (unknown), 1 (open) or 2 (occluder)";
				}
				states[i] = (byte)occlusion[i];
			}
			var tags = new ushort[terrainTag.Length];
			for (var i = 0; i < terrainTag.Length; i++)
			{
				if (terrainTag[i] < 0 || terrainTag[i] > ushort.MaxValue)
				{
					return $"terrain tag {terrainTag[i]} at index {i} is outside 0..{ushort.MaxValue}";
				}
				tags[i] = (ushort)terrainTag[i];
			}
			var decoded = EnvironmentGeometryData.FromCells(width, height, chunkSize, states, topHeight, tags);
			_data = decoded.Serialize();
			_decoded = decoded;
			EmitChanged();
			return string.Empty;
		}
		catch (ArgumentException error)
		{
			return error.Message;
		}
	}

	public bool has_data() => _data.Length > 0;

	public int width_cells() => Decoded?.WidthCells ?? 0;

	public int height_cells() => Decoded?.HeightCells ?? 0;

	public int chunk_size() => Decoded?.ChunkSize ?? 0;

	/// <summary>The authored occlusion code (0 unknown, 1 open, 2 occluder); 0 outside the grid.</summary>
	public int occlusion_at(int x, int y) => Decoded is { } d ? (int)d.GetOcclusion(new CellCoord(x, y), out _) : 0;

	/// <summary>The authored top height, NaN when unknown or absent.</summary>
	public float top_height_at(int x, int y)
	{
		if (Decoded is not { } d)
		{
			return float.NaN;
		}
		d.GetOcclusion(new CellCoord(x, y), out var top);
		return top;
	}

	public int terrain_tag_at(int x, int y) => Decoded?.GetTerrainTag(new CellCoord(x, y)) ?? 0;
}
