#pragma warning disable IDE1006 // Method and signal names are snake_case so GDScript can use them.
namespace Cohors.Upgrades;

using System;
using System.Collections.Generic;
using System.Text;
using Godot;
using Godot.Collections;
using Cohors.Attributes;
using Cohors.Core;
using Cohors.Economy;
using Cohors.Requirements;
using Cohors.Unlocks;

/// <summary>
/// The Godot face of <see cref="UpgradeSystem"/> (M10-07, #444): researched upgrades for a GDScript game, per team.
/// <para>
/// Set up: <see cref="configure"/> with the <see cref="AttributeBridge"/> the modifiers go into and the
/// <see cref="EconomyModule"/> whose team stocks (<c>create_team_stock</c>) pay; optionally
/// <see cref="use_requirements"/>; then <see cref="define"/> each upgrade from an <see cref="UpgradeData"/> or a
/// Dictionary with the same keys. The game tells the module which entities each team has
/// (<see cref="add_entity"/> / <see cref="remove_entity"/>): an upgrade lands on them, and an entity added later gets
/// everything its team already owns in that one call.
/// </para>
/// <para>
/// Use: <see cref="submit"/> stages a request (from a research item's <c>ProductionComponent.item_completed</c>, a
/// button...), <see cref="submit_paid"/> one whose cost was already charged (research charged when it was queued,
/// #480); <see cref="step"/> on the game's tick commits the staged requests in order, each one a transaction:
/// check, pay from the team's stock, install the modifiers on the team's entities, or change nothing. The signals
/// follow, in request order, after the whole step has committed: <c>upgrade_applied</c>, <c>upgrade_refused</c> (with
/// the status, e.g. <c>already_applied</c>, <c>unaffordable</c>, <c>prerequisite_failed</c>) and <c>upgrade_revoked</c>.
/// </para>
/// Setup calls (<see cref="configure"/>, <see cref="use_requirements"/>, <see cref="define"/>) are refused once
/// <see cref="step"/> has run. Entity IDs are the packed values of <c>EntityId</c>; teams are ints.
/// </summary>
[GlobalClass]
public partial class UpgradeModule : RefCounted
{
	/// <summary>`team` holds `upgrade` now, `applications` times (1 for a one-time upgrade).</summary>
	[Signal] public delegate void upgrade_appliedEventHandler(int team, string upgrade, int applications);
	/// <summary>A request changed nothing; `status` says why (see <see cref="step"/>).</summary>
	[Signal] public delegate void upgrade_refusedEventHandler(int team, string upgrade, string status);
	/// <summary>`team` no longer holds `upgrade`: its modifiers are gone. Nothing was refunded.</summary>
	[Signal] public delegate void upgrade_revokedEventHandler(int team, string upgrade);

	private const string NotConfigured = "not_configured";

	private static readonly HashSet<string> Keys = new()
	{
		"id", "cost", "modifiers", "repeat", "max_applications", "exclusive_group", "requirement", "revocable",
	};

	private readonly List<UpgradeDefinition> _definitions = new();
	private readonly List<(int Team, string Upgrade, bool Revoke, Dictionary? Paid)> _staged = new();
	private readonly System.Collections.Generic.Dictionary<EntityId, (int Team, string Kind)> _entities = new();
	private readonly List<EntityId> _entityOrder = new();
	private AttributeSet? _set;
	private EconomyModule? _economy;
	private RequirementModule? _requirements;
	private readonly System.Collections.Generic.Dictionary<int, RequirementContext> _contexts = new();
	private UpgradeSystem? _system;
	private bool _started;
	private bool _stepping;

	/// <summary>
	/// Binds the module to the attribute set of <paramref name="attributes"/> (configure that bridge first) and the
	/// team stocks of <paramref name="economy"/> (null: an upgrade with a cost is <c>unaffordable</c>). Starts empty: no
	/// definitions, no entities, nothing staged. Returns "" or the reason it was refused.
	/// </summary>
	public string configure(AttributeBridge attributes, EconomyModule economy)
	{
		if (_started)
		{
			return "configure is refused after the first step";
		}
		var set = attributes?.Set;
		if (set == null)
		{
			return "the AttributeBridge is not configured";
		}
		_set = set;
		_economy = economy;
		_definitions.Clear();
		_staged.Clear();
		_entities.Clear();
		_entityOrder.Clear();
		return Rebuild(_definitions);
	}

	public bool is_configured() => _system != null;

