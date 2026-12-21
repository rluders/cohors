namespace RTSFramework.Teams;

using System;
using System.Collections.Generic;
using RTSFramework.Attributes;
using RTSFramework.Core;
using RTSFramework.Unlocks;

/// <summary>
/// Team-scoped modifiers and strategic capability slots (M10-04). The state is keyed by <see cref="TeamId"/>, the
/// owner scope M9-03/M10-06 already use; there is no player identity and no registry of teams or players (a host
/// that has several players on a team maps them to the team itself). A team is never an entity and needs no scene
/// node. A team's state exists only while it holds a grant, apart from a revision counter and an elimination flag.
///
/// Modifiers reuse the M10-01 pipeline: the context owns one <see cref="AttributeSet"/> whose "entities" are
/// synthetic team scope IDs, so base, add, multiply, override, clamp and expiry are the attribute system's. Values
/// are read at query time, never copied into entities: <see cref="TryEvaluateEntity"/> is the adapter that applies
/// an entity's team scope over the entity's own value.
///
/// Changes are staged (<c>Stage*</c>) and applied by <see cref="Commit"/> at the tick boundary, in this order:
/// (1) modifiers whose <c>ExpiresAtTick</c> has come, (2) the staged changes in staging order. Reads between
/// commits see the last committed state. Every commit that changed something bumps <see cref="Revision"/> once
/// and the revision of each affected team (<see cref="TryGetTeamRevision"/>). A commit always consumes its whole
/// staging list: an exception from the executor is recorded as a refusal and never leaves entries to replay.
///
/// Lifecycle: <b>Revoke</b> removes one grant (modifiers and capabilities together; a capability held through
/// several grants stays until the last goes). <b>Remap</b> moves every grant of a team to another team. <b>Eliminate</b>
/// removes every grant and refuses later changes. Not thread-safe: the simulation tick owns it.
/// </summary>
public sealed class TeamContext
{
	private sealed class Grant
	{
		public TeamGrant Source = null!;
		public ModifierId[] Modifiers = Array.Empty<ModifierId>();
	}

	private sealed class State
	{
		public readonly EntityId Scope;
		public readonly SortedDictionary<uint, Grant> Grants = new();
		public bool HasExpiring;
		public bool Eliminated;
		public long Revision;

		public State(int team) => Scope = new EntityId((uint)team, 1);
	}

	private struct Staged
	{
		public TeamCommandKind Kind;
		public TeamId Team;
		public TeamId Target;
		public uint Key;
		public TeamGrant? Grant;
		public string? Capability;
		public long Payload;
	}

	private readonly AttributeSet _attributes;
	private readonly IStrategicExecutor? _executor;
	private readonly SortedDictionary<int, State> _teams = new();
	private readonly List<Staged> _staged = new();
	private readonly List<TeamCommandResult> _results = new();
	private readonly SortedSet<int> _touched = new();

	public TeamContext(AttributeRegistry registry, IStrategicExecutor? executor = null)
	{
		_attributes = new AttributeSet(registry);
		_executor = executor;
	}

	/// <summary>Increases by one for every <see cref="Commit"/> that changed any state. Reads never change it.</summary>
	public long Revision { get; private set; }

	/// <summary>The tick of the last <see cref="Commit"/>, or -1.</summary>
	public long Tick { get; private set; } = -1;

	public int PendingCount => _staged.Count;

	/// <summary>Live modifiers in the underlying attribute set: zero when nothing is granted, so tests can prove no orphan state.</summary>
	public int ModifierCount => _attributes.ModifierCount;

	/// <summary>Teams that currently hold at least one grant.</summary>
	public int TeamsWithGrants
	{
		get
		{
			var count = 0;
			foreach (var state in _teams.Values)
			{
				count += state.Grants.Count > 0 ? 1 : 0;
			}
			return count;
		}
	}

	// ---- staging ------------------------------------------------------------------------------

	/// <summary>Grants a team a bundle under <paramref name="key"/>, unique per team.</summary>
	public void StageGrant(TeamId team, uint key, TeamGrant grant) => Add(TeamCommandKind.Grant, team, key: key, grant: grant);

	public void StageRevoke(TeamId team, uint key) => Add(TeamCommandKind.Revoke, team, key: key);

	/// <summary>
	/// Moves every grant of <paramref name="from"/> to <paramref name="to"/>, modifiers and capabilities with
	/// their expiry. Refused as a whole when <paramref name="to"/> already holds one of the keys.
	/// </summary>
	public void StageRemap(TeamId from, TeamId to) => Add(TeamCommandKind.Remap, from, to);

	/// <summary>Removes every grant of the team and refuses later changes to it.</summary>
	public void StageEliminate(TeamId team) => Add(TeamCommandKind.Eliminate, team);

