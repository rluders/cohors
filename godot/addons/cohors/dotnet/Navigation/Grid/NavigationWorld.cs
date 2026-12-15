using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

namespace RTSFramework.Navigation.Grid;

/// <summary>
/// NavigationWorld (C-08, M2-03): a deterministic, chunked 2D grid of navigation cells. The grid is
/// 2D in both modes; in 3D the plane is (x, z) and height is a per-cell attribute. The model uses no
/// Godot types so the native port (M2-09) can share it.
///
/// Conventions (changing them breaks baked maps):
/// - world-to-cell floors: cell = floor((world - origin) / cellSize), so negative coordinates work;
/// - cost is a ushort multiplier in 1/100 units (100 = normal);
/// - elevation is a float height above the plane in world units;
/// - each chunk has a revision that changes only when one of its cells changes; Revision counts all
///   changes in the world.
/// </summary>
public sealed class NavigationWorld
{
	public const string Magic = "CNWG";
	public const ushort FormatVersion = 1;

	/// <summary>Bytes before the first chunk: magic, version, sizes, layout, and revision.</summary>
	private const int HeaderBytes = 4 + 2 + 4 * 3 + 4 * 3 + 8;

	private readonly Chunk[] _chunks;

	public NavigationWorld(int widthCells, int heightCells, float cellSize, int chunkSize, float originX = 0f, float originY = 0f)
	{
		if (widthCells < 1 || heightCells < 1)
		{
			throw new ArgumentOutOfRangeException(nameof(widthCells), "the grid needs at least one cell on each axis");
		}
		if (!(cellSize > 0f) || float.IsInfinity(cellSize))
		{
			throw new ArgumentOutOfRangeException(nameof(cellSize), "cell size must be a finite number greater than 0");
		}
		if (chunkSize < 1)
		{
			throw new ArgumentOutOfRangeException(nameof(chunkSize), "chunk size must be at least 1 cell");
		}
		WidthCells = widthCells;
		HeightCells = heightCells;
		CellSize = cellSize;
		ChunkSize = chunkSize;
		OriginX = originX;
		OriginY = originY;
		ChunksX = (widthCells + chunkSize - 1) / chunkSize;
		ChunksY = (heightCells + chunkSize - 1) / chunkSize;
		_chunks = new Chunk[ChunksX * ChunksY];
		for (var i = 0; i < _chunks.Length; i++)
		{
			_chunks[i] = new Chunk(chunkSize);
		}
	}

	public int WidthCells { get; }
	public int HeightCells { get; }
	public float CellSize { get; }
	public int ChunkSize { get; }
	public float OriginX { get; }
	public float OriginY { get; }
	public int ChunksX { get; }
	public int ChunksY { get; }

	/// <summary>Total number of cell changes since creation (or as loaded).</summary>
	public ulong Revision { get; private set; }

	// --- Coordinates ---------------------------------------------------------------------------

	public CellCoord WorldToCell(float x, float y) =>
		new((int)MathF.Floor((x - OriginX) / CellSize), (int)MathF.Floor((y - OriginY) / CellSize));

	/// <summary>The world position of the cell's centre on the grid plane.</summary>
	public (float X, float Y) CellToWorld(CellCoord cell) =>
		(OriginX + (cell.X + 0.5f) * CellSize, OriginY + (cell.Y + 0.5f) * CellSize);

	public bool InBounds(CellCoord cell) => cell.X >= 0 && cell.Y >= 0 && cell.X < WidthCells && cell.Y < HeightCells;

	public ChunkCoord ChunkOf(CellCoord cell) => new(FloorDiv(cell.X, ChunkSize), FloorDiv(cell.Y, ChunkSize));

	public bool ChunkInBounds(ChunkCoord chunk) => chunk.X >= 0 && chunk.Y >= 0 && chunk.X < ChunksX && chunk.Y < ChunksY;

	/// <summary>The revision of a chunk; 0 for a chunk outside the grid.</summary>
	public uint ChunkRevision(ChunkCoord chunk) => ChunkInBounds(chunk) ? _chunks[chunk.Y * ChunksX + chunk.X].Revision : 0u;

	// --- Cells ---------------------------------------------------------------------------------

	/// <summary>The cell's data, or <see cref="GridCell.OutOfBounds"/> outside the grid (no exception).</summary>
	public GridCell GetCell(CellCoord cell)
	{
		if (!InBounds(cell))
		{
			return GridCell.OutOfBounds;
		}
		var (chunk, index) = Locate(cell);
		return new GridCell(chunk.Cost[index], chunk.Elevation[index], chunk.Blocked[index] != 0);
	}

	public bool IsWalkable(CellCoord cell) => !GetCell(cell).Blocked;