	/// <summary>
	/// Checks each upgrade's <c>requirement</c> with <paramref name="requirements"/>, against the context the game
	/// last gave the team with <see cref="set_requirement_context"/>; a team without one fails the check
	/// (<c>prerequisite_failed</c>). Call it before defining an upgrade that names a requirement. Returns "" or the
	/// reason it was refused.
	/// </summary>
	public string use_requirements(RequirementModule requirements)
	{
		if (_started)
		{
			return "use_requirements is refused after the first step";
		}
		if (requirements == null)
		{
			return "use_requirements needs a RequirementModule";
		}
		var previous = _requirements;
		_requirements = requirements;
		var error = _set == null ? "" : Rebuild(_definitions);
		if (error.Length > 0)
		{
			_requirements = previous;
		}
		return error;
	}

	/// <summary>
	/// The requirement context of <paramref name="team"/> from now on, a Dictionary as <c>RequirementModule.check</c>
	/// takes it (<c>{"flags": [...], "values": {...}, "unlocked": [...]}</c>). Read at each <see cref="step"/>; set it
	/// again when the team's state changes (a building finished, a flag set). Null forgets it.
	/// </summary>
	public void set_requirement_context(int team, Dictionary context)
	{
		if (context == null)
		{
			_contexts.Remove(team);
			return;
		}
		_contexts[team] = RequirementModule.ContextFrom(context)!;
	}

	/// <summary>
	/// Registers an upgrade from an <see cref="UpgradeData"/> or a Dictionary with its keys: <c>id</c> (String),
	/// <c>cost</c> ({type: int}), <c>modifiers</c> (Array of {attribute, op, value, priority, applies_to}),
	/// <c>repeat</c> ("one_time" or "repeatable"), <c>max_applications</c>, <c>exclusive_group</c>, <c>requirement</c>
	/// and <c>revocable</c>; every key but <c>id</c> is optional, an unknown key is refused. Returns "" or a readable
	/// reason; a refused upgrade registers nothing.
	/// </summary>
	public string define(Variant data)
	{
		if (_started)
		{
			return "define is refused after the first step";
		}
		if (_set == null)
		{
			return "configure the module with an AttributeBridge before defining upgrades";
		}
		Dictionary? dictionary = data.VariantType switch
		{
			Variant.Type.Dictionary => data.AsGodotDictionary(),
			Variant.Type.Object when data.AsGodotObject() is UpgradeData resource => resource.to_dictionary(),
			_ => null,
		};
		if (dictionary == null)
		{
			return "define takes an UpgradeData or a Dictionary";
		}
		var error = Parse(dictionary, out var definition);
		if (error.Length > 0)
		{
			return error;
		}
		var next = new List<UpgradeDefinition>(_definitions) { definition! };
		error = Rebuild(next);
		if (error.Length > 0)
		{
			return $"upgrade '{definition!.Id.Value}': {error}";
		}
		_definitions.Add(definition!);
		return "";
	}

	public bool has_upgrade(string upgrade) => _system?.IsDefined(new UpgradeId(upgrade)) ?? false;

	/// <summary>
	/// The team has a new entity of <paramref name="kind"/> (matched by a modifier's <c>applies_to</c>): later upgrades
	/// of the team land on it, and it gets the modifiers of every upgrade the team already owns now, once per
	/// application. Returns "" or the reason (an invalid or already added entity, a negative team, an attribute
	/// error); a refused entity is not added and gets nothing.
	/// </summary>
	public string add_entity(long entity, int team, string kind)
	{
		if (_system == null)
		{
			return "configure the module before adding entities";
		}
		var id = EntityId.FromGodot(entity);
		if (!id.IsValid || team < 0)
		{
			return "add_entity needs a valid entity and a team >= 0";
		}
		if (_entities.ContainsKey(id))
		{
			return "the entity was already added";
		}
		_entities[id] = (team, kind ?? "");
		_entityOrder.Add(id);
		var error = _system.ApplyToNewEntity(new TeamId(team), id, out _);
		if (error != AttributeError.None)
		{
			_entities.Remove(id);
			_entityOrder.RemoveAt(_entityOrder.Count - 1);
			return error.ToString();
		}
		return "";
	}

	/// <summary>
	/// The entity is gone (dead, removed): later upgrades skip it and the module forgets what it gave it. Its
	/// modifiers stay in the attribute set until the game removes the entity there
	/// (<c>AttributeBridge.remove_entities</c>). False when it was not added.
	/// </summary>
	public bool remove_entity(long entity)
	{
		var id = EntityId.FromGodot(entity);
		if (!_entities.Remove(id))
		{
			return false;
		}
		_entityOrder.Remove(id);
		_system?.ForgetEntity(id);
		return true;
	}

