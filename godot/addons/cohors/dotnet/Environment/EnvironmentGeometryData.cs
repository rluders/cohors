using System;
using System.IO;
using System.Text;
using Cohors.Navigation.Grid;

namespace Cohors.Environment;

/// <summary>
/// The authored (baked) companion layer: per-cell occlusion and terrain tag, in the same chunk layout
/// as a <see cref="NavigationWorld"/> but with no cell size or origin of its own; those always come
/// from the grid it is bound to. It never changes the CNWG v1 format.
///
/// Binary format "CEGM" v1, little-endian: magic, u16 version, i32 width, i32 height, i32 chunk size,
/// then per chunk (row-major, chunkSize² entries each): u8[] occlusion state, f32[] top height
/// (NaN = unknown), u16[] terrain tag. Cells outside the grid inside edge chunks must be Unknown/NaN/0.
/// </summary>
public sealed class EnvironmentGeometryData
{
	public const string Magic = "CEGM";
	public const ushort FormatVersion = 1;
	private const int HeaderBytes = 4 + 2 + 4 * 3;

	/// <summary>Upper bound on cells including edge-chunk padding, so every size computation fits in an int/long.</summary>
	public const long MaxPaddedCells = 1L << 24;

	/// <summary>Cells stored for a layout, padding included, in 64-bit arithmetic (inputs must be >= 1).</summary>
	private static long PaddedCells(int width, int height, int chunkSize)
	{
		var chunksX = ((long)width + chunkSize - 1) / chunkSize;
		var chunksY = ((long)height + chunkSize - 1) / chunkSize;
		// chunkSize <= int.MaxValue, so chunkSize^2 < 2^62; guard the final product against overflow.
		var perChunk = (long)chunkSize * chunkSize;
		return perChunk > MaxPaddedCells || chunksX * chunksY > MaxPaddedCells ? long.MaxValue : chunksX * chunksY * perChunk;
	}

	private readonly AuthoredChunk[] _chunks;

	public EnvironmentGeometryData(int widthCells, int heightCells, int chunkSize)
	{
		if (widthCells < 1 || heightCells < 1)
		{
			throw new ArgumentOutOfRangeException(nameof(widthCells), "the grid needs at least one cell on each axis");
		}
		if (chunkSize < 1)
		{
			throw new ArgumentOutOfRangeException(nameof(chunkSize), "chunk size must be at least 1 cell");
		}
		if (PaddedCells(widthCells, heightCells, chunkSize) > MaxPaddedCells)
		{
			throw new ArgumentOutOfRangeException(nameof(widthCells), $"{widthCells}x{heightCells} cells with chunk size {chunkSize} exceed the supported {MaxPaddedCells} chunk-padded cells");
		}
		WidthCells = widthCells;
		HeightCells = heightCells;
		ChunkSize = chunkSize;
		ChunksX = (widthCells + chunkSize - 1) / chunkSize;
		ChunksY = (heightCells + chunkSize - 1) / chunkSize;
		_chunks = new AuthoredChunk[ChunksX * ChunksY];
		for (var i = 0; i < _chunks.Length; i++)
		{
			_chunks[i] = new AuthoredChunk(chunkSize);
		}
	}

	public int WidthCells { get; }
	public int HeightCells { get; }
	public int ChunkSize { get; }
	public int ChunksX { get; }
	public int ChunksY { get; }

	public bool InBounds(CellCoord cell) => cell.X >= 0 && cell.Y >= 0 && cell.X < WidthCells && cell.Y < HeightCells;

	/// <summary>True when the data was authored for a grid with this layout.</summary>
	public bool Matches(NavigationWorld world) =>
		world.WidthCells == WidthCells && world.HeightCells == HeightCells && world.ChunkSize == ChunkSize;

	/// <summary>The authored occlusion state; Unknown outside the grid.</summary>
	public OcclusionState GetOcclusion(CellCoord cell, out float topHeight)
	{
		topHeight = float.NaN;
		if (!InBounds(cell))
		{
			return OcclusionState.Unknown;
		}
		var (chunk, index) = Locate(cell);
		topHeight = chunk.TopHeight[index];
		return (OcclusionState)chunk.Occlusion[index];
	}

	public ushort GetTerrainTag(CellCoord cell)
	{
		if (!InBounds(cell))
		{
			return 0;
		}
		var (chunk, index) = Locate(cell);
		return chunk.Tag[index];
	}

