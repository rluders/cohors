// The contract names are snake_case on purpose: GDScript calls C# methods by their declared names,
// and C# and GDScript backends must answer the same calls (C-07).
#pragma warning disable IDE1006

using System;
using Godot;
using GArray = Godot.Collections.Array;

namespace Cohors.Navigation;

/// <summary>
/// Base Node for C# navigation backends (C-07, M2-01). It implements the method-level contract
/// documented in <c>addons/cohors/features/navigation/navigation_backend_contract.gd</c>; GDScript
/// backends implement the same names. Paths are packed arrays in the dimension's native type
/// (<c>PackedVector3Array</c> / <c>PackedVector2Array</c>), from the start to the goal. The defaults
/// describe an empty map. Subclasses override <see cref="FindPath3D"/> and/or <see cref="FindPath2D"/>.
/// </summary>
[GlobalClass]
[Icon("res://addons/cohors/icons/navigation_backend.svg")]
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

	/// <summary>
	/// Batch walkability clamp (C-07, M3-02): for each pair, where a step from <c>froms[i]</c> toward
	/// <c>tos[i]</c> may end without leaving walkable ground. That is <c>tos[i]</c> when the straight
	/// step stays walkable. Otherwise it slides along x only, then along y only (z in 3D). It keeps
	/// <c>froms[i]</c> when no slide is walkable. A start that is already off walkable ground is not held: the step is returned as
	/// given, so a unit can leave a cell that was blocked under it. The step is sampled every half
	/// <c>cell_size</c>. Arrays are the dimension's packed type (3D results keep the y of
	/// <c>tos</c>). The result is empty when the backend is unprepared or the input is malformed. A
	/// backend without walkability data (an unsynchronized map) returns <c>tos</c>.
	/// </summary>
	public Variant clamp_moves(Variant froms, Variant tos)
	{
		var prepared = BeginClamp();
		if (get_dimension() == 2)
		{
			if (!prepared || froms.VariantType != Variant.Type.PackedVector2Array || tos.VariantType != Variant.Type.PackedVector2Array)
			{
				return Array.Empty<Vector2>();
			}
			var from2 = froms.AsVector2Array();
			var to2 = tos.AsVector2Array();
			if (from2.Length != to2.Length)
			{
				return Array.Empty<Vector2>();
			}
			var output2 = new Vector2[to2.Length];
			for (var i = 0; i < to2.Length; i++)
			{
				output2[i] = ClampOnPlane(from2[i], to2[i], 0f);
			}
			return output2;
		}
		if (!prepared || froms.VariantType != Variant.Type.PackedVector3Array || tos.VariantType != Variant.Type.PackedVector3Array)
		{
			return Array.Empty<Vector3>();
		}
		var from3 = froms.AsVector3Array();
		var to3 = tos.AsVector3Array();
		if (from3.Length != to3.Length)
		{
			return Array.Empty<Vector3>();
		}
		var output3 = new Vector3[to3.Length];
		for (var i = 0; i < to3.Length; i++)
		{
			var plane = ClampOnPlane(new Vector2(from3[i].X, from3[i].Z), new Vector2(to3[i].X, to3[i].Z), to3[i].Y);
			output3[i] = new Vector3(plane.X, to3[i].Y, plane.Y);
		}
		return output3;
	}

	/// <summary>
	/// Whether a point on the ground plane ((x, y) in 2D, (x, z) in 3D) is walkable. The default has no
	/// walkability data and accepts everything. <paramref name="height"/> is the query height in 3D.
	/// </summary>
	protected virtual bool IsWalkablePoint(Vector2 point, float height) => true;

	/// <summary>Half the profile's cell_size, read once per clamp_moves batch.</summary>
	private float _stepSpacing = 1f;

	/// <summary>Starts a clamp batch: reads the sample spacing. False when the backend is unprepared.</summary>
	internal bool BeginClamp()
	{
		_stepSpacing = IsPrepared ? Math.Max(0.001f, (float)Profile!.Get("cell_size") * 0.5f) : 1f;
		return IsPrepared;
	}

	/// <summary>One step of <see cref="clamp_moves"/> on the ground plane, after <see cref="BeginClamp"/>.</summary>
	internal Vector2 ClampOnPlane(Vector2 from, Vector2 to, float height)
	{
		// The start is only checked when the step is blocked: one walkability query per free step.
		if (StepIsWalkable(from, to, height) || !IsWalkablePoint(from, height))
		{
			return to;
		}
		var alongX = new Vector2(to.X, from.Y);
		if (StepIsWalkable(from, alongX, height))
		{
			return alongX;
		}
		var alongY = new Vector2(from.X, to.Y);
		return StepIsWalkable(from, alongY, height) ? alongY : from;
	}

	private bool StepIsWalkable(Vector2 from, Vector2 to, float height)
	{
		var samples = Math.Max(1, (int)Math.Ceiling(from.DistanceTo(to) / _stepSpacing));
		for (var k = 1; k <= samples; k++)
		{
			if (!IsWalkablePoint(from.Lerp(to, (float)k / samples), height))
			{
				return false;
			}
		}
		return true;
	}

	/// <summary>The uncapped 3D path for a prepared backend, start first; empty when unreachable.</summary>
	protected virtual Vector3[] FindPath3D(Vector3 from, Vector3 to) => Array.Empty<Vector3>();

	/// <summary>The uncapped 2D path for a prepared backend, start first; empty when unreachable.</summary>
	protected virtual Vector2[] FindPath2D(Vector2 from, Vector2 to) => Array.Empty<Vector2>();

	private static bool IsVector2(Variant value) => value.VariantType == Variant.Type.Vector2;

	private static bool IsVector3(Variant value) => value.VariantType == Variant.Type.Vector3;
}
