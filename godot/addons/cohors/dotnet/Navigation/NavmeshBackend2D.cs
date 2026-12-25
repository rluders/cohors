#pragma warning disable IDE1006

using Godot;

namespace Cohors.Navigation;

/// <summary>2D backend over a NavigationServer2D map.</summary>
[GlobalClass]
[Icon("res://addons/cohors/icons/navmesh_backend.svg")]
public partial class NavmeshBackend2D : NavigationBackend
{
	/// <summary>Navigation layers the path may use.</summary>
	[Export] public uint NavigationLayers { get; set; } = NavmeshBackend.AllLayers;

	protected override int? FixedDimension => 2;

	public override bool prepare(Resource profile, Rid map) => map.IsValid && base.prepare(profile, map);

	public override Variant get_revision() =>
		Map.IsValid ? $"{Map.Id}:{NavigationServer2D.MapGetIterationId(Map)}" : "unbound";

	private readonly NavmeshWalkabilityCache _walkable = new();
	private System.Func<Vector2, float, Vector2>? _closest;

	/// <summary>Walkable when the map's closest point lies on the point (within
	/// <see cref="NavmeshBackend.WalkableEpsilon"/> on the plane), answered through a per-iteration
	/// cache (<see cref="NavmeshWalkabilityCache"/>); an unsynchronized map accepts everything.</summary>
	protected override bool IsWalkablePoint(Vector2 point, float height)
	{
		var iteration = Map.IsValid ? NavigationServer2D.MapGetIterationId(Map) : 0UL;
		if (iteration == 0)
		{
			return true;
		}
		return _walkable.IsWalkable(point, height, iteration, Profile!,
			_closest ??= ClosestPoint);
	}

	/// <summary>The map's closest point to <paramref name="point"/>, on the plane.</summary>
	private Vector2 ClosestPoint(Vector2 point, float height)
	{
		var c = NavigationServer2D.MapGetClosestPoint(Map, point);
		return c;
	}

	protected override Vector2[] FindPath2D(Vector2 from, Vector2 to)
	{
		if (NavigationServer2D.MapGetIterationId(Map) == 0)
		{
			return System.Array.Empty<Vector2>();
		}
		var path = NavigationServer2D.MapGetPath(Map, from, to, true, NavigationLayers);
		if (path.Length == 0 || path[^1].DistanceTo(to) > NavmeshBackend.Tolerance(Profile!))
		{
			return System.Array.Empty<Vector2>();
		}
		return path;
	}
}