	/// <summary>
	/// Sets a cell's occlusion. <paramref name="topHeight"/> must be a finite number >= 0 for a known
	/// height or NaN for an unknown one, and is NaN for Unknown/Open. False outside the grid.
	/// </summary>
	public bool SetOcclusion(CellCoord cell, OcclusionState state, float topHeight = float.NaN)
	{
		Validate(state, topHeight);
		if (!InBounds(cell))
		{
			return false;
		}
		var (chunk, index) = Locate(cell);
		var stored = state == OcclusionState.Occluder ? topHeight : float.NaN;
		if (chunk.Occlusion[index] == (byte)state && chunk.TopHeight[index].Equals(stored))
		{
			return true;
		}
		chunk.Occlusion[index] = (byte)state;
		chunk.TopHeight[index] = stored;
		chunk.Version++;
		return true;
	}

	public bool SetTerrainTag(CellCoord cell, ushort tag)
	{
		if (!InBounds(cell))
		{
			return false;
		}
		var (chunk, index) = Locate(cell);
		if (chunk.Tag[index] != tag)
		{
			chunk.Tag[index] = tag;
			chunk.Version++;
		}
		return true;
	}

	/// <summary>Counts edits to a chunk; the publisher rebuilds a chunk when this changed.</summary>
	internal uint ChunkVersion(ChunkCoord chunk) => _chunks[chunk.Y * ChunksX + chunk.X].Version;

	/// <summary>
	/// Builds the data from row-major arrays (index = y * width + x), as a bake does.
	/// </summary>
	public static EnvironmentGeometryData FromCells(int widthCells, int heightCells, int chunkSize,
		ReadOnlySpan<byte> occlusion, ReadOnlySpan<float> topHeight, ReadOnlySpan<ushort> terrainTag)
	{
		var data = new EnvironmentGeometryData(widthCells, heightCells, chunkSize);
		var cells = widthCells * heightCells;
		if (occlusion.Length != cells || topHeight.Length != cells || terrainTag.Length != cells)
		{
			throw new ArgumentException($"cell arrays must hold {cells} entries (occlusion {occlusion.Length}, top height {topHeight.Length}, terrain tag {terrainTag.Length})");
		}
		for (var y = 0; y < heightCells; y++)
		{
			for (var x = 0; x < widthCells; x++)
			{
				var i = y * widthCells + x;
				if (occlusion[i] > (byte)OcclusionState.Occluder)
				{
					throw new ArgumentException($"occlusion state {occlusion[i]} at cell ({x}, {y}) is not 0 (unknown), 1 (open) or 2 (occluder)");
				}
				var cell = new CellCoord(x, y);
				data.SetOcclusion(cell, (OcclusionState)occlusion[i], topHeight[i]);
				data.SetTerrainTag(cell, terrainTag[i]);
			}
		}
		return data;
	}

	public byte[] Serialize()
	{
		using var stream = new MemoryStream();
		using (var writer = new BinaryWriter(stream, Encoding.ASCII, leaveOpen: true))
		{
			writer.Write(Encoding.ASCII.GetBytes(Magic));
			writer.Write(FormatVersion);
			writer.Write(WidthCells);
			writer.Write(HeightCells);
			writer.Write(ChunkSize);
			foreach (var chunk in _chunks)
			{
				writer.Write(chunk.Occlusion);
				foreach (var height in chunk.TopHeight)
				{
					writer.Write(height);
				}
				foreach (var tag in chunk.Tag)
				{
					writer.Write(tag);
				}
			}
		}
		return stream.ToArray();
	}