	public bool has_entity(long entity) => _entities.ContainsKey(EntityId.FromGodot(entity));

	/// <summary>Stages "give `team` `upgrade`" for the next <see cref="step"/>.</summary>
	public void submit(int team, string upgrade) => _staged.Add((team, upgrade ?? "", false, null));

	/// <summary>
	/// Stages "give `team` `upgrade`, already paid" for the next <see cref="step"/> (#480): <paramref name="paid"/>
	/// ({type: amount}, e.g. what <c>ProductionComponent.item_completed</c> reports for an item charged when it was
	/// queued) was taken from the team's stock before, so applying it charges nothing and cannot be
	/// <c>unaffordable</c>. A refused request (<c>already_applied</c> when two producers finish the same upgrade, ...)
	/// deposits <paramref name="paid"/> back into the team's stock (<c>EconomyModule.stock_of_team</c>) before the
	/// signals fire.
	/// </summary>
	public void submit_paid(int team, string upgrade, Dictionary paid) =>
		_staged.Add((team, upgrade ?? "", false, paid?.Duplicate() ?? new Dictionary()));

	/// <summary>Stages "take `upgrade` back from `team`" (a revocable upgrade; never refunded) for the next <see cref="step"/>.</summary>
	public void submit_revoke(int team, string upgrade) => _staged.Add((team, upgrade ?? "", true, null));

	public int staged_count() => _staged.Count;

	/// <summary>
	/// Commits the staged requests in submission order, each on its own; an apply lands on the entities the team has
	/// now. Returns one Dictionary per request, same order: <c>{team, upgrade, status, applications, detail}</c>, where
	/// <c>status</c> is <c>applied</c>, <c>revoked</c>, or why nothing changed: <c>unknown_upgrade</c>,
	/// <c>already_applied</c>, <c>cap_reached</c>, <c>exclusive_group_conflict</c>, <c>prerequisite_failed</c>,
	/// <c>unaffordable</c>, <c>effect_failed</c>, <c>commit_failed</c>, <c>not_applied</c>, <c>not_revocable</c>, or
	/// <c>not_configured</c>. Then emits one signal per request in the same order. A request submitted from a handler
	/// waits for the next step; a step from a handler is refused (empty result).
	/// </summary>
	public Array<Dictionary> step(long tick)
	{
		var results = new Array<Dictionary>();
		if (_stepping)
		{
			return results;
		}
		if (_system != null)
		{
			_started = true;  // the first step of a configured module closes setup, even with nothing staged
		}
		if (_staged.Count == 0)
		{
			return results;
		}
		var staged = _staged.ToArray();
		_staged.Clear();
		if (_system == null)
		{
			foreach (var (team, upgrade, _, paid) in staged)
			{
				results.Add(Result(team, upgrade, NotConfigured, 0, ""));
				Refund(team, upgrade, paid);
			}
		}
		else
		{
			foreach (var (team, upgrade, revoke, paid) in staged)
			{
				var owner = new TeamId(team);
				var id = new UpgradeId(upgrade);
				if (revoke)
				{
					_system.Submit(UpgradeRequest.Revoking(owner, id));
					continue;
				}
				var targets = TargetsOf(team);
				var scope = targets.Count > 0 ? UpgradeScope.ExistingEntities | UpgradeScope.FutureProduction : UpgradeScope.FutureProduction;
				_system.Submit(UpgradeRequest.Applying(owner, id, scope, targets) with { Paid = paid != null });
			}
			foreach (var r in _system.Step(unchecked((ulong)tick)))
			{
				results.Add(Result(r.Request.Team.Value, r.Request.Upgrade.Value ?? "", StatusName(r.Status), r.Applications, r.Detail));
				if (!r.Changed)
				{
					Refund(r.Request.Team.Value, r.Request.Upgrade.Value ?? "", staged[r.Index].Paid);
				}
			}
		}
		_stepping = true;
		try
		{
			foreach (var r in results)
			{
				var team = r["team"].AsInt32();
				var upgrade = r["upgrade"].AsString();
				switch (r["status"].AsString())
				{
					case "applied":
						EmitSignal(SignalName.upgrade_applied, team, upgrade, r["applications"].AsInt32());
						break;
					case "revoked":
						EmitSignal(SignalName.upgrade_revoked, team, upgrade);
						break;
					default:
						EmitSignal(SignalName.upgrade_refused, team, upgrade, r["status"].AsString());
						break;
				}
			}
		}
		finally
		{
			_stepping = false;
		}
		return results;
	}

