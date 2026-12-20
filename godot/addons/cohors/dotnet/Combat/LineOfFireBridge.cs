namespace RTSFramework.Combat;

using Godot;
using RTSFramework.Core;
using RTSFramework.Movement;

/// <summary>
/// GDScript-facing handle on the direct-fire query (M8-08). Occluder edits are staged and published by
/// <see cref="Commit"/> at the tick boundary; <see cref="QueryBatch"/> answers a whole array of segments
/// in one call, so GDScript never crosses the boundary per attacker. Points are <c>Vector3(x, height, z)</c>
/// in both dimensions: 3D passes its world position; 2D passes <c>Vector3(pos.x, plane_height, pos.y)</c>
/// with one constant plane height. Results are packed <see cref="LineOfFireOutcome"/> values
/// (0 clear, 1 blocked, 2 invalid input, 3 out of bounds, 4 unsupported geometry).
/// </summary>
[GlobalClass]
public partial class LineOfFireBridge : RefCounted
{
	private OcclusionBuilder _builder = new(1, 1, Vec2.Zero, 1f);
	private LineOfFireResult[] _results = new LineOfFireResult[0];

	/// <summary>(Re)creates an empty grid. Cells map by floor((p - origin) / cell_size) on the ground plane.</summary>
	public void Configure(int width, int height, Vector2 origin, float cellSize)
	{
		_builder = new OcclusionBuilder(width, height, new Vec2(origin.X, origin.Y), cellSize);
	}

	/// <summary>Stages an occluder with a known top height and no source entity.</summary>
	public void SetOccluder(int x, int y, float topHeight) => _builder.SetOccluder(x, y, topHeight);

	/// <summary>Stages an occluder that belongs to an entity (a packed EntityId), reported back as the blocker.</summary>
	public void SetEntityOccluder(int x, int y, float topHeight, long blocker) =>
		_builder.SetOccluder(x, y, topHeight, EntityId.FromGodot(blocker));

	public void ClearOccluder(int x, int y) => _builder.ClearOccluder(x, y);

	/// <summary>Publishes staged edits; returns the snapshot revision queries now see.</summary>
	public long Commit() => _builder.Commit().Revision;

	public long GetRevision() => _builder.Current.Revision;

	/// <summary>One outcome per start/end pair, in input order, against the last committed snapshot.</summary>
	public int[] QueryBatch(Vector3[] starts, Vector3[] ends)
	{
		int n = System.Math.Min(starts.Length, ends.Length);
		var queries = new LineOfFireQuery[n];
		for (int i = 0; i < n; i++)
		{
			queries[i] = new LineOfFireQuery(new Vec2(starts[i].X, starts[i].Z), starts[i].Y, new Vec2(ends[i].X, ends[i].Z), ends[i].Y);
		}
		if (_results.Length < n)
		{
			_results = new LineOfFireResult[n];
		}
		LineOfFire.QueryBatch(_builder.Current, queries, _results, LineOfFirePolicy.Default);
		var outcomes = new int[n];
		for (int i = 0; i < n; i++)
		{
			outcomes[i] = (int)_results[i].Outcome;
		}
		return outcomes;
	}
}
