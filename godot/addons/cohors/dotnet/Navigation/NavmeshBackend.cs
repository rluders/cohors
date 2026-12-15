#pragma warning disable IDE1006

using Godot;

namespace RTSFramework.Navigation;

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

	/// <summary>How far the path end may be from the goal and still count as reaching it.</summary>
	public static float Tolerance(Resource profile) =>
		Mathf.Max((float)profile.Get("agent_radius"), (float)profile.Get("cell_size"));
}
