#pragma warning disable IDE1006

using Godot;

namespace RTSFramework.Navigation;

/// <summary>2D backend over a NavigationServer2D map.</summary>
[GlobalClass]
public partial class NavmeshBackend2D : NavigationBackend
{
	/// <summary>Navigation layers the path may use.</summary>
	[Export] public uint NavigationLayers { get; set; } = NavmeshBackend.AllLayers;

	protected override int? FixedDimension => 2;

	public override bool prepare(Resource profile, Rid map) => map.IsValid && base.prepare(profile, map);

	public override Variant get_revision() =>
		Map.IsValid ? $"{Map.Id}:{NavigationServer2D.MapGetIterationId(Map)}" : "unbound";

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
