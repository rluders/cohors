#pragma warning disable IDE1006 // Method and signal names are snake_case so GDScript can use them.
namespace Cohors.Construction;

using System.Collections.Generic;
using Godot;
using Godot.Collections;
using Cohors.Core;

/// <summary>
/// GDScript-facing handle on one <see cref="ConstructionSystem"/> (M8-04). The C# core owns validation, the
/// atomic commit, the site lifecycle and the work accounting; GDScript supplies data and policy:
/// <list type="bullet">
/// <item>the placement adapter: any object (a RefCounted or a Node) with <c>get_revision() -> int</c>,
/// <c>query(outline: PackedVector2Array) -> int</c> (0 free, 1 out of bounds, 2 blocked),
/// <c>try_reserve(outline) -> int</c> (a non-zero token, or 0 to refuse), <c>release(token) -> bool</c> and
/// <c>is_reserved(token) -> bool</c>, with the <see cref="IPlacementWorld"/> contract (query changes nothing,
/// try_reserve is all or nothing). The outline is the footprint in world space on the ground plane.</item>
/// <item>constraints: a bound method <c>func(request: Dictionary, outline: PackedVector2Array) -> String</c>, "" when allowed,
/// else why not; anything that is not a String rejects the placement (fail closed).</item>
/// <item>requests: a Dictionary with <c>definition</c> (a <see cref="BuildingDefinition"/>), <c>request_id</c>,
/// optional <c>owner</c> (packed EntityId), <c>position</c> (Vector2: 2D x, y; 3D x, z), <c>rotation</c>
/// (radians on the ground plane, +X toward +Y; a 3D host passes <c>-rotation.y</c>), <c>expected_revision</c>
/// and <c>payload</c>.</item>
/// </list>
/// Transitions arrive as signals, synchronously, in order: <c>site_placed</c>, <c>site_started</c>,
/// <c>site_completed</c>, <c>site_cancelled</c>, <c>site_failed</c>. There is no per-tick progress signal; read
/// <see cref="get_site"/>. On <c>site_completed</c> the host owns the reservation token: it spawns the building,
/// binds it to the token, and releases the token through its own adapter when the building goes away.
/// Builder work crosses as one packed batch per tick (<see cref="contribute_batch"/>).
/// </summary>
[GlobalClass]
public partial class ConstructionBridge : RefCounted
{
	[Signal] public delegate void site_placedEventHandler(Dictionary site);
	[Signal] public delegate void site_startedEventHandler(Dictionary site);
	[Signal] public delegate void site_completedEventHandler(Dictionary site);
	[Signal] public delegate void site_cancelledEventHandler(Dictionary site, string detail, bool reservationReleased);
	[Signal] public delegate void site_failedEventHandler(Dictionary site, string detail, bool reservationReleased);

	private static readonly string[] WorldMethods = { "get_revision", "query", "try_reserve", "release", "is_reserved" };

	/// <summary>The host's adapter. Calls go through the object's methods; a freed host refuses everything.</summary>
	private sealed class ObjectPlacementWorld : IPlacementWorld
	{
		private readonly GodotObject _host;

		public ObjectPlacementWorld(GodotObject host) => _host = host;

		private bool Live()
		{
			if (IsInstanceValid(_host))
			{
				return true;
			}
			GD.PushError("ConstructionBridge: the placement world object was freed; placements are refused");
			return false;
		}

		public long Revision => Live() ? _host.Call("get_revision").AsInt64() : -1;

		public FootprintStatus Query(PlacementShape shape)
		{
			if (!Live())
			{
				return FootprintStatus.Blocked;
			}
			var status = _host.Call("query", ToOutline(shape)).AsInt32();
			if (status is < (int)FootprintStatus.Free or > (int)FootprintStatus.Blocked)
			{
				GD.PushError($"ConstructionBridge: query() returned {status}; expected 0 free, 1 out of bounds or 2 blocked");
				return FootprintStatus.Blocked;
			}
			return (FootprintStatus)status;
		}

		public bool TryReserve(PlacementShape shape, out ReservationToken token)
		{
			token = Live() ? new ReservationToken(_host.Call("try_reserve", ToOutline(shape)).AsInt64()) : ReservationToken.None;
			return token.IsValid;
		}

		public bool Release(ReservationToken token) => Live() && _host.Call("release", token.Value).AsBool();

		public bool IsReserved(ReservationToken token) => Live() && _host.Call("is_reserved", token.Value).AsBool();
	}

	private readonly List<DelegatePlacementConstraint> _constraints = new();
	private ConstructionSystem _system;

	public ConstructionBridge()
	{
		_system = Build(null);
	}

