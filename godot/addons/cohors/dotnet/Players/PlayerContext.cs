namespace RTSFramework.Players;

using System;
using System.Collections.Generic;
using RTSFramework.Attributes;
using RTSFramework.Core;

/// <summary>
/// Player- and team-scoped modifiers and strategic capability slots (M10-04). The state is keyed by a stable
/// <see cref="PlayerId"/> and a team (<c>ushort</c>, the same type <c>EntityStorage.Team</c> uses); it is not an
/// entity and never needs a scene node.
///
/// Modifiers reuse the M10-01 pipeline: the context owns one <see cref="AttributeSet"/> whose "entities" are
/// synthetic scope IDs (a player, or a team), so base, add, multiply, override, clamp and revisions are the
/// attribute system's. Values are read at query time (<see cref="TryEvaluate"/>), never copied into entities.
///
/// Changes are staged (<c>Stage*</c>) and applied by <see cref="Commit"/> at the tick boundary, in this order:
/// (1) modifiers whose <c>ExpiresAtTick</c> has come, (2) the staged changes in staging order, (3) the sweep of
/// team scopes with no active player left. Reads between commits see the last committed state. Every commit that
/// changed something bumps <see cref="Revision"/> once; <see cref="TryGetPlayerRevision"/> tells a consumer
/// whether anything affecting one player (its own grants, its team's grants, its team, its status) changed.
///
/// Lifecycle: a <b>team change</b> moves the player's own grants with the player and swaps the team scope it sees.
/// <b>Elimination</b> removes every grant, modifier and capability of the player and refuses later changes;
/// <b>leave</b> also deletes the record. Revoking a grant removes its modifiers and capabilities together; a
/// capability held through several grants stays until the last is revoked. A team scope disappears, with its
/// grants, when no active player is on the team. Not thread-safe: the simulation tick owns it.
/// </summary>
public sealed class PlayerContext
{
	private const ulong PlayerSourceTag = 1UL << 62;
	private const ulong TeamSourceTag = 2UL << 62;

	private sealed class Grant
	{
		public ModifierId[] Modifiers = Array.Empty<ModifierId>();
		public string[] Capabilities = Array.Empty<string>();
	}

	private sealed class Scope
	{
		public readonly EntityId Id;
		public readonly SortedDictionary<uint, Grant> Grants = new();
		public bool HasExpiring;

		public Scope(EntityId id) => Id = id;
	}

	private sealed class Player
	{
		public ushort Team;
		public PlayerStatus Status;
		public long Revision;
		public readonly Scope Scope;

		public Player(uint id, ushort team)
		{
			Team = team;
			Scope = new Scope(new EntityId(id, 1));
		}
	}

	private struct Staged
	{
		public PlayerCommandKind Kind;
		public PlayerId Player;
		public ushort Team;
		public uint Key;
		public PlayerGrant? Grant;
		public string? Capability;
		public long Payload;
	}

	private readonly AttributeSet _attributes;
	private readonly IStrategicExecutor? _executor;
	private readonly SortedDictionary<uint, Player> _players = new();
	private readonly SortedDictionary<ushort, Scope> _teams = new();
	private readonly List<Staged> _staged = new();
	private readonly List<PlayerCommandResult> _results = new();
	private readonly HashSet<uint> _touched = new();

	public PlayerContext(AttributeRegistry registry, IStrategicExecutor? executor = null)
	{
		_attributes = new AttributeSet(registry);
		_executor = executor;
	}

	/// <summary>Increases by one for every <see cref="Commit"/> that changed any state. Reads never change it.</summary>
	public long Revision { get; private set; }

	/// <summary>The tick of the last <see cref="Commit"/>, or -1.</summary>
	public long Tick { get; private set; } = -1;

	public int PlayerCount => _players.Count;

	public int PendingCount => _staged.Count;

	/// <summary>Live modifiers in the underlying attribute set: zero when nothing is granted, so tests can prove no orphan state.</summary>
	public int ModifierCount => _attributes.ModifierCount;

	/// <summary>Team scopes alive (teams with at least one active player and a grant).</summary>
	public int TeamScopeCount => _teams.Count;

	// ---- staging ------------------------------------------------------------------------------

