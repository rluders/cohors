#pragma warning disable IDE1006 // Method names are snake_case so GDScript can call them.
namespace Cohors.Teams;

using System.Collections.Generic;
using Godot;
using Godot.Collections;
using Cohors.Attributes;
using Cohors.Core;
using Cohors.Gameplay;
using Cohors.Movement;
using Cohors.Unlocks;

/// <summary>
/// GDScript-facing handle on one <see cref="TeamContext"/> (M10-04). It reuses the M10-01 attribute registry of an
/// <see cref="AttributeBridge"/> (so team modifiers and entity values share attribute IDs) and, optionally, the M10-02
/// runtime of an <see cref="AbilityRuntimeBridge"/> through <see cref="AbilityStrategicExecutor"/>, so a strategic
/// activation is a request in that runtime: its handler, cost, cooldown and results stay the runtime's.
///
/// Teams cross as <c>int</c>, entities as the signed 64-bit <c>EntityId</c> values. Changes are staged and applied by
/// <see cref="commit"/>; call it once per simulation tick, before the ability runtime's <c>Tick</c> of the same tick.
/// Queries take packed arrays, so a whole group crosses the boundary in one call.
/// </summary>
[GlobalClass]
public partial class TeamContextBridge : RefCounted
{
	private const string NotConfigured = "NotConfigured";

	private TeamContext? _context;
	private AttributeRegistry? _registry;
	private AttributeBridge? _attributes;
	private AbilityStrategicExecutor? _executor;
	// Activation targets by the handle passed as the activation payload; emptied at every commit.
	private readonly System.Collections.Generic.Dictionary<long, AbilityTarget> _targets = new();
	private long _nextTarget;

	/// <summary>
	/// Builds a fresh context over the registry <paramref name="attributes"/> holds now (configure it first) and, when
	/// <paramref name="abilities"/> is not null, activates capabilities through its runtime. Returns "" or
	/// "NotConfigured" (and then changes nothing). Reconfiguring drops every grant and releases the previous context's
	/// runtime slots and staged requests (so their cooldowns reset); reconfiguring the attribute bridge afterwards makes
	/// <see cref="evaluate_entities"/> return NaN until this bridge is configured again.
	/// </summary>
	public string configure(AttributeBridge attributes, AbilityRuntimeBridge? abilities)
	{
		var set = attributes?.Set;
		if (set == null)
		{
			return NotConfigured;
		}
		// The runtime outlives this context: drop the old context's slots and staged requests in it.
		_executor?.ReleaseAll();
		_attributes = attributes;
		_registry = set.Registry;
		_executor = abilities == null ? null : new AbilityStrategicExecutor(abilities.Runtime, TargetOf);
		_context = new TeamContext(_registry, _executor);
		_targets.Clear();
		return "";
	}

	public bool is_configured() => _context != null;

	/// <summary>
	/// Stages a grant under <paramref name="key"/> (0..4294967295, unique per team). <paramref name="modifiers"/> are
	/// Dictionaries with <c>attribute</c> (int), <c>op</c> (0 add, 1 multiply, 2 override), <c>value</c>, optional
	/// <c>priority</c> and <c>expires_at_tick</c> (below 0: no expiry). False, staging nothing, when not configured or
	/// the key is out of range; every other refusal arrives as a <see cref="commit"/> result.
	/// </summary>
	public bool stage_grant(int team, long key, Array<Dictionary> modifiers, string[] capabilities)
	{
		if (_context == null || key < 0 || key > uint.MaxValue)
		{
			return false;
		}
		var list = new List<TeamModifier>(modifiers.Count);
		foreach (var d in modifiers)
		{
			var expires = d.TryGetValue("expires_at_tick", out var e) ? e.AsInt64() : -1;
			list.Add(new TeamModifier(
				new AttributeId(d.TryGetValue("attribute", out var a) ? a.AsInt32() : -1),
				(ModifierOp)(d.TryGetValue("op", out var op) ? op.AsInt32() : 0),
				d.TryGetValue("value", out var v) ? v.AsSingle() : 0f,
				d.TryGetValue("priority", out var p) ? p.AsInt32() : 0,
				expires < 0 ? ModifierSpec.NoExpiry : expires));
		}
		_context.StageGrant(new TeamId(team), (uint)key, new TeamGrant(list, capabilities));
		return true;
	}

	public bool stage_revoke(int team, long key)
	{
		if (_context == null || key < 0 || key > uint.MaxValue)
		{
			return false;
		}
		_context.StageRevoke(new TeamId(team), (uint)key);
		return true;
	}

	/// <summary>Moves every grant of <paramref name="from"/> to <paramref name="to"/> (a team switch or merge).</summary>
	public bool stage_remap(int from, int to)
	{
		_context?.StageRemap(new TeamId(from), new TeamId(to));
		return _context != null;
	}

	/// <summary>Removes every grant of the team and refuses later changes to it.</summary>
	public bool stage_eliminate(int team)
	{
		_context?.StageEliminate(new TeamId(team));
		return _context != null;
	}

