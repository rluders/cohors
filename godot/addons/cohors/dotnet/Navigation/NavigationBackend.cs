// The contract names are snake_case on purpose: GDScript calls C# methods by their declared names,
// and C# and GDScript backends must answer the same calls (C-07).
#pragma warning disable IDE1006

using Godot;
using GArray = Godot.Collections.Array;

namespace RTSFramework.Navigation;

/// <summary>
/// Base Node for C# navigation backends (C-07, M2-01). It implements the method-level contract
/// documented in <c>addons/cohors/features/navigation/navigation_backend_contract.gd</c>; GDScript
/// backends implement the same names. The defaults describe an empty map: no path, nothing reachable,
/// and revision 0. Subclasses override <see cref="FindPathCore"/> and the queries they support.
/// </summary>
[GlobalClass]
public partial class NavigationBackend : Node
{
	/// <summary>The profile bound by <see cref="prepare"/>, or null.</summary>
	public Resource? Profile { get; private set; }

	/// <summary>The map bound by <see cref="prepare"/>; an invalid RID for grid backends.</summary>
	public Rid Map { get; private set; }

	public bool IsPrepared => Profile != null;

	public virtual int get_dimension() => Profile != null ? (int)Profile.Get("dimension") : 3;

	/// <summary>Binds a NavigationProfile and a map. False when the profile is null or invalid.</summary>
	public virtual bool prepare(Resource profile, Rid map)
	{
		if (profile == null || !(bool)profile.Call("is_valid"))
		{
			Profile = null;
			return false;
		}
		Profile = profile;
		Map = map;
		return true;
	}

	/// <summary>Waypoints after <paramref name="from"/>; empty when unprepared or unreachable.</summary>
	public GArray find_path(Variant from, Variant to)
	{
		if (!IsPrepared)
		{
			return new GArray();
		}
		var path = FindPathCore(from, to) ?? new GArray();
		var limit = (int)Profile!.Get("max_path_points");
		while (path.Count > limit && limit > 0)
		{
			path.RemoveAt(path.Count - 1);
		}
		return path;
	}

	/// <summary>Batch form: each query is a [from, to] pair; results keep the query order.</summary>
	public virtual GArray find_paths(GArray queries)
	{
		var results = new GArray();
		foreach (var query in queries)
		{
			var pair = query.AsGodotArray();
			results.Add(pair.Count == 2 ? find_path(pair[0], pair[1]) : new GArray());
		}
		return results;
	}

	public Variant next_path_position(Variant from, Variant to)
	{
		var path = find_path(from, to);
		return path.Count > 0 ? path[0] : from;
	}

	public virtual bool is_reachable(Variant from, Variant to) => find_path(from, to).Count > 0;

	public virtual Variant get_revision() => 0;

	/// <summary>The unbounded path for a prepared backend; the base map is empty.</summary>
	protected virtual GArray FindPathCore(Variant from, Variant to) => new GArray();
}
