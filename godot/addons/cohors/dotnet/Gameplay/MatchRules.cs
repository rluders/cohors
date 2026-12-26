namespace Cohors.Gameplay;

using System;
using System.Collections.Generic;
using Cohors.Core;
using Cohors.Unlocks;

/// <summary>
/// What a defeat condition reads about one team: its registered entities, live and lost, in total and by
/// tag. Counts include only entities registered with <see cref="MatchRules.AddEntity"/>. An entity reported downed
/// (<see cref="MatchRules.ReportDowned"/>, #455) counts as lost until it is reported rescued.
/// </summary>
public interface IMatchForces
{
	/// <summary>Registered entities of <paramref name="team"/> not yet reported destroyed (nor downed).</summary>
	int Alive(TeamId team);

	/// <summary>Registered entities of <paramref name="team"/> reported destroyed (or downed and not rescued).</summary>
	int Lost(TeamId team);

	/// <summary>Live registered entities of <paramref name="team"/> that carry <paramref name="tag"/>.</summary>
	int Alive(TeamId team, string tag);

	/// <summary>Destroyed registered entities of <paramref name="team"/> that carried <paramref name="tag"/>.</summary>
	int Lost(TeamId team, string tag);
}

/// <summary>
/// Decides whether a team is defeated. <see cref="MatchRules"/> calls it only at a <see cref="MatchRules.Commit"/>
/// in which the team lost an entity, never every frame, so it must depend on <paramref name="forces"/> alone
/// (no clock, no randomness) for replays to repeat.
/// </summary>
public interface IDefeatCondition
{
	bool IsDefeated(TeamId team, IMatchForces forces);
}

/// <summary>
/// Defeated once every key entity (tagged <see cref="Tag"/>) is destroyed, for example the headquarters. A team
/// that never registered a key entity is never defeated by this condition.
/// </summary>
public sealed class KeyEntitiesDestroyed : IDefeatCondition
{
	public KeyEntitiesDestroyed(string tag)
	{
		if (string.IsNullOrEmpty(tag))
		{
			throw new ArgumentException("A key entity tag is required.", nameof(tag));
		}
		Tag = tag;
	}

	public string Tag { get; }

	public bool IsDefeated(TeamId team, IMatchForces forces) => forces.Lost(team, Tag) > 0 && forces.Alive(team, Tag) == 0;
}

/// <summary>Defeated once every registered entity of the team is destroyed (elimination).</summary>
public sealed class AllEntitiesDestroyed : IDefeatCondition
{
	public static readonly AllEntitiesDestroyed Instance = new();

	public bool IsDefeated(TeamId team, IMatchForces forces) => forces.Lost(team) > 0 && forces.Alive(team) == 0;
}

/// <summary>A team lost the match at <see cref="Tick"/>.</summary>
public readonly record struct TeamDefeated(TeamId Team, long Tick);

/// <summary>
/// The match is over. <see cref="Winners"/> are every team of the winning alliance in ascending order,
/// including allies defeated earlier; it is empty and <see cref="Alliance"/> is <see cref="MatchRules.NoAlliance"/>
/// for a draw (the last standing alliances were all defeated on the same tick).
/// </summary>
public sealed record MatchEnded(IReadOnlyList<TeamId> Winners, int Alliance, long Tick)
{
	public bool IsDraw => Winners.Count == 0;
}

/// <summary>
/// Match state for a skirmish (#345): teams in alliances, one <see cref="IDefeatCondition"/> per team, and the
/// end of the match when one alliance is left.
///
/// The host registers the teams and the entities that count (<see cref="AddEntity"/>, with tags such as
/// <c>hq</c>) and reports each death with <see cref="ReportDestroyed"/>. Deaths are staged and applied by
/// <see cref="Commit"/> at the tick boundary: (1) every downed and rescued report (#455, <see cref="ReportDowned"/>)
/// and every death of the tick, then (2) the defeat condition of each
/// standing team that lost an entity, in ascending team order, then (3) the match end. A commit without deaths
/// checks nothing. Because the whole tick is applied before any check, two alliances that fall on the same tick
/// end the match as a draw. Results depend only on the calls, never on their order inside a tick, so a replay
/// repeats them.
///
/// The match can end only after two alliances were registered. Events are buffered until <see cref="ClearEvents"/>.
/// Not thread-safe: the simulation tick owns it.
/// </summary>
public sealed class MatchRules : IMatchForces
{
	public const int NoAlliance = -1;