	/// <summary>Requests a strategic activation; the executor runs it at the next <see cref="Commit"/>, after earlier staged changes.</summary>
	public void StageActivate(TeamId team, string capability, long payload = 0) =>
		Add(TeamCommandKind.Activate, team, capability: capability, payload: payload);

	private void Add(TeamCommandKind kind, TeamId team, TeamId target = default, uint key = 0, TeamGrant? grant = null, string? capability = null, long payload = 0) =>
		_staged.Add(new Staged { Kind = kind, Team = team, Target = target, Key = key, Grant = grant, Capability = capability, Payload = payload });

	// ---- the tick boundary --------------------------------------------------------------------

	/// <summary>
	/// Applies the tick boundary for <paramref name="tick"/> and returns one result per staged change, in staging
	/// order. The list is reused: copy it to keep it past the next call.
	/// </summary>
	public IReadOnlyList<TeamCommandResult> Commit(long tick)
	{
		_results.Clear();
		_touched.Clear();
		Tick = tick;
		try
		{
			ExpireDue(tick);
			for (var i = 0; i < _staged.Count; i++)
			{
				var s = _staged[i];
				var (error, detail) = Apply(s, tick);
				_results.Add(new TeamCommandResult(tick, s.Kind, s.Team, error, detail));
			}
		}
		finally
		{
			_staged.Clear();
			// Only real mutations (grants, revokes, moves, eliminations, expiries) touch a team.
			if (_touched.Count > 0)
			{
				Revision++;
				foreach (var team in _touched)
				{
					if (_teams.TryGetValue(team, out var state))
					{
						state.Revision = Revision;
					}
				}
			}
		}
		return _results;
	}

	private bool ExpireDue(long tick)
	{
		List<(int Team, State State, int Count)>? before = null;
		foreach (var (team, state) in _teams)
		{
			if (state.HasExpiring)
			{
				(before ??= new()).Add((team, state, _attributes.ModifiersOf(state.Scope).Count));
			}
		}
		if (before == null || _attributes.ExpireDue(tick) == 0)
		{
			return false;
		}
		var changed = false;
		foreach (var (team, state, count) in before)
		{
			if (_attributes.ModifiersOf(state.Scope).Count != count)
			{
				changed = true;
				_touched.Add(team);
			}
		}
		return changed;
	}

	private (TeamError, string) Apply(in Staged s, long tick)
	{
		if (s.Team.Value < 0)
		{
			return (TeamError.InvalidTeam, "");
		}
		switch (s.Kind)
		{
			case TeamCommandKind.Grant:
				var state = StateOf(s.Team.Value);
				if (state.Eliminated)
				{
					return (TeamError.TeamEliminated, "");
				}
				var error = AddGrant(state, s.Key, s.Grant, out var detail);
				if (error == TeamError.None)
				{
					_touched.Add(s.Team.Value);
				}
				return (error, detail);
			case TeamCommandKind.Revoke:
				if (!_teams.TryGetValue(s.Team.Value, out var held))
				{
					return (TeamError.UnknownGrant, "");
				}
				if (held.Eliminated)
				{
					return (TeamError.TeamEliminated, "");
				}
				if (!RemoveGrant(held, s.Key))
				{
					return (TeamError.UnknownGrant, "");
				}
				_touched.Add(s.Team.Value);
				return (TeamError.None, "");
			case TeamCommandKind.Remap:
				return Remap(s.Team.Value, s.Target.Value, tick);
			case TeamCommandKind.Eliminate:
				var doomed = StateOf(s.Team.Value);
				if (doomed.Eliminated)
				{
					return (TeamError.TeamEliminated, "");
				}
				_attributes.RemoveEntity(doomed.Scope);
				doomed.Grants.Clear();
				doomed.HasExpiring = false;
				doomed.Eliminated = true;
				_touched.Add(s.Team.Value);
				return (TeamError.None, Release(s.Team));
			case TeamCommandKind.Activate:
				if (_teams.TryGetValue(s.Team.Value, out var caster) && caster.Eliminated)
				{
					return (TeamError.TeamEliminated, "");
				}
				if (s.Capability == null || !HasCapability(s.Team, s.Capability))
				{
					return (TeamError.CapabilityNotHeld, s.Capability ?? "");
				}
				if (_executor == null)
				{
					return (TeamError.NoExecutor, "");
				}
				try
				{
					return _executor.TryExecute(new StrategicActivation(tick, s.Team, s.Capability, s.Payload), out var reason)
						? (TeamError.None, "")
						: (TeamError.ExecutorRefused, reason);
				}
				catch (Exception ex)
				{
					return (TeamError.ExecutorRefused, $"executor threw {ex.GetType().Name}: {ex.Message}");
				}
			default:
				return (TeamError.InvalidTeam, "");
		}
	}