	public void StageJoin(PlayerId player, ushort team) => Add(PlayerCommandKind.Join, player, team);

	/// <summary>Removes the player and everything it holds.</summary>
	public void StageLeave(PlayerId player) => Add(PlayerCommandKind.Leave, player);

	/// <summary>Takes the player out of the match: its grants and capabilities are removed, the record stays.</summary>
	public void StageEliminate(PlayerId player) => Add(PlayerCommandKind.Eliminate, player);

	public void StageSetTeam(PlayerId player, ushort team) => Add(PlayerCommandKind.SetTeam, player, team);

	/// <summary>Grants a player a bundle under <paramref name="key"/>, unique per player.</summary>
	public void StageGrant(PlayerId player, uint key, PlayerGrant grant) => Add(PlayerCommandKind.Grant, player, key: key, grant: grant);

	public void StageRevoke(PlayerId player, uint key) => Add(PlayerCommandKind.Revoke, player, key: key);

	/// <summary>Grants a bundle to every active player of <paramref name="team"/>, present and future members alike.</summary>
	public void StageTeamGrant(ushort team, uint key, PlayerGrant grant) => Add(PlayerCommandKind.TeamGrant, PlayerId.None, team, key, grant);

	public void StageTeamRevoke(ushort team, uint key) => Add(PlayerCommandKind.TeamRevoke, PlayerId.None, team, key);

	/// <summary>Requests a strategic activation; the executor runs it at the next <see cref="Commit"/>, after earlier staged changes.</summary>
	public void StageActivate(PlayerId player, string capability, long payload = 0) =>
		Add(PlayerCommandKind.Activate, player, capability: capability, payload: payload);

	private void Add(PlayerCommandKind kind, PlayerId player, ushort team = 0, uint key = 0, PlayerGrant? grant = null, string? capability = null, long payload = 0) =>
		_staged.Add(new Staged { Kind = kind, Player = player, Team = team, Key = key, Grant = grant, Capability = capability, Payload = payload });

	// ---- the tick boundary --------------------------------------------------------------------

	/// <summary>
	/// Applies the tick boundary for <paramref name="tick"/> and returns one result per staged change, in staging
	/// order. The list is reused: copy it to keep it past the next call.
	/// </summary>
	public IReadOnlyList<PlayerCommandResult> Commit(long tick)
	{
		_results.Clear();
		_touched.Clear();
		Tick = tick;
		var changed = ExpireDue(tick);
		for (var i = 0; i < _staged.Count; i++)
		{
			var s = _staged[i];
			var (error, detail) = Apply(s, tick);
			_results.Add(new PlayerCommandResult(tick, s.Kind, s.Player, s.Team, error, detail));
			changed |= error == PlayerError.None && s.Kind != PlayerCommandKind.Activate;
		}
		_staged.Clear();
		changed |= SweepTeams();
		if (changed)
		{
			Revision++;
			foreach (var id in _touched)
			{
				if (_players.TryGetValue(id, out var p))
				{
					p.Revision = Revision;
				}
			}
		}
		return _results;
	}

	private bool ExpireDue(long tick)
	{
		var before = new List<(Scope Scope, ushort Team, bool IsTeam, uint Player, int Count)>();
		foreach (var (id, p) in _players)
		{
			if (p.Scope.HasExpiring)
			{
				before.Add((p.Scope, 0, false, id, _attributes.ModifiersOf(p.Scope.Id).Count));
			}
		}
		foreach (var (team, scope) in _teams)
		{
			if (scope.HasExpiring)
			{
				before.Add((scope, team, true, 0, _attributes.ModifiersOf(scope.Id).Count));
			}
		}
		if (before.Count == 0 || _attributes.ExpireDue(tick) == 0)
		{
			return false;
		}
		var changed = false;
		foreach (var (scope, team, isTeam, player, count) in before)
		{
			if (_attributes.ModifiersOf(scope.Id).Count == count)
			{
				continue;
			}
			changed = true;
			if (isTeam)
			{
				TouchTeam(team);
			}
			else
			{
				_touched.Add(player);
			}
		}
		return changed;
	}