	/// <summary>Whether `team` holds `upgrade` now.</summary>
	public bool is_owned(int team, string upgrade) => _system?.IsApplied(new TeamId(team), new UpgradeId(upgrade ?? "")) ?? false;

	/// <summary>How many times `team` holds `upgrade` (0 when it does not).</summary>
	public int application_count(int team, string upgrade) =>
		_system?.ApplicationCount(new TeamId(team), new UpgradeId(upgrade ?? "")) ?? 0;

	/// <summary>The upgrades `team` holds, in definition order.</summary>
	public string[] owned_by(int team)
	{
		var owned = new List<string>();
		if (_system != null)
		{
			foreach (var definition in _definitions)
			{
				if (_system.IsApplied(new TeamId(team), definition.Id))
				{
					owned.Add(definition.Id.Value);
				}
			}
		}
		return owned.ToArray();
	}

	/// <summary>Gives a refused paid request's charge back to its team's stock; what a full stock refuses is lost, with a warning.</summary>
	private void Refund(int team, string upgrade, Dictionary? paid)
	{
		if (paid == null || paid.Count == 0)
		{
			return;
		}
		var stock = _economy?.stock_of_team(team) ?? -1;
		foreach (var (type, amount) in paid)
		{
			if (amount.VariantType != Variant.Type.Int || amount.AsInt32() <= 0)
			{
				continue;
			}
			var accepted = stock >= 0 ? _economy!.deposit(stock, type.AsString(), amount.AsInt32()) : 0;
			if (accepted < amount.AsInt32())
			{
				GD.PushWarning($"UpgradeModule: {amount.AsInt32() - accepted} {type.AsString()} of the refund for '{upgrade}' (team {team}) was lost: no team stock, or it is full.");
			}
		}
	}

	private List<EntityId> TargetsOf(int team)
	{
		var targets = new List<EntityId>();
		foreach (var id in _entityOrder)
		{
			if (_entities[id].Team == team)
			{
				targets.Add(id);
			}
		}
		return targets;
	}

	private string Rebuild(List<UpgradeDefinition> definitions)
	{
		try
		{
			var economy = new ResourceStockUpgradeEconomy(team =>
				_economy is { } e && e.stock_of_team(team.Value) is var stock and >= 0 ? e.StockAt(stock) : null);
			_system = new UpgradeSystem(definitions, _set!, economy,
				(team, entity) => _entities.TryGetValue(entity, out var e) && e.Team == team.Value,
				requirements: _requirements?.Gate,
				requirementContext: _requirements == null ? null : (Func<TeamId, RequirementContext?>)ContextOf,
				kindOf: entity => _entities.TryGetValue(entity, out var e) ? e.Kind : "");
			return "";
		}
		catch (ArgumentException e)
		{
			return e.Message;
		}
	}

	private RequirementContext? ContextOf(TeamId team) => _contexts.TryGetValue(team.Value, out var context) ? context : null;