	private (TeamError, string) Remap(int from, int to, long tick)
	{
		if (to < 0)
		{
			return (TeamError.InvalidTeam, "");
		}
		if (from == to)
		{
			return (TeamError.RemapConflict, "same team");
		}
		if (!_teams.TryGetValue(from, out var source) || source.Grants.Count == 0)
		{
			return _teams.TryGetValue(from, out var gone) && gone.Eliminated ? (TeamError.TeamEliminated, "") : (TeamError.None, "");
		}
		if (source.Eliminated)
		{
			return (TeamError.TeamEliminated, "");
		}
		var target = StateOf(to);
		if (target.Eliminated)
		{
			return (TeamError.TeamEliminated, "");
		}
		foreach (var key in source.Grants.Keys)
		{
			if (target.Grants.ContainsKey(key))
			{
				return (TeamError.RemapConflict, $"key {key} held by target");
			}
		}
		var moving = new List<KeyValuePair<uint, Grant>>(source.Grants);
		_touched.Add(from);
		foreach (var (key, grant) in moving)
		{
			RemoveGrant(source, key);
			var error = AddGrant(target, key, Live(grant.Source, tick), out var detail);
			if (error != TeamError.None)
			{
				_touched.Add(to);
				return (error, detail);
			}
		}
		_touched.Add(to);
		return (TeamError.None, Release(new TeamId(from)));
	}

	// A modifier whose expiry has come was already dropped at the start of this commit: it must not come back on the target.
	private static TeamGrant Live(TeamGrant grant, long tick)
	{
		var live = new List<TeamModifier>(grant.Modifiers.Count);
		foreach (var modifier in grant.Modifiers)
		{
			if (modifier.ExpiresAtTick == ModifierSpec.NoExpiry || modifier.ExpiresAtTick > tick)
			{
				live.Add(modifier);
			}
		}
		return live.Count == grant.Modifiers.Count ? grant : new TeamGrant(live, grant.Capabilities);
	}

	/// <summary>
	/// Tells the executor a team's runtime state is no longer needed. The team's grants have already changed, so a
	/// failure here is contained and reported in the command's detail instead of aborting the commit.
	/// </summary>
	private string Release(TeamId team)
	{
		try
		{
			_executor?.TeamReleased(team);
			return "";
		}
		catch (Exception ex)
		{
			return $"release failed: {ex.GetType().Name}: {ex.Message}";
		}
	}

	private State StateOf(int team)
	{
		if (!_teams.TryGetValue(team, out var state))
		{
			state = new State(team);
			_teams[team] = state;
		}
		return state;
	}

	private TeamError AddGrant(State state, uint key, TeamGrant? grant, out string detail)
	{
		detail = "";
		if (grant == null)
		{
			return TeamError.InvalidGrant;
		}
		if (state.Grants.ContainsKey(key))
		{
			return TeamError.DuplicateGrant;
		}
		foreach (var capability in grant.Capabilities)
		{
			if (string.IsNullOrEmpty(capability))
			{
				detail = "empty capability";
				return TeamError.InvalidGrant;
			}
		}
		var specs = new ModifierSpec[grant.Modifiers.Count];
		// The scope is per team, so the grant key alone tells grants apart for tie-breaks.
		var source = ModifierSource.FromOwner(key);
		var expiring = false;
		for (var i = 0; i < specs.Length; i++)
		{
			var m = grant.Modifiers[i];
			specs[i] = new ModifierSpec(state.Scope, m.Attribute, m.Op, m.Value, source, m.Priority, m.ExpiresAtTick);
			expiring |= m.ExpiresAtTick != ModifierSpec.NoExpiry;
		}
		var ids = new ModifierId[specs.Length];
		var result = _attributes.AddModifiers(specs, ids, out var failed);
		if (result != AttributeError.None)
		{
			detail = $"modifier {failed}: {result}";
			return TeamError.InvalidGrant;
		}
		state.Grants[key] = new Grant { Source = grant, Modifiers = ids };
		state.HasExpiring |= expiring;
		return TeamError.None;
	}

	private bool RemoveGrant(State state, uint key)
	{
		if (!state.Grants.TryGetValue(key, out var grant))
		{
			return false;
		}
		_attributes.RemoveModifiers(grant.Modifiers);
		state.Grants.Remove(key);
		return true;
	}

	// ---- queries ------------------------------------------------------------------------------

	public bool IsEliminated(TeamId team) => team.Value >= 0 && _teams.TryGetValue(team.Value, out var s) && s.Eliminated;