	private (PlayerError, string) Apply(in Staged s, long tick)
	{
		switch (s.Kind)
		{
			case PlayerCommandKind.Join:
				if (!s.Player.IsValid)
				{
					return (PlayerError.InvalidPlayer, "");
				}
				if (_players.ContainsKey(s.Player.Value))
				{
					return (PlayerError.PlayerExists, "");
				}
				_players[s.Player.Value] = new Player(s.Player.Value, s.Team);
				_touched.Add(s.Player.Value);
				return (PlayerError.None, "");
			case PlayerCommandKind.Leave:
				if (!TryPlayer(s.Player, out var leaving))
				{
					return (PlayerError.UnknownPlayer, "");
				}
				DropPlayerState(leaving);
				_players.Remove(s.Player.Value);
				return (PlayerError.None, "");
			case PlayerCommandKind.Eliminate:
				if (!TryPlayer(s.Player, out var eliminated))
				{
					return (PlayerError.UnknownPlayer, "");
				}
				if (eliminated.Status == PlayerStatus.Eliminated)
				{
					return (PlayerError.PlayerEliminated, "");
				}
				DropPlayerState(eliminated);
				eliminated.Status = PlayerStatus.Eliminated;
				_touched.Add(s.Player.Value);
				return (PlayerError.None, "");
			case PlayerCommandKind.SetTeam:
				if (!TryActive(s.Player, out var mover, out var error))
				{
					return (error, "");
				}
				mover.Team = s.Team;
				_touched.Add(s.Player.Value);
				return (PlayerError.None, "");
			case PlayerCommandKind.Grant:
				if (!TryActive(s.Player, out var holder, out error))
				{
					return (error, "");
				}
				error = AddGrant(holder.Scope, PlayerSourceTag | ((ulong)s.Player.Value << 32), s.Key, s.Grant, out var detail);
				if (error == PlayerError.None)
				{
					_touched.Add(s.Player.Value);
				}
				return (error, detail);
			case PlayerCommandKind.Revoke:
				if (!TryActive(s.Player, out var revoked, out error))
				{
					return (error, "");
				}
				if (!RemoveGrant(revoked.Scope, s.Key))
				{
					return (PlayerError.UnknownGrant, "");
				}
				_touched.Add(s.Player.Value);
				return (PlayerError.None, "");
			case PlayerCommandKind.TeamGrant:
				if (!HasActiveMember(s.Team))
				{
					return (PlayerError.UnknownTeam, "");
				}
				if (!_teams.TryGetValue(s.Team, out var teamScope))
				{
					teamScope = new Scope(new EntityId(s.Team, 2));
					_teams[s.Team] = teamScope;
				}
				error = AddGrant(teamScope, TeamSourceTag | ((ulong)s.Team << 32), s.Key, s.Grant, out detail);
				if (error == PlayerError.None)
				{
					TouchTeam(s.Team);
				}
				return (error, detail);
			case PlayerCommandKind.TeamRevoke:
				if (!_teams.TryGetValue(s.Team, out var teamHeld) || !RemoveGrant(teamHeld, s.Key))
				{
					return (PlayerError.UnknownGrant, "");
				}
				TouchTeam(s.Team);
				return (PlayerError.None, "");
			case PlayerCommandKind.Activate:
				if (!TryActive(s.Player, out var caster, out error))
				{
					return (error, "");
				}
				if (s.Capability == null || !HasCapability(s.Player, s.Capability))
				{
					return (PlayerError.CapabilityNotHeld, s.Capability ?? "");
				}
				if (_executor == null)
				{
					return (PlayerError.NoExecutor, "");
				}
				return _executor.TryExecute(new StrategicActivation(tick, s.Player, caster.Team, s.Capability, s.Payload), out var reason)
					? (PlayerError.None, "")
					: (PlayerError.ExecutorRefused, reason);
			default:
				return (PlayerError.InvalidPlayer, "");
		}
	}