	/// <summary>Sets every field of a cell. False outside the grid; no revision change when unchanged.</summary>
	public bool SetCell(CellCoord cell, GridCell value)
	{
		if (!InBounds(cell))
		{
			return false;
		}
		var (chunk, index) = Locate(cell);
		var blocked = value.Blocked ? (byte)1 : (byte)0;
		if (chunk.Cost[index] == value.Cost && chunk.Elevation[index].Equals(value.Elevation) && chunk.Blocked[index] == blocked)
		{
			return true;
		}
		chunk.Cost[index] = value.Cost;
		chunk.Elevation[index] = value.Elevation;
		chunk.Blocked[index] = blocked;
		chunk.Revision++;
		Revision++;
		return true;
	}

	/// <summary>
	/// Writes a cell without touching any revision, for callers that batch edits and then call
	/// <see cref="TouchChunk"/> once per chunk (M2-05). True when the stored value changed.
	/// </summary>
	public bool SetCellUntracked(CellCoord cell, GridCell value)
	{
		if (!InBounds(cell))
		{
			return false;
		}
		var (chunk, index) = Locate(cell);
		var blocked = value.Blocked ? (byte)1 : (byte)0;
		if (chunk.Cost[index] == value.Cost && chunk.Elevation[index].Equals(value.Elevation) && chunk.Blocked[index] == blocked)
		{
			return false;
		}
		chunk.Cost[index] = value.Cost;
		chunk.Elevation[index] = value.Elevation;
		chunk.Blocked[index] = blocked;
		return true;
	}

	/// <summary>Bumps one chunk's revision, and the world revision, by one. Ignored outside the grid.</summary>
	public void TouchChunk(ChunkCoord chunk)
	{
		if (!ChunkInBounds(chunk))
		{
			return;
		}
		_chunks[chunk.Y * ChunksX + chunk.X].Revision++;
		Revision++;
	}

	public bool SetCost(CellCoord cell, ushort cost) => InBounds(cell) && SetCell(cell, GetCell(cell) with { Cost = cost });

	public bool SetElevation(CellCoord cell, float elevation) => InBounds(cell) && SetCell(cell, GetCell(cell) with { Elevation = elevation });

	public bool SetBlocked(CellCoord cell, bool blocked) => InBounds(cell) && SetCell(cell, GetCell(cell) with { Blocked = blocked });

	/// <summary>
	/// In-bounds neighbours in a fixed order (E, W, S, N, then SE, SW, NE, NW): orthogonal always,
	/// diagonal per <paramref name="policy"/>. NoCornerCutting needs both adjacent orthogonals walkable.
	/// Blocked neighbours are included; callers filter by <see cref="IsWalkable"/>.
	/// </summary>
	public IEnumerable<CellCoord> Neighbors(CellCoord cell, DiagonalPolicy policy = DiagonalPolicy.NoCornerCutting)
	{
		foreach (var (dx, dy) in Orthogonal)
		{
			var next = new CellCoord(cell.X + dx, cell.Y + dy);
			if (InBounds(next))
			{
				yield return next;
			}
		}
		if (policy == DiagonalPolicy.Never)
		{
			yield break;
		}
		foreach (var (dx, dy) in Diagonal)
		{
			var next = new CellCoord(cell.X + dx, cell.Y + dy);
			if (!InBounds(next))
			{
				continue;
			}
			if (policy == DiagonalPolicy.NoCornerCutting
				&& (!IsWalkable(new CellCoord(cell.X + dx, cell.Y)) || !IsWalkable(new CellCoord(cell.X, cell.Y + dy))))
			{
				continue;
			}
			yield return next;
		}
	}

	/// <summary>
	/// Builds a world from row-major cell arrays (index = y * widthCells + x), as a bake does. All
	/// revisions start at 0, so the same input always serializes and hashes the same.
	/// </summary>
	public static NavigationWorld FromCells(int widthCells, int heightCells, float cellSize, int chunkSize, float originX, float originY,
		ReadOnlySpan<ushort> cost, ReadOnlySpan<float> elevation, ReadOnlySpan<byte> blocked)
	{
		var world = new NavigationWorld(widthCells, heightCells, cellSize, chunkSize, originX, originY);
		var cells = widthCells * heightCells;
		if (cost.Length != cells || elevation.Length != cells || blocked.Length != cells)
		{
			throw new ArgumentException($"cell arrays must hold {cells} entries (cost {cost.Length}, elevation {elevation.Length}, blocked {blocked.Length})");
		}
		for (var y = 0; y < heightCells; y++)
		{
			for (var x = 0; x < widthCells; x++)
			{
				var i = y * widthCells + x;
				var (chunk, index) = world.Locate(new CellCoord(x, y));
				chunk.Cost[index] = cost[i];
				chunk.Elevation[index] = elevation[i];
				chunk.Blocked[index] = blocked[i] != 0 ? (byte)1 : (byte)0;
			}
		}
		return world;
	}

	// --- Serialization -------------------------------------------------------------------------