	private sealed class Team
	{
		public int Alliance;
		public IDefeatCondition Condition = null!;
		public bool Defeated;
		public int Alive;
		public int Lost;
		public readonly Dictionary<string, (int Alive, int Lost)> Tags = new(StringComparer.Ordinal);
	}

	private sealed class Entity
	{
		public TeamId Team;
		public string[] Tags = Array.Empty<string>();
		public bool Destroyed;
		// Downed and not counting (#455): already counted as lost.
		public bool Out;
	}

	private readonly SortedDictionary<int, Team> _teams = new();
	private readonly Dictionary<EntityId, Entity> _entities = new();
	// Order inside a tick does not matter: every death is applied before any team is checked.
	private readonly HashSet<EntityId> _staged = new();
	// Downed (true) or rescued (false) reports of the tick (#455); the last report of an entity in a tick wins.
	private readonly SortedDictionary<ulong, bool> _outStaged = new();
	private readonly SortedSet<int> _dirty = new();
	private readonly List<TeamDefeated> _defeated = new();
	private readonly List<MatchEnded> _ended = new();

	public int TeamCount => _teams.Count;

	public int PendingCount => _staged.Count;

	/// <summary>Null while the match runs.</summary>
	public MatchEnded? Result { get; private set; }

	public bool IsEnded => Result != null;

	public IReadOnlyList<TeamDefeated> DefeatedEvents => _defeated;

	/// <summary>At most one event: the match ends once.</summary>
	public IReadOnlyList<MatchEnded> EndedEvents => _ended;

	/// <summary>
	/// Registers <paramref name="team"/> in <paramref name="alliance"/> (any non-negative number; teams that share it
	/// win together). False for a negative team or alliance, a taken team, a null condition or an ended match.
	/// </summary>
	public bool AddTeam(TeamId team, int alliance, IDefeatCondition condition)
	{
		if (team.Value < 0 || alliance < 0 || condition == null || IsEnded || _teams.ContainsKey(team.Value))
		{
			return false;
		}
		_teams.Add(team.Value, new Team { Alliance = alliance, Condition = condition });
		return true;
	}

	public bool HasTeam(TeamId team) => _teams.ContainsKey(team.Value);

	/// <summary>The team's alliance, or <see cref="NoAlliance"/> for an unknown team.</summary>
	public int AllianceOf(TeamId team) => _teams.TryGetValue(team.Value, out var t) ? t.Alliance : NoAlliance;

	public bool IsDefeated(TeamId team) => _teams.TryGetValue(team.Value, out var t) && t.Defeated;

	/// <summary>Registered teams in ascending order.</summary>
	public IEnumerable<TeamId> Teams()
	{
		foreach (var key in _teams.Keys)
		{
			yield return new TeamId(key);
		}
	}

	/// <summary>
	/// Counts <paramref name="entity"/> for its team. False for an invalid or already registered entity or an unknown
	/// team. Empty and repeated tags are ignored.
	/// </summary>
	public bool AddEntity(EntityId entity, TeamId team, IEnumerable<string>? tags = null)
	{
		if (!entity.IsValid || _entities.ContainsKey(entity) || !_teams.TryGetValue(team.Value, out var state))
		{
			return false;
		}
		var unique = new SortedSet<string>(StringComparer.Ordinal);
		if (tags != null)
		{
			foreach (var tag in tags)
			{
				if (!string.IsNullOrEmpty(tag))
				{
					unique.Add(tag);
				}
			}
		}
		var record = new Entity { Team = team, Tags = new string[unique.Count] };
		unique.CopyTo(record.Tags);
		_entities.Add(entity, record);
		state.Alive++;
		foreach (var tag in record.Tags)
		{
			state.Tags.TryGetValue(tag, out var counts);
			state.Tags[tag] = (counts.Alive + 1, counts.Lost);
		}
		return true;
	}

	public bool HasEntity(EntityId entity) => _entities.ContainsKey(entity);

	/// <summary>
	/// Stages the death of a registered entity for the next <see cref="Commit"/>. False, changing nothing, for an
	/// unknown or already destroyed entity; a second report in the same tick is ignored the same way.
	/// </summary>
	public bool ReportDestroyed(EntityId entity)
	{
		if (!_entities.TryGetValue(entity, out var record) || record.Destroyed)
		{
			return false;
		}
		return _staged.Add(entity);
	}

