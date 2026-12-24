#pragma warning disable IDE1006 // Method names are snake_case so GDScript can call them.
namespace Cohors.Gameplay;

using System.Collections.Generic;
using Godot;
using Godot.Collections;
using Cohors.Core;

/// <summary>
/// The real <see cref="IControlPointOwnership"/> (M11-02 over M9-03): a point is owned by whoever owns its
/// anchor entity in the GDScript <c>OwnershipService</c>. The point stores no owner of its own; a transfer
/// is one <c>OwnershipService.commit_request()</c>, with the service's validation, policy, revision and
/// <c>OWNERSHIP_CHANGED</c> event. An anchor that is missing or not ownable reads as neutral and refuses
/// every transfer with the service's reason. Points are few, so each read is one call into the service.
/// </summary>
public sealed class AnchorOwnership : IControlPointOwnership
{
	private const string RequestScript = "res://addons/cohors/core/ownership/ownership_request.gd";

	private readonly GodotObject _service;
	private readonly GDScript _requests;
	private readonly System.Collections.Generic.Dictionary<int, EntityId> _anchors = new();

	/// <param name="service">An <c>OwnershipService</c>.</param>
	public AnchorOwnership(GodotObject service)
	{
		_service = service;
		_requests = GD.Load<GDScript>(RequestScript);
	}

	/// <summary>Binds <paramref name="point"/> to the entity whose owner it shares.</summary>
	public void Bind(ControlPointId point, EntityId anchor) => _anchors[point.Value] = anchor;

	public void Unbind(ControlPointId point) => _anchors.Remove(point.Value);

	/// <summary>The anchor's owner, or null when the service does not know it as an ownable live entity.</summary>
	public int? AnchorOwner(EntityId anchor)
	{
		var owner = _service.Call("owner_of", anchor.ToGodot());
		return owner.VariantType == Variant.Type.Int ? (int)owner.AsInt64() : null;
	}

	public int OwnerOf(ControlPointId point) =>
		_anchors.TryGetValue(point.Value, out var anchor) ? AnchorOwner(anchor) ?? IControlPointOwnership.NoOwner : IControlPointOwnership.NoOwner;

	/// <summary>
	/// Commits the anchor's new owner now. A refusal reports the service's reason code, followed by the
	/// policy's own code for <c>policy_rejected</c> (<c>policy_rejected:immune</c>). The service stamps its
	/// own <c>tick</c>, which the host sets as it does before <c>commit()</c>.
	/// </summary>
	public bool TryTransfer(ControlPointId point, int newOwner, long tick, out string reason)
	{
		if (!_anchors.TryGetValue(point.Value, out var anchor))
		{
			reason = "no_anchor";
			return false;
		}
		var request = _requests.Call("create", anchor.ToGodot(), newOwner);
		var result = _service.Call("commit_request", request).AsGodotObject();
		if (result == null)
		{
			reason = "no_result";
			return false;
		}
		if (result.Get("accepted").AsBool())
		{
			reason = "";
			return true;
		}
		reason = result.Get("reason").AsString();
		var detail = result.Get("detail").AsString();
		if (!string.IsNullOrEmpty(detail))
		{
			reason += ":" + detail;
		}
		return false;
	}
}

/// <summary>
/// GDScript-facing handle on <see cref="ControlPoints"/> (M11-02): the registry, one batched evaluation per
/// simulation tick and the transition events. Ownership goes through the GDScript <c>OwnershipService</c>
/// (M9-03) via <see cref="AnchorOwnership"/>: every point has an anchor entity, and the point's owner is the
/// anchor's owner. The host gathers presence (for example from a spatial query) and passes it as three
/// parallel arrays; nothing here scans the scene tree.
/// Policy keys (Dictionary): capture_threshold, capture_rate, neutralize_rate (required), decay_rate,
/// min_presence, rate_per_extra_unit, max_counted_units, radius. States: 0 neutral, 1 owned, 2 contested,
/// 3 locked, 4 disabled. Owners and teams use <c>Ownership.NEUTRAL</c> (-1) for nobody.
/// </summary>
[GlobalClass]
public partial class ControlPointsBridge : RefCounted
{
	private AnchorOwnership? _ownership;
	private ControlPoints? _points;