	/// <summary>
	/// Stages a strategic activation. <paramref name="targetKind"/> is the M10-02 kind (0 none, 1 self, 2 entity,
	/// 3 ground point). The runtime owner is synthetic (<see cref="get_team_owner"/>) and has no position or team in the
	/// target table, so strategic abilities use target kind none, a ground point with range 0, or an entity with
	/// target rule any and range 0.
	/// </summary>
	public bool stage_activate(int team, string capability, int targetKind, long targetEntity, float x, float y)
	{
		if (_context == null)
		{
			return false;
		}
		var handle = ++_nextTarget;
		_targets[handle] = new AbilityTarget((AbilityTargetKind)targetKind, EntityId.FromGodot(targetEntity), new Vec2(x, y));
		_context.StageActivate(new TeamId(team), capability, handle);
		return true;
	}

	/// <summary>
	/// Applies the tick boundary and returns one Dictionary per staged change, in staging order: <c>tick</c>,
	/// <c>kind</c> (Grant, Revoke, Remap, Eliminate, Activate), <c>team</c>, <c>error</c> ("" or the
	/// <see cref="TeamError"/> name) and <c>detail</c>. An accepted Activate means the request was staged in the
	/// ability runtime; its outcome comes from that runtime's <c>drain_results()</c> after its <c>tick</c>.
	/// </summary>
	public Array<Dictionary> commit(long tick)
	{
		var list = new Array<Dictionary>();
		if (_context == null)
		{
			return list;
		}
		try
		{
			foreach (var r in _context.Commit(tick))
			{
				list.Add(new Dictionary
				{
					["tick"] = r.Tick,
					["kind"] = r.Kind.ToString(),
					["team"] = r.Team.Value,
					["error"] = r.Succeeded ? "" : r.Error.ToString(),
					["detail"] = r.Detail,
				});
			}
		}
		finally
		{
			_targets.Clear();
		}
		return list;
	}

	public long get_revision() => _context?.Revision ?? 0;

	/// <summary>The revision at which anything affecting the team last changed; 0 if never touched, -1 for a negative team.</summary>
	public long get_team_revision(int team) =>
		_context != null && _context.TryGetTeamRevision(new TeamId(team), out var revision) ? revision : -1;

	public bool is_eliminated(int team) => _context?.IsEliminated(new TeamId(team)) ?? false;

	public bool has_capability(int team, string capability) => _context?.HasCapability(new TeamId(team), capability) ?? false;

	/// <summary>The capabilities the team holds, sorted, without duplicates.</summary>
	public string[] get_capabilities(int team) => _context?.Capabilities(new TeamId(team)).ToArray() ?? System.Array.Empty<string>();

	/// <summary>Each team's own value of <paramref name="attribute"/>, in order; NaN for a negative or eliminated team or an unknown attribute.</summary>
	public float[] evaluate_teams(int[] teams, int attribute)
	{
		var output = new float[teams.Length];
		System.Array.Fill(output, float.NaN);
		if (_context == null)
		{
			return output;
		}
		for (var i = 0; i < teams.Length; i++)
		{
			if (_context.TryEvaluate(new TeamId(teams[i]), new AttributeId(attribute), out var value))
			{
				output[i] = value;
			}
		}
		return output;
	}

	/// <summary>
	/// The entity adapter, batched: entity <c>i</c>'s value in the attribute bridge with team <c>teams[i]</c>'s modifiers
	/// on top. A negative or eliminated team contributes nothing. NaN for an unknown entity or attribute, mismatched
	/// array lengths, or an attribute bridge reconfigured since <see cref="configure"/>.
	/// </summary>
	public float[] evaluate_entities(long[] entities, int[] teams, int attribute)
	{
		var output = new float[entities.Length];
		System.Array.Fill(output, float.NaN);
		var set = _attributes?.Set;
		if (_context == null || set == null || !ReferenceEquals(set.Registry, _registry) || teams.Length != entities.Length)
		{
			return output;
		}
		for (var i = 0; i < entities.Length; i++)
		{
			if (_context.TryEvaluateEntity(set, EntityId.FromGodot(entities[i]), new TeamId(teams[i]), new AttributeId(attribute), out var value))
			{
				output[i] = value;
			}
		}
		return output;
	}

	/// <summary>The synthetic ability-runtime owner ID of a team: the <c>owner</c> a handler receives for its activations.</summary>
	public long get_team_owner(int team) => AbilityStrategicExecutor.DefaultOwner(new TeamId(team)).ToGodot();

	/// <summary>Ticks left on the team's cooldown for a capability; -1 when the team has never activated it (no runtime slot yet) or there is no runtime.</summary>
	public int get_cooldown_remaining(int team, string capability) =>
		_executor != null && _executor.TryGetSlot(new TeamId(team), capability, out var owner, out var slot)
			? _executor.Runtime.CooldownRemaining(owner, slot)
			: -1;

	/// <summary>Live team modifiers: zero when nothing is granted.</summary>
	public int get_modifier_count() => _context?.ModifierCount ?? 0;

	public int get_teams_with_grants() => _context?.TeamsWithGrants ?? 0;

	private AbilityTarget TargetOf(StrategicActivation activation) =>
		_targets.TryGetValue(activation.Payload, out var target) ? target : AbilityTarget.None;
}
