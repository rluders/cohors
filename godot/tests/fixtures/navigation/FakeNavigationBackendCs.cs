using Godot;
using RTSFramework.Navigation;
using GArray = Godot.Collections.Array;

namespace RTSFramework.Tests.Fixtures;

/// <summary>
/// C# fake for the C-07 conformance suite (M2-01): the same straight-line, blocked-rectangle rules as
/// tests/fixtures/navigation/fake_navigation_backend.gd, on the C# NavigationBackend base.
/// </summary>
[GlobalClass]
public partial class FakeNavigationBackendCs : NavigationBackend
{
	private readonly System.Collections.Generic.List<Rect2> _blocked = new();
	private int _revision;

	public void block(Rect2 area)
	{
		_blocked.Add(area);
		_revision++;
	}

	public override Variant get_revision() => _revision;

	protected override GArray FindPathCore(Variant from, Variant to)
	{
		var start = Plane(from);
		var goal = Plane(to);
		var cell = (float)Profile!.Get("cell_size");
		var steps = System.Math.Max(1, (int)Mathf.Ceil(start.DistanceTo(goal) / cell));
		var path = new GArray();
		for (var i = 1; i <= steps; i++)
		{
			var point = start.Lerp(goal, (float)i / steps);
			foreach (var area in _blocked)
			{
				if (area.HasPoint(point))
				{
					return new GArray();
				}
			}
			path.Add(to.VariantType == Variant.Type.Vector3 ? Variant.From(new Vector3(point.X, to.AsVector3().Y, point.Y)) : Variant.From(point));
		}
		return path;
	}

	private static Vector2 Plane(Variant position) =>
		position.VariantType == Variant.Type.Vector3
			? new Vector2(position.AsVector3().X, position.AsVector3().Z)
			: position.AsVector2();
}