	private string Parse(Dictionary d, out UpgradeDefinition? definition)
	{
		definition = null;
		foreach (var key in d.Keys)
		{
			if (!Keys.Contains(key.AsString()))
			{
				return $"unknown key '{key.AsString()}'";
			}
		}
		var name = d.TryGetValue("id", out var idValue) && IsText(idValue) ? idValue.AsString() : "";
		if (name.Length == 0)
		{
			return "the upgrade needs an id";
		}
		if (_definitions.Exists(def => def.Id.Value == name))
		{
			return $"upgrade '{name}' is already defined";
		}
		var cost = new List<UpgradeCostLine>();
		if (d.TryGetValue("cost", out var costValue))
		{
			if (costValue.VariantType != Variant.Type.Dictionary)
			{
				return $"upgrade '{name}': 'cost' must be a Dictionary of resource type to amount";
			}
			foreach (var (type, amount) in costValue.AsGodotDictionary())
			{
				if (!IsText(type) || type.AsString().Length == 0 || amount.VariantType != Variant.Type.Int || amount.AsInt64() <= 0)
				{
					return $"upgrade '{name}': a cost needs a resource type and a positive int amount";
				}
				cost.Add(new UpgradeCostLine(type.AsString(), amount.AsInt64()));
			}
		}
		var modifiers = new List<UpgradeModifier>();
		if (d.TryGetValue("modifiers", out var modifierValue))
		{
			if (modifierValue.VariantType != Variant.Type.Array)
			{
				return $"upgrade '{name}': 'modifiers' must be an Array of Dictionaries";
			}
			var index = 0;
			foreach (var item in modifierValue.AsGodotArray())
			{
				var modifier = default(UpgradeModifier);
				var error = item.VariantType == Variant.Type.Dictionary ? ReadModifier(item.AsGodotDictionary(), out modifier) : "is not a Dictionary";
				if (error.Length > 0)
				{
					return $"upgrade '{name}': modifier {index}: {error}";
				}
				modifiers.Add(modifier);
				index++;
			}
		}
		var repeatName = d.TryGetValue("repeat", out var repeatValue) ? repeatValue.AsString() : "one_time";
		UpgradeRepeatPolicy repeat;
		switch (repeatName)
		{
			case "one_time": repeat = UpgradeRepeatPolicy.OneTime; break;
			case "repeatable": repeat = UpgradeRepeatPolicy.Repeatable; break;
			default: return $"upgrade '{name}': 'repeat' must be one of {UpgradeData.RepeatNames.Replace(",", ", ")}";
		}
		var max = d.TryGetValue("max_applications", out var maxValue) ? maxValue.AsInt32() : 0;
		var group = d.TryGetValue("exclusive_group", out var groupValue) ? groupValue.AsString() : "";
		var requirement = d.TryGetValue("requirement", out var requirementValue) ? requirementValue.AsString() : "";
		if (requirement.Length > 0 && _requirements == null)
		{
			return $"upgrade '{name}' names requirement '{requirement}': call use_requirements first";
		}
		var revocable = d.TryGetValue("revocable", out var revocableValue) && revocableValue.AsBool();
		definition = new UpgradeDefinition(new UpgradeId(name), 1, SourceKeyOf(name),
			UpgradeScope.ExistingEntities | UpgradeScope.FutureProduction, repeat, max, group, revocable,
			cost, modifiers, requirementId: requirement);
		var invalid = definition.Validate();
		if (invalid.Length > 0)
		{
			definition = null;
			return $"upgrade '{name}': {invalid}";
		}
		return "";
	}

	private string ReadModifier(Dictionary d, out UpgradeModifier modifier)
	{
		modifier = default;
		if (!d.TryGetValue("attribute", out var key) || !IsText(key))
		{
			return "needs an 'attribute' key naming an attribute";
		}
		if (!_set!.Registry.TryGetId(key.AsString(), out var attribute))
		{
			return $"unknown attribute '{key.AsString()}'";
		}
		var op = d.TryGetValue("op", out var opValue) && opValue.VariantType == Variant.Type.Int ? opValue.AsInt32() : -1;
		if (op is < 0 or > (int)ModifierOp.Override)
		{
			return "'op' must be 0 (add), 1 (multiply) or 2 (override)";
		}
		if (!d.TryGetValue("value", out var value) || value.VariantType is not (Variant.Type.Float or Variant.Type.Int)
			|| !float.IsFinite(value.AsSingle()))
		{
			return "'value' must be a finite number";
		}
		var priority = 0;
		if (d.TryGetValue("priority", out var p))
		{
			if (p.VariantType != Variant.Type.Int)
			{
				return "'priority' must be an int";
			}
			priority = p.AsInt32();
		}
		var appliesTo = "";
		if (d.TryGetValue("applies_to", out var kind))
		{
			if (!IsText(kind))
			{
				return "'applies_to' must be a String";
			}
			appliesTo = kind.AsString();
		}
		modifier = new UpgradeModifier(attribute, (ModifierOp)op, value.AsSingle(), priority, appliesTo);
		return "";
	}

	private static bool IsText(Variant v) => v.VariantType is Variant.Type.String or Variant.Type.StringName;

	/// <summary>The owner key of an upgrade's modifiers: FNV-1a of "upgrade:" + id, the same on every run.</summary>
	private static ulong SourceKeyOf(string id)
	{
		var hash = 14695981039346656037UL;
		foreach (var b in Encoding.UTF8.GetBytes("upgrade:" + id))
		{
			hash = (hash ^ b) * 1099511628211UL;
		}
		return hash;
	}

	private static Dictionary Result(int team, string upgrade, string status, int applications, string detail) => new()
	{
		["team"] = team,
		["upgrade"] = upgrade,
		["status"] = status,
		["applications"] = applications,
		["detail"] = detail ?? "",
	};

	/// <summary>The snake_case name of a status: AlreadyApplied is "already_applied".</summary>
	private static string StatusName(UpgradeStatus status)
	{
		var name = status.ToString();
		var text = new StringBuilder(name.Length + 4);
		for (var i = 0; i < name.Length; i++)
		{
			if (char.IsUpper(name[i]) && i > 0)
			{
				text.Append('_');
			}
			text.Append(char.ToLowerInvariant(name[i]));
		}
		return text.ToString();
	}
}
