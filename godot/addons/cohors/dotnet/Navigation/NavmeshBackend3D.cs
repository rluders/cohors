#pragma warning disable IDE1006

using Godot;

namespace Cohors.Navigation;

/// <summary>3D backend over a NavigationServer3D map.</summary>
[GlobalClass]
[Icon("res://addons/cohors/icons/navmesh_backend.svg")]
public partial class NavmeshBackend3D : NavigationBackend
{
	/// <summary>Navigation layers the path may use.</summary>
	[Export] public uint NavigationLayers { get; set; } = NavmeshBackend.AllLayers;

	protected override int? FixedDimension => 3;

	public override bool prepare(Resource profile, Rid map) => map.IsValid && base.prepare(profile, map);

	public override Variant get_revision() =>
		Map.IsValid ? $"{Map.Id}:{NavigationServer3D.MapGetIterationId(Map)}" : "unbound";

	private readonly NavmeshWalkabilityCache _walkable = new();
	private System.Func<Vector2, float, Vector2>? _closest;

	/// <summary>Walkable when the map's closest point lies on the point (within
	/// <see cref="NavmeshBackend.WalkableEpsilon"/> on the plane), answered through a per-iteration
	/// cache (<see cref="NavmeshWalkabilityCache"/>); an unsynchronized map accepts everything.</summary>
	protected override bool IsWalkablePoint(Vector2 point, float height)
	{
		var iteration = Map.IsValid ? NavigationServer3D.MapGetIterationId(Map) : 0UL;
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
		var c = NavigationServer3D.MapGetClosestPoint(Map, new Vector3(point.X, height, point.Y));
		return new Vector2(c.X, c.Z);
	}

	protected override Vector3[] FindPath3D(Vector3 from, Vector3 to)
	{
		if (NavigationServer3D.MapGetIterationId(Map) == 0)
		{
			return System.Array.Empty<Vector3>();
		}
		var path = NavigationServer3D.MapGetPath(Map, from, to, true, NavigationLayers);
		if (path.Length == 0 || path[^1].DistanceTo(to) > NavmeshBackend.Tolerance(Profile!))
		{
			return System.Array.Empty<Vector3>();
		}
		return path;
	}
}
