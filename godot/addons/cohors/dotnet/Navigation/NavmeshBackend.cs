#pragma warning disable IDE1006

using Godot;

namespace Cohors.Navigation;

/// <summary>
/// Navigation backends over Godot's NavigationServer maps (C-07, M2-02). They query a bound map
/// directly, so no NavigationAgent node exists per unit. Paths match the agent path for the same map
/// (start and goal snapped onto the navmesh); a goal the map cannot reach (its path ends farther than
/// the tolerance from the goal) gives an empty path. The revision is "map id:iteration id", so a
/// rebind or a map change gives a new value.
/// </summary>
public static class NavmeshBackend
{
	/// <summary>Navigation layers queried; all layers by default.</summary>
	public const uint AllLayers = 0xFFFFFFFF;

	/// <summary>How far (on the ground plane) a point may be from the map's closest point and still
	/// count as walkable in clamp_moves.</summary>
	public const float WalkableEpsilon = 0.01f;

	/// <summary>How far the path end may be from the goal and still count as reaching it.</summary>
	public static float Tolerance(Resource profile) =>
		Mathf.Max((float)profile.Get("agent_radius"), (float)profile.Get("cell_size"));
}

/// <summary>
/// Walkability answers for a navmesh backend's clamp_moves (M3-02), cached per map iteration. A point
/// is quantized to a square of <see cref="Resolution"/> on the plane (and to agent-height bands in
/// 3D); the square's centre is queried once with the map's closest point, and the answer is reused
/// until the map's iteration id changes. The resolution is a quarter of min(cell_size, agent_radius),
/// well inside the agent-radius erosion of a baked navmesh, so a cached answer is never off by more
/// than that much at an edge.
/// </summary>
internal sealed class NavmeshWalkabilityCache
{
	private const int MaxEntries = 1 << 20;
	private readonly System.Collections.Generic.Dictionary<(int, int, int), bool> _answers = new();
	private ulong _iteration = ulong.MaxValue;

	public float Resolution { get; private set; } = 0.1f;

	private float _band = 2f;

	public bool IsWalkable(Vector2 point, float height, ulong iteration, Resource profile,
		System.Func<Vector2, float, Vector2> closest)
	{
		if (iteration != _iteration || _answers.Count >= MaxEntries)
		{
			_answers.Clear();
			_iteration = iteration;
			Resolution = Mathf.Max(0.01f, 0.25f * Mathf.Min((float)profile.Get("cell_size"), (float)profile.Get("agent_radius")));
			_band = Mathf.Max(0.1f, (float)profile.Get("agent_height"));
		}
		var key = ((int)Mathf.Floor(point.X / Resolution), (int)Mathf.Floor(point.Y / Resolution), (int)Mathf.Floor(height / _band));
		if (_answers.TryGetValue(key, out var walkable))
		{
			return walkable;
		}
		var centre = new Vector2((key.Item1 + 0.5f) * Resolution, (key.Item2 + 0.5f) * Resolution);
		walkable = closest(centre, height).DistanceTo(centre) <= NavmeshBackend.WalkableEpsilon;
		_answers[key] = walkable;
		return walkable;
	}
}