	/// <summary>
	/// Little-endian binary: magic "CNWG", u16 version, i32 width, i32 height, i32 chunk size,
	/// f32 cell size, f32 origin x, f32 origin y, u64 world revision, then per chunk (row-major):
	/// u32 revision, u16[] cost, f32[] elevation, u8[] blocked (chunkSize² each).
	/// </summary>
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
			writer.Write(CellSize);
			writer.Write(OriginX);
			writer.Write(OriginY);
			writer.Write(Revision);
			foreach (var chunk in _chunks)
			{
				writer.Write(chunk.Revision);
				foreach (var cost in chunk.Cost)
				{
					writer.Write(cost);
				}
				foreach (var elevation in chunk.Elevation)
				{
					writer.Write(elevation);
				}
				writer.Write(chunk.Blocked);
			}
		}
		return stream.ToArray();
	}

	public static NavigationWorld Deserialize(byte[] data)
	{
		ArgumentNullException.ThrowIfNull(data);
		try
		{
			using var reader = new BinaryReader(new MemoryStream(data), Encoding.ASCII);
			var magic = Encoding.ASCII.GetString(reader.ReadBytes(4));
			if (magic != Magic)
			{
				throw new NavigationWorldFormatException($"not a navigation grid: expected magic '{Magic}', found '{magic}'");
			}
			var version = reader.ReadUInt16();
			if (version != FormatVersion)
			{
				throw new NavigationWorldFormatException($"unsupported navigation grid version {version}; this build reads version {FormatVersion}");
			}
			var width = reader.ReadInt32();
			var height = reader.ReadInt32();
			var chunkSize = reader.ReadInt32();
			var cellSize = reader.ReadSingle();
			var originX = reader.ReadSingle();
			var originY = reader.ReadSingle();
			if (width < 1 || height < 1 || chunkSize < 1)
			{
				throw new NavigationWorldFormatException($"navigation grid header is invalid: {width}x{height} cells, chunk size {chunkSize}");
			}
			var chunks = (long)((width + chunkSize - 1) / chunkSize) * ((height + chunkSize - 1) / chunkSize);
			var expected = HeaderBytes + chunks * (4 + (long)chunkSize * chunkSize * 7);
			if (expected != data.Length)
			{
				throw new NavigationWorldFormatException($"navigation grid data is {data.Length} bytes; its header describes {expected}");
			}
			var world = new NavigationWorld(width, height, cellSize, chunkSize, originX, originY)
			{
				Revision = reader.ReadUInt64(),
			};
			world.ReadChunks(reader);
			return world;
		}
		catch (EndOfStreamException)
		{
			throw new NavigationWorldFormatException("navigation grid data is truncated");
		}
		catch (ArgumentOutOfRangeException error)
		{
			throw new NavigationWorldFormatException($"navigation grid header is invalid: {error.Message}");
		}
	}

	/// <summary>A deterministic 64-bit FNV-1a hash of the serialized form; equal grids hash equally.</summary>
	public ulong ContentHash()
	{
		const ulong offset = 14695981039346656037UL;
		const ulong prime = 1099511628211UL;
		var hash = offset;
		foreach (var b in Serialize())
		{
			hash = (hash ^ b) * prime;
		}
		return hash;
	}

	// --- Internals -----------------------------------------------------------------------------

	private static readonly (int, int)[] Orthogonal = { (1, 0), (-1, 0), (0, 1), (0, -1) };
	private static readonly (int, int)[] Diagonal = { (1, 1), (-1, 1), (1, -1), (-1, -1) };

	private void ReadChunks(BinaryReader reader)
	{
		var cells = ChunkSize * ChunkSize;
		foreach (var chunk in _chunks)
		{
			chunk.Revision = reader.ReadUInt32();
			for (var i = 0; i < cells; i++)
			{
				chunk.Cost[i] = reader.ReadUInt16();
			}
			for (var i = 0; i < cells; i++)
			{
				chunk.Elevation[i] = reader.ReadSingle();
			}
			var blocked = reader.ReadBytes(cells);
			if (blocked.Length != cells)
			{
				throw new EndOfStreamException();
			}
			blocked.CopyTo(chunk.Blocked, 0);
		}
		if (reader.BaseStream.Position != reader.BaseStream.Length)
		{
			throw new NavigationWorldFormatException("navigation grid data has trailing bytes");
		}
	}

	private (Chunk Chunk, int Index) Locate(CellCoord cell)
	{
		var chunk = _chunks[(cell.Y / ChunkSize) * ChunksX + cell.X / ChunkSize];
		return (chunk, (cell.Y % ChunkSize) * ChunkSize + cell.X % ChunkSize);
	}

	private static int FloorDiv(int value, int divisor) => (int)Math.Floor((double)value / divisor);

	private sealed class Chunk
	{
		public Chunk(int size)
		{
			var cells = size * size;
			Cost = new ushort[cells];
			Array.Fill(Cost, GridCell.NormalCost);
			Elevation = new float[cells];
			Blocked = new byte[cells];
		}

		public ushort[] Cost { get; }
		public float[] Elevation { get; }
		public byte[] Blocked { get; }
		public uint Revision { get; set; }
	}
}