	/// <summary>
	/// Sets the placement adapter (null: every placement is rejected as <c>NoWorld</c>). Constraints added before
	/// are kept. Refused while any site is live, because their reservations belong to the current adapter.
	/// </summary>
	public bool configure(GodotObject? world)
	{
		if (_system.ActiveSiteCount > 0)
		{
			GD.PushError("ConstructionBridge: configure() is refused while sites are live; cancel or finish them first");
			return false;
		}
		if (world != null)
		{
			foreach (var method in WorldMethods)
			{
				if (!world.HasMethod(method))
				{
					GD.PushError($"ConstructionBridge: the placement world has no {method}() method");
					return false;
				}
			}
		}
		_system = Build(world == null ? null : new ObjectPlacementWorld(world));
		return true;
	}

	/// <summary>
	/// Adds a game rule. Constraints run in the order added and must not change state (previews run them too).
	/// <paramref name="check"/> must be a bound method (<c>rules.check_terrain</c>): a GDScript lambda does not
	/// survive being kept on the C# side, so it is refused. False for an empty or repeated name too.
	/// </summary>
	public bool add_constraint(string name, Callable check)
	{
		if (string.IsNullOrEmpty(name) || Find(name) != null)
		{
			return false;
		}
		if (check.Target is null || check.Method.IsEmpty)
		{
			GD.PushError($"ConstructionBridge: constraint '{name}' must be a bound method (object.method), not a lambda");
			return false;
		}
		var constraint = new DelegatePlacementConstraint(name, (request, shape) =>
		{
			var reply = check.Call(ToDictionary(request), ToOutline(shape));
			if (reply.VariantType != Variant.Type.String && reply.VariantType != Variant.Type.StringName)
			{
				// Fail closed: a broken callable or a missing return value never allows a placement.
				return "constraint returned no String";
			}
			var why = reply.AsString();
			return why.Length == 0 ? null : why;
		});
		_constraints.Add(constraint);
		_system.Validator.AddConstraint(constraint);
		return true;
	}

	public bool remove_constraint(string name)
	{
		var constraint = Find(name);
		if (constraint == null)
		{
			return false;
		}
		_constraints.Remove(constraint);
		return _system.Validator.RemoveConstraint(constraint);
	}

	/// <summary>Validates without changing the world or any site. <c>expected_revision</c> is ignored.</summary>
	public Dictionary preview(Dictionary request) => ToDictionary(_system.Preview(ToRequest(request)));

	/// <summary>Revalidates and reserves; on success <c>site</c> is the new site's id and <c>site_placed</c> fired.</summary>
	public Dictionary commit(Dictionary request) => ToDictionary(_system.Commit(ToRequest(request)));

	/// <summary>Commits in ascending <c>request_id</c> order (ties keep input order): of two overlapping requests the lower id wins. Results come back in that order.</summary>
	public Array<Dictionary> commit_batch(Array<Dictionary> requests)
	{
		var list = new List<PlacementRequest>(requests.Count);
		foreach (var request in requests)
		{
			list.Add(ToRequest(request));
		}
		var results = new Array<Dictionary>();
		foreach (var result in _system.CommitBatch(list))
		{
			results.Add(ToDictionary(result));
		}
		return results;
	}

	/// <summary>
	/// One batch of builder work for one tick: element i is builder <c>builders[i]</c> adding <c>amounts[i]</c> to
	/// <c>sites[i]</c>, applied in order. Returns one status per element: 0 applied, 1 invalid amount, 2 unknown
	/// site, 3 duplicate (same site, builder and tick), 4 stale tick, 5 invalid builder. Arrays of different
	/// lengths are an error and nothing is applied.
	/// </summary>
	public int[] contribute_batch(long[] sites, long[] builders, long[] amounts, long tick)
	{
		if (sites.Length != builders.Length || sites.Length != amounts.Length)
		{
			GD.PushError($"ConstructionBridge: contribute_batch() needs arrays of one length (sites {sites.Length}, builders {builders.Length}, amounts {amounts.Length})");
			return System.Array.Empty<int>();
		}
		if (tick < 0)
		{
			GD.PushError($"ConstructionBridge: contribute_batch() needs a tick >= 0, got {tick}");
			return System.Array.Empty<int>();
		}
		var statuses = new int[sites.Length];
		for (var i = 0; i < sites.Length; i++)
		{
			var result = _system.Contribute(new ConstructionSiteId(sites[i]), EntityId.FromGodot(builders[i]), amounts[i], (ulong)tick);
			statuses[i] = (int)result.Status;
		}
		return statuses;
	}

	/// <summary>One simulation tick of passive work; returns how many sites completed.</summary>
	public int step() => _system.Step();

	public bool cancel(long site, string detail) => _system.Cancel(new ConstructionSiteId(site), detail);

	public bool fail(long site, string detail) => _system.Fail(new ConstructionSiteId(site), detail);

	/// <summary>A live site as a Dictionary, or an empty one for an unknown or final site.</summary>
	public Dictionary get_site(long site) =>
		_system.TryGetSite(new ConstructionSiteId(site), out var info) ? ToDictionary(info) : new Dictionary();