	/// <summary>(Re)creates an empty registry over <paramref name="ownershipService"/>. False when it is null.</summary>
	public bool configure(GodotObject ownershipService)
	{
		if (ownershipService == null)
		{
			_ownership = null;
			_points = null;
			return false;
		}
		_ownership = new AnchorOwnership(ownershipService);
		// Teams follow Ownership.is_valid_owner() without NEUTRAL: 0..0xFFFE.
		_points = new ControlPoints(_ownership, team => team >= 0 && team <= 0xFFFE);
		return true;
	}

	/// <summary>
	/// Registers a point anchored to an ownable live entity. False when not configured, when the id is taken,
	/// when the policy is invalid or when the service does not know the anchor as ownable.
	/// </summary>
	public bool add_point(int id, Dictionary policy, Vector2 position, long anchor)
	{
		if (_points == null || _ownership == null || policy == null)
		{
			return false;
		}
		var point = new ControlPointId(id);
		var anchorId = EntityId.FromGodot(anchor);
		var parsed = ParsePolicy(policy);
		if (parsed == null || _points.Contains(point) || !anchorId.IsValid || _ownership.AnchorOwner(anchorId) == null)
		{
			return false;
		}
		_ownership.Bind(point, anchorId);
		if (!_points.Add(point, parsed, new PlanePointF(position.X, position.Y), anchorId))
		{
			_ownership.Unbind(point);
			return false;
		}
		return true;
	}

	public bool remove_point(int id)
	{
		if (_points == null || _ownership == null || !_points.Remove(new ControlPointId(id)))
		{
			return false;
		}
		_ownership.Unbind(new ControlPointId(id));
		return true;
	}

	public bool has_point(int id) => _points != null && _points.Contains(new ControlPointId(id));

	/// <summary>Registered ids in ascending order.</summary>
	public int[] get_ids()
	{
		var ids = new List<int>();
		if (_points != null)
		{
			foreach (var id in _points.Ids())
			{
				ids.Add(id.Value);
			}
		}
		return ids.ToArray();
	}

	/// <summary>The lifecycle state, or -1 for an unknown point.</summary>
	public int get_state(int id) => _points != null && _points.TryGetState(new ControlPointId(id), out var state) ? (int)state : -1;

	public int get_progress(int id) => _points?.Progress(new ControlPointId(id)) ?? 0;

	public int get_owner(int id) => _points?.Owner(new ControlPointId(id)) ?? IControlPointOwnership.NoOwner;

	/// <summary>The team <c>get_progress</c> measures: the capturer of a neutral point, the owner of an owned one.</summary>
	public int get_capturer(int id) => _points?.Capturer(new ControlPointId(id)) ?? IControlPointOwnership.NoOwner;

	public long get_revision(int id) => _points?.Revision(new ControlPointId(id)) ?? 0;

	public long get_anchor(int id) => (_points?.Anchor(new ControlPointId(id)) ?? EntityId.Invalid).ToGodot();

	public Vector2 get_position(int id)
	{
		var p = _points?.Position(new ControlPointId(id)) ?? default;
		return new Vector2(p.X, p.Y);
	}

	public float get_radius(int id) => _points?.Policy(new ControlPointId(id))?.Radius ?? 0f;

	public bool set_locked(int id, bool locked, long tick) => _points != null && _points.SetLocked(new ControlPointId(id), locked, tick);

	public bool set_disabled(int id, bool disabled, long tick) => _points != null && _points.SetDisabled(new ControlPointId(id), disabled, tick);