	public static EnvironmentGeometryData Deserialize(byte[] data)
	{
		ArgumentNullException.ThrowIfNull(data);
		try
		{
			using var reader = new BinaryReader(new MemoryStream(data), Encoding.ASCII);
			var magic = Encoding.ASCII.GetString(reader.ReadBytes(4));
			if (magic != Magic)
			{
				throw new EnvironmentGeometryFormatException($"not environment geometry data: expected magic '{Magic}', found '{magic}'");
			}
			var version = reader.ReadUInt16();
			if (version != FormatVersion)
			{
				throw new EnvironmentGeometryFormatException($"unsupported environment geometry version {version}; this build reads version {FormatVersion}");
			}
			var width = reader.ReadInt32();
			var height = reader.ReadInt32();
			var chunkSize = reader.ReadInt32();
			if (width < 1 || height < 1 || chunkSize < 1)
			{
				throw new EnvironmentGeometryFormatException($"environment geometry header is invalid: {width}x{height} cells, chunk size {chunkSize}");
			}
			var padded = PaddedCells(width, height, chunkSize);
			if (padded > MaxPaddedCells)
			{
				throw new EnvironmentGeometryFormatException($"environment geometry layout {width}x{height} with chunk size {chunkSize} exceeds the supported {MaxPaddedCells} chunk-padded cells");
			}
			var expected = HeaderBytes + padded * (1 + 4 + 2);
			if (expected != data.Length)
			{
				throw new EnvironmentGeometryFormatException($"environment geometry data is {data.Length} bytes; its header describes {expected}");
			}
			var result = new EnvironmentGeometryData(width, height, chunkSize);
			result.ReadChunks(reader);
			return result;
		}
		catch (EndOfStreamException)
		{
			throw new EnvironmentGeometryFormatException("environment geometry data is truncated");
		}
		catch (ArgumentOutOfRangeException error)
		{
			throw new EnvironmentGeometryFormatException($"environment geometry header is invalid: {error.Message}");
		}
	}

	private void ReadChunks(BinaryReader reader)
	{
		var cells = ChunkSize * ChunkSize;
		for (var c = 0; c < _chunks.Length; c++)
		{
			var chunk = _chunks[c];
			var occlusion = reader.ReadBytes(cells);
			if (occlusion.Length != cells)
			{
				throw new EndOfStreamException();
			}
			for (var i = 0; i < cells; i++)
			{
				chunk.TopHeight[i] = reader.ReadSingle();
			}
			for (var i = 0; i < cells; i++)
			{
				chunk.Tag[i] = reader.ReadUInt16();
			}
			var baseX = (c % ChunksX) * ChunkSize;
			var baseY = (c / ChunksX) * ChunkSize;
			for (var i = 0; i < cells; i++)
			{
				var x = baseX + i % ChunkSize;
				var y = baseY + i / ChunkSize;
				var state = occlusion[i];
				var top = chunk.TopHeight[i];
				if (state > (byte)OcclusionState.Occluder)
				{
					throw new EnvironmentGeometryFormatException($"occlusion state {state} at cell ({x}, {y}) is not 0, 1 or 2");
				}
				if (state == (byte)OcclusionState.Occluder ? (float.IsInfinity(top) || top < 0f) : !float.IsNaN(top))
				{
					throw new EnvironmentGeometryFormatException($"top height {top} at cell ({x}, {y}) is invalid for occlusion state {state}");
				}
				if (x >= WidthCells || y >= HeightCells)
				{
					if (state != 0 || chunk.Tag[i] != 0)
					{
						throw new EnvironmentGeometryFormatException($"padding cell ({x}, {y}) outside the grid holds data");
					}
				}
				chunk.Occlusion[i] = state;
			}
		}
		if (reader.BaseStream.Position != reader.BaseStream.Length)
		{
			throw new EnvironmentGeometryFormatException("environment geometry data has trailing bytes");
		}
	}

	private static void Validate(OcclusionState state, float topHeight)
	{
		if (state > OcclusionState.Occluder)
		{
			throw new ArgumentOutOfRangeException(nameof(state), $"{state} is not an occlusion state");
		}
		if (state == OcclusionState.Occluder && (float.IsInfinity(topHeight) || topHeight < 0f))
		{
			throw new ArgumentOutOfRangeException(nameof(topHeight), "an occluder's top height must be NaN (unknown) or a finite number >= 0");
		}
	}

	private (AuthoredChunk Chunk, int Index) Locate(CellCoord cell)
	{
		var chunk = _chunks[(cell.Y / ChunkSize) * ChunksX + cell.X / ChunkSize];
		return (chunk, (cell.Y % ChunkSize) * ChunkSize + cell.X % ChunkSize);
	}

	private sealed class AuthoredChunk
	{
		public AuthoredChunk(int size)
		{
			var cells = size * size;
			Occlusion = new byte[cells];
			TopHeight = new float[cells];
			Array.Fill(TopHeight, float.NaN);
			Tag = new ushort[cells];
		}

		public byte[] Occlusion { get; }
		public float[] TopHeight { get; }
		public ushort[] Tag { get; }
		public uint Version { get; set; }
	}
}
