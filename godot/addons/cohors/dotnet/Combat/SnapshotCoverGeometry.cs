namespace Cohors.Combat;

using System;
using Cohors.Environment;
using Cohors.Movement;
using Cohors.Navigation.Grid;

/// <summary>
/// <see cref="ICoverGeometry"/> over one committed <see cref="EnvironmentGeometrySnapshot"/> (M8-10).
/// The snapshot is immutable, so a query batch through this adapter sees exactly one generation:
/// <see cref="Revision"/> is that generation. A moving blocker or a retagged cell is a new commit on the
/// publisher; build a new adapter from the new <c>Current</c> snapshot to see it. No occluder or tag
/// is stored here, and navigation cost is never read.
/// </summary>
public sealed class SnapshotCoverGeometry : ICoverGeometry
{
	private readonly EnvironmentGeometrySnapshot _snapshot;

	public SnapshotCoverGeometry(EnvironmentGeometrySnapshot snapshot)
	{
		_snapshot = snapshot ?? throw new ArgumentNullException(nameof(snapshot));
		CellSize = snapshot.CellToWorld(new CellCoord(1, 0)).X - snapshot.CellToWorld(new CellCoord(0, 0)).X;
	}

	public ulong Revision => _snapshot.Generation;
	public float CellSize { get; }

	public (int X, int Y) WorldToCell(Vec2 ground)
	{
		var c = _snapshot.WorldToCell(ground.X, ground.Y);
		return (c.X, c.Y);
	}

	public EnvironmentCell GetCell(int x, int y) => _snapshot.GetCell(new CellCoord(x, y));
}