	public long get_tick() => (long)_system.Tick;

	public int get_active_site_count() => _system.ActiveSiteCount;

	public int get_constraint_count() => _system.Validator.ConstraintCount;

	private ConstructionSystem Build(IPlacementWorld? world)
	{
		var validator = new PlacementValidator(world);
		foreach (var constraint in _constraints)
		{
			validator.AddConstraint(constraint);
		}
		return new ConstructionSystem(validator, OnEvent);
	}

	private DelegatePlacementConstraint? Find(string name)
	{
		foreach (var constraint in _constraints)
		{
			if (constraint.Name == name)
			{
				return constraint;
			}
		}
		return null;
	}

	private void OnEvent(in ConstructionEvent e)
	{
		var site = ToDictionary(e.Site);
		switch (e.Kind)
		{
			case ConstructionEventKind.Placed:
				EmitSignal(SignalName.site_placed, site);
				break;
			case ConstructionEventKind.Started:
				EmitSignal(SignalName.site_started, site);
				break;
			case ConstructionEventKind.Completed:
				EmitSignal(SignalName.site_completed, site);
				break;
			case ConstructionEventKind.Cancelled:
				EmitSignal(SignalName.site_cancelled, site, e.Detail, e.ReservationReleased);
				break;
			case ConstructionEventKind.Failed:
				EmitSignal(SignalName.site_failed, site, e.Detail, e.ReservationReleased);
				break;
		}
	}

	private static PlacementRequest ToRequest(Dictionary d)
	{
		var definition = d.TryGetValue("definition", out var def) ? def.AsGodotObject() as BuildingDefinition : null;
		var position = d.TryGetValue("position", out var p) ? p.AsVector2() : Vector2.Zero;
		return new PlacementRequest
		{
			RequestId = d.TryGetValue("request_id", out var id) ? id.AsInt64() : 0,
			Owner = d.TryGetValue("owner", out var owner) ? EntityId.FromGodot(owner.AsInt64()) : EntityId.Invalid,
			DefinitionKey = definition?.DefinitionKey ?? "",
			Footprint = definition?.ToFootprint(),
			Position = new PlacementPoint(position.X, position.Y),
			RotationRadians = d.TryGetValue("rotation", out var r) ? r.AsDouble() : 0,
			RequiredWork = definition?.RequiredWork ?? 0,
			PassiveWorkPerTick = definition?.PassiveWorkPerTick ?? 0,
			ExpectedRevision = d.TryGetValue("expected_revision", out var rev) && rev.VariantType != Variant.Type.Nil ? rev.AsInt64() : null,
			Payload = d.TryGetValue("payload", out var payload) && payload.VariantType != Variant.Type.Nil ? (object)payload : null,
		};
	}

	private static Vector2[] ToOutline(PlacementShape shape)
	{
		var outline = new Vector2[shape.Outline.Count];
		for (var i = 0; i < outline.Length; i++)
		{
			outline[i] = new Vector2((float)shape.Outline[i].X, (float)shape.Outline[i].Y);
		}
		return outline;
	}

	private static Variant PayloadOf(object? payload) => payload is Variant v ? v : default;

	private static Dictionary ToDictionary(PlacementRequest r) => new()
	{
		["request_id"] = r.RequestId,
		["owner"] = r.Owner.ToGodot(),
		["definition_key"] = r.DefinitionKey,
		["position"] = new Vector2((float)r.Position.X, (float)r.Position.Y),
		["rotation"] = r.RotationRadians,
		["payload"] = PayloadOf(r.Payload),
	};

	private static Dictionary ToDictionary(PlacementResult r)
	{
		var violations = new Array<Dictionary>();
		foreach (var v in r.Violations)
		{
			violations.Add(new Dictionary { ["reason"] = v.Reason.ToString(), ["source"] = v.Source, ["detail"] = v.Detail });
		}
		return new Dictionary
		{
			["accepted"] = r.Accepted,
			["reason"] = r.Reason.ToString(),
			["violations"] = violations,
			["world_revision"] = r.WorldRevision,
			["site"] = r.Site.Value,
		};
	}

	private static Dictionary ToDictionary(in ConstructionSiteInfo s) => new()
	{
		["id"] = s.Id.Value,
		["owner"] = s.Owner.ToGodot(),
		["definition_key"] = s.DefinitionKey,
		["position"] = new Vector2((float)s.Position.X, (float)s.Position.Y),
		["rotation"] = s.RotationRadians,
		["reservation"] = s.Reservation.Value,
		["required_work"] = s.RequiredWork,
		["completed_work"] = s.CompletedWork,
		["progress"] = s.Progress,
		["state"] = s.State.ToString(),
		["revision"] = s.Revision,
		["payload"] = PayloadOf(s.Payload),
	};
}