	/// <summary>
	/// Stages that a registered entity is down and does not count (#455): from the next <see cref="Commit"/> it counts as
	/// lost, so defeat conditions see it gone, until <see cref="ReportRescued"/>. Its later destruction changes no count.
	/// False for an unknown or destroyed entity.
	/// </summary>
	public bool ReportDowned(EntityId entity) => StageOut(entity, true);

	/// <summary>Stages that a downed entity is back (#455): it counts as alive again. False for an unknown or destroyed entity.</summary>
	public bool ReportRescued(EntityId entity) => StageOut(entity, false);

	/// <summary>
	/// Applies the tick boundary for <paramref name="tick"/>: staged downed and rescued reports, staged deaths, the
	/// defeat checks of the teams that lost an entity, and the match end. Returns true when this commit ended the match.
	/// </summary>
	public bool Commit(long tick)
	{
		if (_staged.Count == 0 && _outStaged.Count == 0)
		{
			return false;
		}
		_dirty.Clear();
		foreach (var (packed, isOut) in _outStaged)
		{
			var record = _entities[EntityId.FromPacked(packed)];
			if (record.Destroyed || record.Out == isOut)
			{
				continue;
			}
			record.Out = isOut;
			Count(record, isOut ? -1 : 1);
			if (isOut)
			{
				_dirty.Add(record.Team.Value);
			}
		}
		_outStaged.Clear();
		foreach (var id in _staged)
		{
			var record = _entities[id];
			record.Destroyed = true;
			if (record.Out)
			{
				continue; // counted as lost when it went down
			}
			Count(record, -1);
			_dirty.Add(record.Team.Value);
		}
		_staged.Clear();
		if (IsEnded)
		{
			return false;
		}
		var any = false;
		foreach (var key in _dirty)
		{
			var team = _teams[key];
			if (!team.Defeated && team.Condition.IsDefeated(new TeamId(key), this))
			{
				team.Defeated = true;
				_defeated.Add(new TeamDefeated(new TeamId(key), tick));
				any = true;
			}
		}
		return any && TryEnd(tick);
	}

	/// <summary>Drops the buffered events; the state (<see cref="Result"/>, defeats) is kept.</summary>
	public void ClearEvents()
	{
		_defeated.Clear();
		_ended.Clear();
	}

	private bool StageOut(EntityId entity, bool isOut)
	{
		if (!_entities.TryGetValue(entity, out var record) || record.Destroyed)
		{
			return false;
		}
		_outStaged[entity.Packed] = isOut;
		return true;
	}

	// Moves one entity between alive (+1) and lost (-1), in total and per tag.
	private void Count(Entity record, int alive)
	{
		var team = _teams[record.Team.Value];
		team.Alive += alive;
		team.Lost -= alive;
		foreach (var tag in record.Tags)
		{
			var counts = team.Tags[tag];
			team.Tags[tag] = (counts.Alive + alive, counts.Lost - alive);
		}
	}

	// ---- IMatchForces -------------------------------------------------------------------------

	public int Alive(TeamId team) => _teams.TryGetValue(team.Value, out var t) ? t.Alive : 0;

	public int Lost(TeamId team) => _teams.TryGetValue(team.Value, out var t) ? t.Lost : 0;

	public int Alive(TeamId team, string tag) =>
		_teams.TryGetValue(team.Value, out var t) && t.Tags.TryGetValue(tag, out var c) ? c.Alive : 0;

	public int Lost(TeamId team, string tag) =>
		_teams.TryGetValue(team.Value, out var t) && t.Tags.TryGetValue(tag, out var c) ? c.Lost : 0;

	// ---- match end ------------------------------------------------------------------------------

	private bool TryEnd(long tick)
	{
		var alliances = new SortedSet<int>();
		var standing = new SortedSet<int>();
		foreach (var team in _teams.Values)
		{
			alliances.Add(team.Alliance);
			if (!team.Defeated)
			{
				standing.Add(team.Alliance);
			}
		}
		if (alliances.Count < 2 || standing.Count > 1)
		{
			return false;
		}
		var winners = new List<TeamId>();
		var alliance = NoAlliance;
		if (standing.Count == 1)
		{
			alliance = standing.Min;
			foreach (var (key, team) in _teams)
			{
				if (team.Alliance == alliance)
				{
					winners.Add(new TeamId(key));
				}
			}
		}
		Result = new MatchEnded(winners.AsReadOnly(), alliance, tick);
		_ended.Add(Result);
		return true;
	}
}