	private PlayerError AddGrant(Scope scope, ulong sourceBase, uint key, PlayerGrant? grant, out string detail)
	{
		detail = "";
		if (grant == null)
		{
			return PlayerError.InvalidGrant;
		}
		if (scope.Grants.ContainsKey(key))
		{
			return PlayerError.DuplicateGrant;
		}
		foreach (var capability in grant.Capabilities)
		{
			if (string.IsNullOrEmpty(capability))
			{
				detail = "empty capability";
				return PlayerError.InvalidGrant;
			}
		}
		var specs = new ModifierSpec[grant.Modifiers.Count];
		var source = ModifierSource.FromOwner(sourceBase | key);
		var expiring = false;
		for (var i = 0; i < specs.Length; i++)
		{
			var m = grant.Modifiers[i];
			specs[i] = new ModifierSpec(scope.Id, m.Attribute, m.Op, m.Value, source, m.Priority, m.ExpiresAtTick);
			expiring |= m.ExpiresAtTick != ModifierSpec.NoExpiry;
		}
		var ids = new ModifierId[specs.Length];
		var result = _attributes.AddModifiers(specs, ids, out var failed);
		if (result != AttributeError.None)
		{
			detail = $"modifier {failed}: {result}";
			return PlayerError.InvalidGrant;
		}
		scope.Grants[key] = new Grant { Modifiers = ids, Capabilities = new List<string>(grant.Capabilities).ToArray() };
		scope.HasExpiring |= expiring;
		return PlayerError.None;
	}

	private bool RemoveGrant(Scope scope, uint key)
	{
		if (!scope.Grants.TryGetValue(key, out var grant))
		{
			return false;
		}
		_attributes.RemoveModifiers(grant.Modifiers);
		scope.Grants.Remove(key);
		return true;
	}

	/// <summary>Removes the player's scope entirely: modifiers, grants, capabilities.</summary>
	private void DropPlayerState(Player player)
	{
		_attributes.RemoveEntity(player.Scope.Id);
		player.Scope.Grants.Clear();
		player.Scope.HasExpiring = false;
		_touched.Add(player.Scope.Id.Index);
	}

	/// <summary>Drops team scopes without an active member. Returns whether any went.</summary>
	private bool SweepTeams()
	{
		List<ushort>? gone = null;
		foreach (var (team, _) in _teams)
		{
			if (!HasActiveMember(team))
			{
				(gone ??= new()).Add(team);
			}
		}
		if (gone == null)
		{
			return false;
		}
		foreach (var team in gone)
		{
			_attributes.RemoveEntity(_teams[team].Id);
			_teams.Remove(team);
		}
		return true;
	}

	private void TouchTeam(ushort team)
	{
		foreach (var (id, p) in _players)
		{
			if (p.Team == team && p.Status == PlayerStatus.Active)
			{
				_touched.Add(id);
			}
		}
	}

	private bool HasActiveMember(ushort team)
	{
		foreach (var (_, p) in _players)
		{
			if (p.Team == team && p.Status == PlayerStatus.Active)
			{
				return true;
			}
		}
		return false;
	}

	private bool TryPlayer(PlayerId id, out Player player)
	{
		player = null!;
		return id.IsValid && _players.TryGetValue(id.Value, out player!);
	}

	private bool TryActive(PlayerId id, out Player player, out PlayerError error)
	{
		error = PlayerError.None;
		if (!TryPlayer(id, out player))
		{
			error = PlayerError.UnknownPlayer;
			return false;
		}
		if (player.Status != PlayerStatus.Active)
		{
			error = PlayerError.PlayerEliminated;
			return false;
		}
		return true;
	}

	// ---- queries ------------------------------------------------------------------------------

	public bool Contains(PlayerId player) => TryPlayer(player, out _);

	public bool IsActive(PlayerId player) => TryPlayer(player, out var p) && p.Status == PlayerStatus.Active;

	public bool TryGetStatus(PlayerId player, out PlayerStatus status)
	{
		status = PlayerStatus.Eliminated;
		if (!TryPlayer(player, out var p))
		{
			return false;
		}
		status = p.Status;
		return true;
	}

	public bool TryGetTeam(PlayerId player, out ushort team)
	{
		team = 0;
		if (!TryPlayer(player, out var p))
		{
			return false;
		}
		team = p.Team;
		return true;
	}

	/// <summary>Player IDs in ascending order.</summary>
	public List<PlayerId> Players()
	{
		var list = new List<PlayerId>(_players.Count);
		foreach (var id in _players.Keys)
		{
			list.Add(new PlayerId(id));
		}
		return list;
	}