	/// <summary>
	/// Advances every point by one tick from one presence snapshot: sample i is entity <c>entities[i]</c> of
	/// team <c>teams[i]</c> inside point <c>points[i]</c>. Input order does not matter. False, evaluating
	/// nothing, when not configured or when the arrays differ in length.
	/// </summary>
	public bool evaluate(long tick, int[] points, long[] entities, int[] teams)
	{
		if (_points == null || points.Length != entities.Length || points.Length != teams.Length)
		{
			return false;
		}
		var presence = new ControlPointPresence[points.Length];
		for (var i = 0; i < points.Length; i++)
		{
			presence[i] = new ControlPointPresence(new ControlPointId(points[i]), EntityId.FromGodot(entities[i]), teams[i]);
		}
		_points.Evaluate(tick, presence);
		return true;
	}

	/// <summary>
	/// Returns and clears the buffered events, one Dictionary each with <c>type</c>, <c>point</c> and
	/// <c>tick</c>: <c>state_changed</c> (<c>from</c>, <c>to</c>), <c>neutralized</c> (<c>previous_owner</c>),
	/// <c>captured</c> (<c>team</c>, <c>previous_owner</c>) and <c>transfer_rejected</c> (<c>requested_owner</c>,
	/// <c>reason</c>). Grouped in that order; each group keeps its emission order (ascending point id per tick).
	/// </summary>
	public Array<Dictionary> drain_events()
	{
		var events = new Array<Dictionary>();
		if (_points == null)
		{
			return events;
		}
		foreach (var e in _points.StateEvents)
		{
			events.Add(new Dictionary { { "type", "state_changed" }, { "point", e.Point.Value }, { "tick", e.Tick }, { "from", (int)e.From }, { "to", (int)e.To } });
		}
		foreach (var e in _points.NeutralizedEvents)
		{
			events.Add(new Dictionary { { "type", "neutralized" }, { "point", e.Point.Value }, { "tick", e.Tick }, { "previous_owner", e.PreviousOwner } });
		}
		foreach (var e in _points.CapturedEvents)
		{
			events.Add(new Dictionary { { "type", "captured" }, { "point", e.Point.Value }, { "tick", e.Tick }, { "team", e.Team }, { "previous_owner", e.PreviousOwner } });
		}
		foreach (var e in _points.RejectedEvents)
		{
			events.Add(new Dictionary { { "type", "transfer_rejected" }, { "point", e.Point.Value }, { "tick", e.Tick }, { "requested_owner", e.RequestedOwner }, { "reason", e.Reason } });
		}
		_points.ClearEvents();
		return events;
	}

	/// <summary>Null unless every required key is present and every given value is an int in 32-bit range (radius: int or float).</summary>
	private static ControlPointPolicy? ParsePolicy(Dictionary d)
	{
		if (!Int(d, "capture_threshold", null, out var threshold) || !Int(d, "capture_rate", null, out var capture)
			|| !Int(d, "neutralize_rate", null, out var neutralize) || !Int(d, "decay_rate", 0, out var decay)
			|| !Int(d, "min_presence", 1, out var minPresence) || !Int(d, "rate_per_extra_unit", 0, out var perUnit)
			|| !Int(d, "max_counted_units", 0, out var maxUnits))
		{
			return null;
		}
		var radius = 0f;
		if (d.TryGetValue("radius", out var r))
		{
			if (r.VariantType != Variant.Type.Float && r.VariantType != Variant.Type.Int)
			{
				return null;
			}
			radius = (float)r.AsDouble();
		}
		var policy = new ControlPointPolicy(threshold, capture, neutralize, decay, minPresence, perUnit, maxUnits, radius);
		return policy.Validate() == null ? policy : null;
	}

	/// <summary>Reads an int key without narrowing: false for a non-int, an out-of-range value, or a missing required key (null fallback).</summary>
	private static bool Int(Dictionary d, string key, int? fallback, out int value)
	{
		value = fallback ?? 0;
		if (!d.TryGetValue(key, out var v))
		{
			return fallback.HasValue;
		}
		if (v.VariantType != Variant.Type.Int)
		{
			return false;
		}
		var wide = v.AsInt64();
		if (wide < int.MinValue || wide > int.MaxValue)
		{
			return false;
		}
		value = (int)wide;
		return true;
	}
}
