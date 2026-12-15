// The contract names are snake_case on purpose: GDScript calls C# methods by their declared names,
// and C# and GDScript backends must answer the same calls (C-07).
#pragma warning disable IDE1006

using System;
using Godot;
using GArray = Godot.Collections.Array;

namespace RTSFramework.Navigation;

/// <summary>
/// Base Node for C# navigation backends (C-07, M2-01). It implements the method-level contract
/// documented in <c>addons/cohors/features/navigation/navigation_backend_contract.gd</c>; GDScript
/// backends implement the same names. Paths are packed arrays in the dimension's native type
/// (<c>PackedVector3Array</c> / <c>PackedVector2Array</c>), from the start to the goal. The defaults
/// describe an empty map. Subclasses override <see cref="FindPath3D"/> and/or <see cref="FindPath2D"/>.
/// </summary>
[GlobalClass]
public partial class NavigationBackend : Node
{
	/// <summary>Distance below which a path point counts as "at" the query start.</summary>
	public const float SamePointEpsilon = 0.001f;

	/// <summary>The profile bound by <see cref="prepare"/>, or null.</summary>
	public Resource? Profile { get; private set; }

	/// <summary>The map bound by <see cref="prepare"/>; an invalid RID for grid backends.</summary>
	public Rid Map { get; private set; }

	public bool IsPrepared => Profile != null;

	/// <summary>The dimension this backend serves; null when it serves the profile's dimension.</summary>
	protected virtual int? FixedDimension => null;

	public virtual int get_dimension() => FixedDimension ?? (Profile != null ? (int)Profile.Get("dimension") : 3);

	/// <summary>
	/// Binds a NavigationProfile and a map; calling it again rebinds. False when the profile is null,
	/// invalid, or of another dimension than a fixed-dimension backend.
	/// </summary>
	public virtual bool prepare(Resource profile, Rid map)
	{
		var usable = profile != null && (bool)profile.Call("is_valid")
			&& (FixedDimension == null || (int)profile.Get("dimension") == FixedDimension);
		Profile = usable ? profile : null;
		Map = usable ? map : default;
		return usable;
	}

	/// <summary>The path from the start to the goal; empty when unprepared or unreachable.</summary>
	public Variant find_path(Variant from, Variant to)
	{
		var limit = IsPrepared ? Math.Max(0, (int)Profile!.Get("max_path_points")) : 0;
		if (get_dimension() == 2)
		{
			var path = IsPrepared && IsVector2(from) && IsVector2(to) ? FindPath2D(from.AsVector2(), to.AsVector2()) : Array.Empty<Vector2>();
			return path.Length > limit ? path[..limit] : path;
		}
		var path3 = IsPrepared && IsVector3(from) && IsVector3(to) ? FindPath3D(from.AsVector3(), to.AsVector3()) : Array.Empty<Vector3>();
		return path3.Length > limit ? path3[..limit] : path3;
	}

	/// <summary>Batch form: each query is a [from, to] pair; results keep the query order.</summary>
	public virtual GArray find_paths(GArray queries)
	{
		var results = new GArray();
		foreach (var query in queries)
		{
			var pair = query.VariantType == Variant.Type.Array ? query.AsGodotArray() : new GArray();
			results.Add(pair.Count == 2 ? find_path(pair[0], pair[1]) : find_path(default, default));
		}
		return results;
	}

	/// <summary>The first path point away from <paramref name="from"/>, or <paramref name="from"/>.</summary>
	public Variant next_path_position(Variant from, Variant to)
	{
		var path = find_path(from, to);
		if (path.VariantType == Variant.Type.PackedVector2Array)
		{
			foreach (var point in path.AsVector2Array())
			{
				if (point.DistanceTo(from.AsVector2()) > SamePointEpsilon)
				{
					return point;
				}
			}
			return from;
		}
		foreach (var point in path.AsVector3Array())
		{
			if (point.DistanceTo(from.AsVector3()) > SamePointEpsilon)
			{
				return point;
			}
		}
		return from;
	}

	public virtual bool is_reachable(Variant from, Variant to)
	{
		var path = find_path(from, to);
		return path.VariantType == Variant.Type.PackedVector2Array ? path.AsVector2Array().Length > 0 : path.AsVector3Array().Length > 0;
	}

	public virtual Variant get_revision() => 0;

	/// <summary>The uncapped 3D path for a prepared backend, start first; empty when unreachable.</summary>
	protected virtual Vector3[] FindPath3D(Vector3 from, Vector3 to) => Array.Empty<Vector3>();

	/// <summary>The uncapped 2D path for a prepared backend, start first; empty when unreachable.</summary>
	protected virtual Vector2[] FindPath2D(Vector2 from, Vector2 to) => Array.Empty<Vector2>();

	private static bool IsVector2(Variant value) => value.VariantType == Variant.Type.Vector2;

	private static bool IsVector3(Variant value) => value.VariantType == Variant.Type.Vector3;
}
