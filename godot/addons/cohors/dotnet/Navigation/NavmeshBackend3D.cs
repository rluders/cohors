#pragma warning disable IDE1006

using Godot;

namespace RTSFramework.Navigation;

/// <summary>3D backend over a NavigationServer3D map.</summary>
[GlobalClass]
public partial class NavmeshBackend3D : NavigationBackend
{
	/// <summary>Navigation layers the path may use.</summary>
	[Export] public uint NavigationLayers { get; set; } = NavmeshBackend.AllLayers;

	protected override int? FixedDimension => 3;

	public override bool prepare(Resource profile, Rid map) => map.IsValid && base.prepare(profile, map);

	public override Variant get_revision() =>
		Map.IsValid ? $"{Map.Id}:{NavigationServer3D.MapGetIterationId(Map)}" : "unbound";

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
