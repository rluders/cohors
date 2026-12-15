using System;

namespace RTSFramework.Navigation.Grid;

/// <summary>A cell coordinate in a <see cref="NavigationWorld"/>; (0, 0) is the cell at the origin.</summary>
public readonly record struct CellCoord(int X, int Y)
{
	public override string ToString() => $"({X}, {Y})";
}

/// <summary>A chunk coordinate: the cell coordinate divided (floored) by the chunk size.</summary>
public readonly record struct ChunkCoord(int X, int Y)
{
	public override string ToString() => $"chunk ({X}, {Y})";
}

/// <summary>
/// One cell's navigation data. Cost is a traversal multiplier in 1/100 units (100 = normal); elevation
/// is a float height above the grid plane in world units (metres in 3D, 0 in 2D); blocked cells are
/// never walkable.
/// </summary>
public readonly record struct GridCell(ushort Cost, float Elevation, bool Blocked)
{
	/// <summary>The cost of a normal cell (multiplier 1.0).</summary>
	public const ushort NormalCost = 100;

	public static readonly GridCell Default = new(NormalCost, 0f, false);

	/// <summary>What reads outside the grid return: blocked, maximum cost, height 0.</summary>
	public static readonly GridCell OutOfBounds = new(ushort.MaxValue, 0f, true);
}

/// <summary>Neighbour rule; values match NavigationProfile.DiagonalPolicy.</summary>
public enum DiagonalPolicy
{
	Never = 0,
	NoCornerCutting = 1,
	Always = 2,
}

/// <summary>Raised when serialized grid data is malformed or of an unsupported version.</summary>
public sealed class NavigationWorldFormatException : Exception
{
	public NavigationWorldFormatException(string message) : base(message) { }
}
