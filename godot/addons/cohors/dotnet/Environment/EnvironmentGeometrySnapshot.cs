using System;
using Cohors.Navigation.Grid;

namespace Cohors.Environment;

/// <summary>
/// An immutable, committed view of the environment geometry (M8-10). Holding a reference is the whole
/// pinning protocol: a batch that reads through one snapshot sees exactly one generation, however many
/// commits happen meanwhile. Snapshots share unchanged chunks with their predecessor.
///
/// Layout (dimensions, origin, cell size, chunking) is not stored here; it is read from the source
/// <see cref="NavigationWorld"/>, whose layout is immutable. This type never reads that world's cell
/// data after construction and never mutates it.
///
/// Coordinates follow C-08: the grid plane is (x, y) in 2D and (x, z) in 3D, with 3D Y as height;
/// cell = floor((plane - origin) / cellSize), so negative coordinates work and a point exactly on a
/// cell boundary belongs to the cell on its positive side. Reads outside the grid return
/// <see cref="EnvironmentCell.OutOfBounds"/>; they never throw.
/// </summary>
public sealed class EnvironmentGeometrySnapshot
{
	private readonly NavigationWorld _layout;
	private readonly EnvironmentChunk[] _chunks;

	internal EnvironmentGeometrySnapshot(NavigationWorld layout, EnvironmentChunk[] chunks, ulong generation, ulong sourceRevision)
	{
		_layout = layout;
		_chunks = chunks;
		Generation = generation;
		SourceRevision = sourceRevision;
	}

	/// <summary>
	/// A local token that changes on every commit that changed anything. Compare for equality only; it
	/// is unrelated to NavigationBackend or NavigationWorld revisions.
	/// </summary>
	public ulong Generation { get; }

	/// <summary>The source NavigationWorld revision this snapshot was built from.</summary>
	public ulong SourceRevision { get; }

	public int WidthCells => _layout.WidthCells;
	public int HeightCells => _layout.HeightCells;
	public int ChunkSize => _layout.ChunkSize;
	public int ChunksX => _layout.ChunksX;
	public int ChunksY => _layout.ChunksY;

	internal EnvironmentChunk ChunkAt(int slot) => _chunks[slot];

	/// <summary>The source chunk revision this chunk was built from; 0 outside the grid.</summary>
	public uint ChunkSourceRevision(ChunkCoord chunk) => _layout.ChunkInBounds(chunk) ? _chunks[chunk.Y * ChunksX + chunk.X].SourceRevision : 0u;

	public bool InBounds(CellCoord cell) => _layout.InBounds(cell);

	/// <summary>The cell containing a point on the grid plane.</summary>
	public CellCoord WorldToCell(float planeX, float planeY) => _layout.WorldToCell(planeX, planeY);

	/// <summary>2D mapping: world (x, y) → cell.</summary>
	public CellCoord WorldToCellXY(float x, float y) => _layout.WorldToCell(x, y);

	/// <summary>3D mapping: world (x, z) → cell; Y is height and plays no part.</summary>
	public CellCoord WorldToCellXZ(float x, float z) => _layout.WorldToCell(x, z);

	/// <summary>The world position of a cell's centre on the grid plane.</summary>
	public (float X, float Y) CellToWorld(CellCoord cell) => _layout.CellToWorld(cell);

	public EnvironmentCell GetCell(CellCoord cell)
	{
		if (!_layout.InBounds(cell))
		{
			return EnvironmentCell.OutOfBounds;
		}
		var size = ChunkSize;
		var chunk = _chunks[(cell.Y / size) * ChunksX + cell.X / size];
		var i = (cell.Y % size) * size + cell.X % size;
		return new EnvironmentCell(true, (OcclusionState)chunk.Occlusion[i], (OcclusionSource)chunk.Source[i],
			chunk.TopHeight[i], chunk.Tag[i], chunk.Elevation[i]);
	}

	public EnvironmentCell GetCellAtPlane(float planeX, float planeY) => GetCell(_layout.WorldToCell(planeX, planeY));

	/// <summary>
	/// Reads many cells in input order, one result per input, out of range included. The output span
	/// must be at least as long as the input.
	/// </summary>
	public void ReadCells(ReadOnlySpan<CellCoord> cells, Span<EnvironmentCell> results)
	{
		if (results.Length < cells.Length)
		{
			throw new ArgumentException($"results holds {results.Length} entries; {cells.Length} are needed", nameof(results));
		}
		for (var i = 0; i < cells.Length; i++)
		{
			results[i] = GetCell(cells[i]);
		}
	}

	/// <summary>
	/// Reads the cell under each grid-plane point ((x, y) in 2D, (x, z) in 3D) in input order.
	/// <paramref name="planeX"/> and <paramref name="planeY"/> must have the same length.
	/// </summary>
	public void ReadPlanePoints(ReadOnlySpan<float> planeX, ReadOnlySpan<float> planeY, Span<EnvironmentCell> results)
	{
		if (planeX.Length != planeY.Length)
		{
			throw new ArgumentException($"coordinate arrays differ in length ({planeX.Length} vs {planeY.Length})", nameof(planeY));
		}
		if (results.Length < planeX.Length)
		{
			throw new ArgumentException($"results holds {results.Length} entries; {planeX.Length} are needed", nameof(results));
		}
		for (var i = 0; i < planeX.Length; i++)
		{
			results[i] = GetCell(_layout.WorldToCell(planeX[i], planeY[i]));
		}
	}

	/// <summary>
	/// Reads the cells x in [origin.X, origin.X + width), y in [origin.Y, origin.Y + height) row-major
	/// (index = row * width + column); cells outside the grid come back as out of bounds.
	/// </summary>
	public void ReadRect(CellCoord origin, int width, int height, Span<EnvironmentCell> results)
	{
		if (width < 0 || height < 0)
		{
			throw new ArgumentOutOfRangeException(nameof(width), "rectangle size cannot be negative");
		}
		if (results.Length < (long)width * height)
		{
			throw new ArgumentException($"results holds {results.Length} entries; {(long)width * height} are needed", nameof(results));
		}
		for (var row = 0; row < height; row++)
		{
			for (var column = 0; column < width; column++)
			{
				results[row * width + column] = GetCell(new CellCoord(origin.X + column, origin.Y + row));
			}
		}
	}
}

/// <summary>Immutable once published; shared between snapshot generations while unchanged.</summary>
internal sealed class EnvironmentChunk
{
	public EnvironmentChunk(byte[] occlusion, byte[] source, float[] topHeight, ushort[] tag, float[] elevation,
		uint sourceRevision, uint authoredVersion)
	{
		Occlusion = occlusion;
		Source = source;
		TopHeight = topHeight;
		Tag = tag;
		Elevation = elevation;
		SourceRevision = sourceRevision;
		AuthoredVersion = authoredVersion;
	}

	public byte[] Occlusion { get; }
	public byte[] Source { get; }
	public float[] TopHeight { get; }
	public ushort[] Tag { get; }
	public float[] Elevation { get; }
	public uint SourceRevision { get; }
	public uint AuthoredVersion { get; }
}
