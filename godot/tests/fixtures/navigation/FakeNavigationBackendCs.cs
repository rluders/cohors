using System.Collections.Generic;
using Godot;
using Cohors.Navigation;

namespace Cohors.Tests.Fixtures;

/// <summary>
/// C# fake for the C-07 conformance suite (M2-01): the same straight-line, blocked-rectangle rules as
/// tests/fixtures/navigation/fake_navigation_backend.gd, on the C# NavigationBackend base.
/// </summary>
[GlobalClass]
public partial class FakeNavigationBackendCs : NavigationBackend
{
	private readonly List<Rect2> _blocked = new();
	private int _revision;

	public void block(Rect2 area)
	{
		_blocked.Add(area);
		_revision++;
	}

	public override Variant get_revision() => _revision;

	protected override bool IsWalkablePoint(Vector2 point, float height)
	{
		foreach (var area in _blocked)
		{
			if (area.HasPoint(point))
			{
				return false;
			}
		}
		return true;
	}

	protected override Vector3[] FindPath3D(Vector3 from, Vector3 to)
	{
		var plane = Line(new Vector2(from.X, from.Z), new Vector2(to.X, to.Z));
		var path = new Vector3[plane.Count];
		for (var i = 0; i < plane.Count; i++)
		{
			path[i] = new Vector3(plane[i].X, i == 0 ? from.Y : to.Y, plane[i].Y);
		}
		return path;
	}

	protected override Vector2[] FindPath2D(Vector2 from, Vector2 to) => Line(from, to).ToArray();

	private List<Vector2> Line(Vector2 start, Vector2 goal)
	{
		var cell = (float)Profile!.Get("cell_size");
		var steps = System.Math.Max(1, (int)Mathf.Ceil(start.DistanceTo(goal) / cell));
		var points = new List<Vector2> { start };
		for (var i = 1; i <= steps; i++)
		{
			var point = start.Lerp(goal, (float)i / steps);
			foreach (var area in _blocked)
			{
				if (area.HasPoint(point))
				{
					return new List<Vector2>();
				}
			}
			points.Add(point);
		}
		return points;
	}
}