	/// <summary>
	/// The revision at which anything affecting <paramref name="player"/> last changed: its own grants, its team's
	/// grants, its team, its status. A consumer caches derived state with this value and recomputes when it moves.
	/// </summary>
	public bool TryGetPlayerRevision(PlayerId player, out long revision)
	{
		revision = 0;
		if (!TryPlayer(player, out var p))
		{
			return false;
		}
		revision = p.Revision;
		return true;
	}

	/// <summary>
	/// The player's own scope value for <paramref name="attribute"/>: the definition default modified by the
	/// player's grants. False for an unknown or eliminated player or an unknown attribute. Team grants are a
	/// separate scope (<see cref="TryEvaluateTeam"/>): the context never merges scopes, the consumer's adapter
	/// decides how a player value, a team value and an entity value combine.
	/// </summary>
	public bool TryEvaluate(PlayerId player, AttributeId attribute, out float value)
	{
		value = 0f;
		return TryPlayer(player, out var p) && p.Status == PlayerStatus.Active && TryEvaluateScope(p.Scope.Id, attribute, out value);
	}

	/// <summary>The team scope value: default modified by the team's grants. False when no active player is on the team.</summary>
	public bool TryEvaluateTeam(ushort team, AttributeId attribute, out float value)
	{
		value = 0f;
		return HasActiveMember(team) && TryEvaluateScope(new EntityId(team, 2), attribute, out value);
	}

	private bool TryEvaluateScope(EntityId scope, AttributeId attribute, out float value)
	{
		value = 0f;
		if (!_attributes.Registry.TryGet(attribute, out var def))
		{
			return false;
		}
		// A scope that holds no modifiers has no attribute state: it is the default.
		value = _attributes.Evaluate(scope, attribute, out var evaluated) ? evaluated : def.DefaultBase;
		return true;
	}

	/// <summary>
	/// Evaluates <paramref name="attributes"/> for <paramref name="players"/> into <paramref name="output"/>,
	/// row-major, all at the returned revision (<see cref="Revision"/>). Unknown or eliminated players write NaN
	/// and count as missing.
	/// </summary>
	public AttributeBatchResult EvaluateBatch(ReadOnlySpan<PlayerId> players, ReadOnlySpan<AttributeId> attributes, Span<float> output)
	{
		if (output.Length < players.Length * attributes.Length)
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
		for (var i = 0; i < players.Length; i++)
		{
			var row = output.Slice(i * attributes.Length, attributes.Length);
			if (!IsActive(players[i]))
			{
				row.Fill(float.NaN);
				missing++;
				continue;
			}
			for (var j = 0; j < attributes.Length; j++)
			{
				TryEvaluate(players[i], attributes[j], out row[j]);
			}
		}
		return new AttributeBatchResult(Revision, missing, AttributeError.None);
	}

	/// <summary>Whether the player holds the capability through its own grants or its team's. False when eliminated.</summary>
	public bool HasCapability(PlayerId player, string capability)
	{
		if (!TryActive(player, out var p, out _))
		{
			return false;
		}
		return ScopeHolds(p.Scope, capability) || (_teams.TryGetValue(p.Team, out var team) && ScopeHolds(team, capability));
	}

	/// <summary>The capabilities the player holds, sorted ordinally and without duplicates.</summary>
	public List<string> Capabilities(PlayerId player)
	{
		var set = new SortedSet<string>(StringComparer.Ordinal);
		if (TryActive(player, out var p, out _))
		{
			Collect(p.Scope, set);
			if (_teams.TryGetValue(p.Team, out var team))
			{
				Collect(team, set);
			}
		}
		return new List<string>(set);
	}

	private static bool ScopeHolds(Scope scope, string capability)
	{
		foreach (var grant in scope.Grants.Values)
		{
			if (Array.IndexOf(grant.Capabilities, capability) >= 0)
			{
				return true;
			}
		}
		return false;
	}

	private static void Collect(Scope scope, SortedSet<string> into)
	{
		foreach (var grant in scope.Grants.Values)
		{
			foreach (var capability in grant.Capabilities)
			{
				into.Add(capability);
			}
		}
	}
}
