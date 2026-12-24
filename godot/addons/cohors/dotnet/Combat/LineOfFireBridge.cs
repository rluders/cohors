namespace Cohors.Combat;

using Godot;
using Cohors.Environment;
using Cohors.Navigation.Grid;

/// <summary>
/// GDScript-facing handle on the direct-fire query (M8-08). It owns a small <see cref="NavigationWorld"/> and an
/// <see cref="EnvironmentGeometryPublisher"/> (M8-10) for demos and scripts: occluder edits are staged and
/// published by <see cref="commit"/> at the tick boundary; <see cref="query_batch"/> answers a whole array of
/// segments in one call, so GDScript never crosses the boundary per attacker. Points are
/// <c>Vector3(x, height, z)</c> in both dimensions: 3D passes its world position; 2D passes
/// <c>Vector3(pos.x, plane_height, pos.y)</c> with one constant plane height. Results are packed
/// <see cref="LineOfFireOutcome"/> values (0 clear, 1 blocked, 2 invalid input, 3 out of bounds,
/// 4 unsupported geometry). A game that already publishes a snapshot uses <see cref="LineOfFire"/> directly.
/// </summary>
[GlobalClass]
public partial class LineOfFireBridge : RefCounted
{
	private const int ChunkSize = 16;

	private EnvironmentGeometryPublisher _publisher = new(new NavigationWorld(1, 1, 1f, ChunkSize));
	private LineOfFireResult[] _results = new LineOfFireResult[0];

	/// <summary>(Re)creates an empty grid. Cells map by floor((p - origin) / cell_size) on the ground plane.</summary>
	public void configure(int width, int height, Vector2 origin, float cellSize)
	{
		_publisher = new EnvironmentGeometryPublisher(new NavigationWorld(width, height, cellSize, ChunkSize, origin.X, origin.Y));
	}

	/// <summary>Stages an occluder with a known top height.</summary>
	public void set_occluder(int x, int y, float topHeight) =>
		_publisher.StageOcclusion(new CellCoord(x, y), OcclusionState.Occluder, topHeight);

	public void clear_occluder(int x, int y) =>
		_publisher.StageOcclusion(new CellCoord(x, y), OcclusionState.Open);

	/// <summary>Publishes staged edits; returns the generation queries now see.</summary>
	public long commit() => (long)_publisher.Commit().Generation;

	public long get_revision() => (long)_publisher.Current.Generation;

	/// <summary>The last committed snapshot (what <see cref="query_batch"/> and an <see cref="AttackBridge"/> check read).</summary>
	internal EnvironmentGeometrySnapshot Snapshot => _publisher.Current;

	/// <summary>One outcome per start/end pair, in input order, against the last committed snapshot.</summary>
	public int[] query_batch(Vector3[] starts, Vector3[] ends)
	{
		int n = System.Math.Min(starts.Length, ends.Length);
		var queries = new LineOfFireQuery[n];
		for (int i = 0; i < n; i++)
		{
			queries[i] = new LineOfFireQuery(new Movement.Vec2(starts[i].X, starts[i].Z), starts[i].Y, new Movement.Vec2(ends[i].X, ends[i].Z), ends[i].Y);
		}
		if (_results.Length < n)
		{
			_results = new LineOfFireResult[n];
		}
		LineOfFire.QueryBatch(_publisher.Current, queries, _results, LineOfFirePolicy.Default);
		var outcomes = new int[n];
		for (int i = 0; i < n; i++)
		{
			outcomes[i] = (int)_results[i].Outcome;
		}
		return outcomes;
	}
}