	/// <summary>
	/// The revision at which anything affecting <paramref name="team"/> last changed (its grants, its elimination);
	/// 0 for a team never touched. False for a negative team. A consumer caches derived state against it.
	/// </summary>
	public bool TryGetTeamRevision(TeamId team, out long revision)
	{
		revision = 0;
		if (team.Value < 0)
		{
			return false;
		}
		revision = _teams.TryGetValue(team.Value, out var s) ? s.Revision : 0;
		return true;
	}

	/// <summary>
	/// The team scope value for <paramref name="attribute"/>: the definition default modified by the team's
	/// grants. False for a negative or eliminated team or an unknown attribute.
	/// </summary>
	public bool TryEvaluate(TeamId team, AttributeId attribute, out float value)
	{
		value = 0f;
		if (team.Value < 0 || !_attributes.Registry.TryGet(attribute, out var def))
		{
			return false;
		}
		if (!_teams.TryGetValue(team.Value, out var state))
		{
			value = def.DefaultBase;
			return true;
		}
		if (state.Eliminated)
		{
			return false;
		}
		// A scope that holds no modifiers has no attribute state: it is the default.
		value = _attributes.Evaluate(state.Scope, attribute, out var evaluated) ? evaluated : def.DefaultBase;
		return true;
	}

	/// <summary>
	/// The entity adapter: <paramref name="entity"/>'s value in <paramref name="entities"/> (its base and own
	/// modifiers), then <paramref name="team"/>'s modifiers applied on top through the same pipeline. Precedence:
	/// entity modifiers first, then team add, then team multiply; a team override replaces the result, and the
	/// attribute's clamp applies last. Nothing is copied into the entity set, so a team grant, revoke, remap
	/// or elimination changes the next read. A negative or eliminated team contributes nothing (the entity's own
	/// value is returned). False for an unknown entity or attribute.
	/// </summary>
	public bool TryEvaluateEntity(AttributeSet entities, EntityId entity, TeamId team, AttributeId attribute, out float value)
	{
		if (team.Value < 0 || !_teams.TryGetValue(team.Value, out var state) || state.Eliminated)
		{
			return entities.Evaluate(entity, attribute, out value);
		}
		// The entity's value stays unclamped so the attribute clamp applies once, after the team's modifiers.
		if (!entities.EvaluateUnclamped(entity, attribute, out var own))
		{
			value = 0f;
			return false;
		}
		return _attributes.EvaluateOver(state.Scope, attribute, own, out value);
	}

	/// <summary>
	/// Evaluates <paramref name="attributes"/> for <paramref name="teams"/> into <paramref name="output"/>,
	/// row-major, all at the returned revision (<see cref="Revision"/>). Negative or eliminated teams write NaN
	/// and count as missing.
	/// </summary>
	public AttributeBatchResult EvaluateBatch(ReadOnlySpan<TeamId> teams, ReadOnlySpan<AttributeId> attributes, Span<float> output)
	{
		if (output.Length < teams.Length * attributes.Length)
		{
			return new AttributeBatchResult(Revision, 0, AttributeError.InvalidEntity);
		}
		foreach (var attribute in attributes)
		{
			if (!_attributes.Registry.Contains(attribute))
			{
				return new AttributeBatchResult(Revision, 0, AttributeError.UnknownAttribute);
			}
		}
		var missing = 0;
		for (var i = 0; i < teams.Length; i++)
		{
			var row = output.Slice(i * attributes.Length, attributes.Length);
			if (teams[i].Value < 0 || IsEliminated(teams[i]))
			{
				row.Fill(float.NaN);
				missing++;
				continue;
			}
			for (var j = 0; j < attributes.Length; j++)
			{
				TryEvaluate(teams[i], attributes[j], out row[j]);
			}
		}
		return new AttributeBatchResult(Revision, missing, AttributeError.None);
	}

	/// <summary>Whether the team holds the capability through any grant. False when eliminated or negative.</summary>
	public bool HasCapability(TeamId team, string capability)
	{
		if (team.Value < 0 || !_teams.TryGetValue(team.Value, out var state) || state.Eliminated)
		{
			return false;
		}
		foreach (var grant in state.Grants.Values)
		{
			foreach (var held in grant.Source.Capabilities)
			{
				if (held == capability)
				{
					return true;
				}
			}
		}
		return false;
	}

	/// <summary>The capabilities the team holds, sorted ordinally and without duplicates.</summary>
	public List<string> Capabilities(TeamId team)
	{
		var set = new SortedSet<string>(StringComparer.Ordinal);
		if (team.Value >= 0 && _teams.TryGetValue(team.Value, out var state) && !state.Eliminated)
		{
			foreach (var grant in state.Grants.Values)
			{
				foreach (var capability in grant.Source.Capabilities)
				{
					set.Add(capability);
				}
			}
		}
		return new List<string>(set);
	}
}
