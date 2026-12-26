#pragma warning disable IDE1006 // Method names are snake_case so GDScript can call them.
namespace Cohors.Gameplay;

using Godot;
using Godot.Collections;
using Cohors.Core;
using Cohors.Unlocks;

/// <summary>
/// GDScript-facing handle on <see cref="MatchRules"/> (#345): teams, alliances, defeat conditions, the
/// entities that count, death reports and the match events. The host forwards each death (for example from
/// <c>ENTITY_DESTROYED</c>) with <c>report_destroyed</c> and calls <c>commit(tick)</c> once per simulation tick;
/// a commit without deaths checks nothing.
/// Conditions (Dictionary): <c>{"type": "key_entity", "tag": "hq"}</c> (defeated when every entity tagged
/// <c>hq</c> is destroyed) or <c>{"type": "elimination"}</c> (when every registered entity is destroyed).
/// </summary>
[GlobalClass]
public partial class MatchRulesBridge : RefCounted
{
	private MatchRules _rules = new();

	/// <summary>Drops every team, entity and event: a new match.</summary>
	public void reset() => _rules = new MatchRules();

	/// <summary>False for a negative team or alliance, a taken team, an unknown condition or an ended match.</summary>
	public bool add_team(int team, int alliance, Dictionary condition)
	{
		var parsed = ParseCondition(condition);
		return parsed != null && _rules.AddTeam(new TeamId(team), alliance, parsed);
	}

	/// <summary>Counts <paramref name="entity"/> for <paramref name="team"/> with its tags. False for an invalid or registered entity or an unknown team.</summary>
	public bool add_entity(long entity, int team, string[] tags) =>
		_rules.AddEntity(EntityId.FromGodot(entity), new TeamId(team), tags);

	/// <summary>Stages a death for the next <c>commit</c>. False for an unknown or already destroyed entity.</summary>
	public bool report_destroyed(long entity) => _rules.ReportDestroyed(EntityId.FromGodot(entity));

	/// <summary>Stages that a downed entity does not count (#455): it counts as lost until <c>report_rescued</c>. False for an unknown or destroyed entity.</summary>
	public bool report_downed(long entity) => _rules.ReportDowned(EntityId.FromGodot(entity));

	/// <summary>Stages that a downed entity is back and counts again (#455). False for an unknown or destroyed entity.</summary>
	public bool report_rescued(long entity) => _rules.ReportRescued(EntityId.FromGodot(entity));

	/// <summary>Applies the staged deaths and checks the teams that lost an entity. True when this commit ended the match.</summary>
	public bool commit(long tick) => _rules.Commit(tick);

	public bool is_ended() => _rules.IsEnded;

	public bool is_draw() => _rules.Result?.IsDraw ?? false;

	public bool is_defeated(int team) => _rules.IsDefeated(new TeamId(team));

	public int get_alliance(int team) => _rules.AllianceOf(new TeamId(team));

	/// <summary>The winning teams in ascending order; empty while the match runs and for a draw.</summary>
	public int[] get_winners() => Winners(_rules.Result);

	/// <summary>The winning alliance, or -1 while the match runs and for a draw.</summary>
	public int get_winning_alliance() => _rules.Result?.Alliance ?? MatchRules.NoAlliance;

	/// <summary>Live registered entities of the team.</summary>
	public int get_alive(int team) => _rules.Alive(new TeamId(team));

	/// <summary>Live registered entities of the team that carry <paramref name="tag"/>.</summary>
	public int get_alive_tagged(int team, string tag) => _rules.Alive(new TeamId(team), tag ?? "");

	/// <summary>
	/// Returns and clears the buffered events, one Dictionary each with <c>type</c> and <c>tick</c>:
	/// <c>team_defeated</c> (<c>team</c>), in ascending team order per tick, then at most one <c>match_ended</c>
	/// (<c>winners</c>, <c>alliance</c>, <c>draw</c>).
	/// </summary>
	public Array<Dictionary> drain_events()
	{
		var events = new Array<Dictionary>();
		foreach (var e in _rules.DefeatedEvents)
		{
			events.Add(new Dictionary { { "type", "team_defeated" }, { "team", e.Team.Value }, { "tick", e.Tick } });
		}
		foreach (var e in _rules.EndedEvents)
		{
			events.Add(new Dictionary { { "type", "match_ended" }, { "tick", e.Tick }, { "winners", Winners(e) }, { "alliance", e.Alliance }, { "draw", e.IsDraw } });
		}
		_rules.ClearEvents();
		return events;
	}

	private static int[] Winners(MatchEnded? result)
	{
		if (result == null)
		{
			return System.Array.Empty<int>();
		}
		var winners = new int[result.Winners.Count];
		for (var i = 0; i < winners.Length; i++)
		{
			winners[i] = result.Winners[i].Value;
		}
		return winners;
	}

	private static IDefeatCondition? ParseCondition(Dictionary? d)
	{
		if (d == null || !d.TryGetValue("type", out var type) || type.VariantType != Variant.Type.String && type.VariantType != Variant.Type.StringName)
		{
			return null;
		}
		switch (type.AsString())
		{
			case "elimination":
				return AllEntitiesDestroyed.Instance;
			case "key_entity":
				if (!d.TryGetValue("tag", out var tag) || tag.VariantType != Variant.Type.String && tag.VariantType != Variant.Type.StringName)
				{
					return null;
				}
				var name = tag.AsString();
				return string.IsNullOrEmpty(name) ? null : new KeyEntitiesDestroyed(name);
			default:
				return null;
		}
	}
}
