namespace Cohors.Upgrades;

using System;
using System.Collections.Generic;
using Cohors.Attributes;
using Cohors.Core;
using Cohors.Requirements;
using Cohors.Unlocks;

/// <summary>
/// Transactional upgrade application (M10-07). One request is one transaction: validate, hold the cost through
/// the <see cref="IUpgradeEconomy"/> adapter, install the effects, commit the cost, record the application. Any
/// failure before the record undoes what was installed and releases the hold, so a rejected request leaves the
/// attribute set, the production policies, the economy and the counters as they were.
/// <para>
/// Eligibility is read from the real sources at the tick boundary: a definition's <see cref="UpgradeDefinition.Unlock"/>
/// is checked against the <see cref="UnlockState"/> (#236) and its <see cref="UpgradeDefinition.RequirementId"/>
/// against the <see cref="IRequirementGate"/> (#218). Requests are staged by <see cref="Submit"/> and committed in
/// submission order by <see cref="Step"/> (the simulation tick boundary); each request is independent. Events fire
/// after the step, only for committed changes. Definitions are immutable data; the framework holds no tree, era,
/// resource name or balance value. Plain C#: no Node, no clock, no RNG. Not thread-safe.
/// </para>
/// </summary>
public sealed class UpgradeSystem
{
	private sealed class Installation
	{
		/// <summary>The modifiers installed on the request's targets at the commit.</summary>
		public readonly List<ModifierId> Modifiers = new();
		/// <summary>
		/// Entities that joined after the commit (<see cref="ApplyToNewEntity"/>), each with the modifiers it got from this
		/// application; <see cref="ForgetEntity"/> drops an entry, so this holds only entities the game still has.
		/// </summary>
		public readonly Dictionary<EntityId, ModifierId[]> Joined = new();
		public bool Production;
		public UpgradeInstall Context;
		public int CapabilitiesInstalled;
	}

	private sealed class Applied
	{
		public readonly List<Installation> Installations = new();
	}

	private readonly Dictionary<UpgradeId, UpgradeDefinition> _definitions = new();
	private readonly Dictionary<(TeamId Team, UpgradeId Upgrade), Applied> _applied = new();
	private readonly List<UpgradeRequest> _staged = new();
	private readonly AttributeSet _attributes;
	private readonly IUpgradeEconomy _economy;
	private readonly Func<TeamId, EntityId, bool> _isValidTarget;
	private readonly UpgradeEventSink? _sink;
	private readonly UnlockState? _unlocks;
	private readonly IRequirementGate? _requirements;
	private readonly Func<TeamId, RequirementContext?>? _requirementContext;
	private readonly Func<EntityId, string>? _kindOf;
	private ulong _eventSeq;

	/// <param name="definitions">The upgrades. Validated and indexed; a duplicate or invalid one throws.</param>
	/// <param name="attributes">Where modifier effects land (M10-01).</param>
	/// <param name="economy">The C-17 transaction adapter.</param>
	/// <param name="unlocks">Required when any definition names an <see cref="UpgradeDefinition.Unlock"/>.</param>
	/// <param name="requirements">Required when any definition names a <see cref="UpgradeDefinition.RequirementId"/>.</param>
	/// <param name="requirementContext">The team's requirement context at the tick boundary; null result = missing context, which fails the check.</param>
	/// <param name="isValidTarget">Whether the team may target the entity (alive, owned...). Default: a valid ID.</param>
	/// <param name="kindOf">The kind of an entity, matched against <see cref="UpgradeModifier.AppliesTo"/>; required when any modifier names one.</param>
	public UpgradeSystem(
		IEnumerable<UpgradeDefinition> definitions,
		AttributeSet attributes,
		IUpgradeEconomy economy,
		Func<TeamId, EntityId, bool>? isValidTarget = null,
		UpgradeEventSink? sink = null,
		UnlockState? unlocks = null,
		IRequirementGate? requirements = null,
		Func<TeamId, RequirementContext?>? requirementContext = null,
		Func<EntityId, string>? kindOf = null)
	{
		ArgumentNullException.ThrowIfNull(definitions);
		_attributes = attributes ?? throw new ArgumentNullException(nameof(attributes));
		_economy = economy ?? throw new ArgumentNullException(nameof(economy));
		_isValidTarget = isValidTarget ?? ((_, entity) => entity.IsValid);
		_sink = sink;
		_unlocks = unlocks;
		_requirements = requirements;
		_requirementContext = requirementContext;
		_kindOf = kindOf;
		foreach (var definition in definitions)
		{
			ArgumentNullException.ThrowIfNull(definition);
			var problem = definition.Validate();
			if (problem.Length > 0) { throw new ArgumentException($"{definition.Id}: {problem}", nameof(definitions)); }
			if (definition.Unlock.IsValid && _unlocks == null)
			{
				throw new ArgumentException($"{definition.Id} names an unlock but no UnlockState was given.", nameof(unlocks));
			}
			if (definition.RequirementId.Length > 0 && (_requirements == null || _requirementContext == null))
			{
				throw new ArgumentException($"{definition.Id} names a requirement but no gate and context provider were given.", nameof(requirements));
			}
			foreach (var m in definition.Modifiers)
			{
				if (!string.IsNullOrEmpty(m.AppliesTo) && _kindOf == null)
				{
					throw new ArgumentException($"{definition.Id} has a modifier for '{m.AppliesTo}' but no kindOf adapter was given.", nameof(kindOf));
				}
			}
			if (!_definitions.TryAdd(definition.Id, definition))
			{
				throw new ArgumentException($"{definition.Id} is defined twice.", nameof(definitions));
			}
		}
	}

	/// <summary>Team policy entries from applied future-production upgrades; a C-18 host reads them.</summary>
	public ProductionUpgradePolicies Production { get; } = new();

	public int StagedCount => _staged.Count;

	public bool IsDefined(UpgradeId upgrade) => _definitions.ContainsKey(upgrade);

	/// <summary>How many times the team has the upgrade applied (committed state).</summary>
	public int ApplicationCount(TeamId team, UpgradeId upgrade) =>
		_applied.TryGetValue((team, upgrade), out var a) ? a.Installations.Count : 0;

	public bool IsApplied(TeamId team, UpgradeId upgrade) => ApplicationCount(team, upgrade) > 0;

	/// <summary>The upgrades the team holds (committed state), in no particular order.</summary>
	public IEnumerable<UpgradeId> AppliedUpgrades(TeamId team)
	{
		foreach (var ((t, upgrade), applied) in _applied)
		{
			if (t == team && applied.Installations.Count > 0) { yield return upgrade; }
		}
	}

	/// <summary>
	/// Installs the modifiers of everything the team holds on <paramref name="entity"/>, an entity created after
	/// those upgrades were committed (a produced unit): once per application, filtered by
	/// <see cref="UpgradeModifier.AppliesTo"/>, whatever scope each application was requested with. Applications
	/// the entity already has (it was a target, or joined before) are skipped, so a second call adds nothing.
	/// The modifiers belong to their application: a revoke removes them. Capability effects and production
	/// policies are team-wide and are not run again. All or nothing: on an error nothing is installed.
	/// Not a staged request: it takes effect at once and fires no event.
	/// </summary>
	/// <returns><see cref="AttributeError.None"/>, or <see cref="AttributeError.InvalidEntity"/> when the entity is
	/// invalid or <c>isValidTarget</c> refuses it for the team, or the attribute set's error.</returns>
	public AttributeError ApplyToNewEntity(TeamId team, EntityId entity, out int added)
	{
		added = 0;
		if (!entity.IsValid || !_isValidTarget(team, entity))
		{
			return AttributeError.InvalidEntity;
		}
		var specs = new List<ModifierSpec>();
		var owners = new List<Installation>();
		var joining = new List<Installation>();
		try
		{
			foreach (var ((t, upgrade), applied) in _applied)
			{
				if (t != team) { continue; }
				var def = _definitions[upgrade];
				var source = ModifierSource.FromOwner(def.SourceKey);
				foreach (var install in applied.Installations)
				{
					if (install.Joined.ContainsKey(entity) || Contains(install.Context.Targets, entity)) { continue; }
					joining.Add(install);
					foreach (var m in def.Modifiers)
					{
						if (Fits(m, entity))
						{
							specs.Add(new ModifierSpec(entity, m.Attribute, m.Op, m.Value, source, m.Priority));
							owners.Add(install);
						}
					}
				}
			}
		}
		catch (Exception)
		{
			return AttributeError.InvalidEntity;  // the game's kindOf adapter threw: nothing was installed
		}
		var ids = new ModifierId[specs.Count];
		if (specs.Count > 0)
		{
			var error = _attributes.AddModifiers(specs.ToArray(), ids, out _);
			if (error != AttributeError.None)
			{
				return error;
			}
		}
		foreach (var install in joining)
		{
			var own = new List<ModifierId>();
			for (var i = 0; i < ids.Length; i++)
			{
				if (owners[i] == install) { own.Add(ids[i]); }
			}
			install.Joined[entity] = own.ToArray();
		}
		added = ids.Length;
		return AttributeError.None;
	}

	/// <summary>
	/// Forgets an entity that joined after a commit (<see cref="ApplyToNewEntity"/>) and is gone now, so the
	/// bookkeeping holds only entities the game still has. Its modifiers stay in the attribute set: remove the
	/// entity there (<see cref="AttributeSet.RemoveEntity"/>). An entity that was a request's target is kept in that
	/// application's record, which is bounded by the request. Returns how many applications it had joined.
	/// </summary>
	public int ForgetEntity(EntityId entity)
	{
		var forgotten = 0;
		foreach (var applied in _applied.Values)
		{
			foreach (var install in applied.Installations)
			{
				if (install.Joined.Remove(entity)) { forgotten++; }
			}
		}
		return forgotten;
	}

	private static bool Contains(IReadOnlyList<EntityId> targets, EntityId entity)
	{
		foreach (var t in targets)
		{
			if (t == entity) { return true; }
		}
		return false;
	}

	private bool Fits(in UpgradeModifier modifier, EntityId entity) =>
		string.IsNullOrEmpty(modifier.AppliesTo) || _kindOf!(entity) == modifier.AppliesTo;

	/// <summary>Stages a request for the next <see cref="Step"/>.</summary>
	public void Submit(UpgradeRequest request)
	{
		ArgumentNullException.ThrowIfNull(request);
		_staged.Add(request);
	}

	/// <summary>
	/// Commits the staged requests in order and returns one result per request, same order. Events for the
	/// committed changes follow, in the same order. Does nothing when nothing is staged.
	/// </summary>
	public IReadOnlyList<UpgradeResult> Step(ulong tick)
	{
		if (_staged.Count == 0) { return Array.Empty<UpgradeResult>(); }
		var requests = _staged.ToArray();
		_staged.Clear();
		var results = new UpgradeResult[requests.Length];
		var events = new List<UpgradeEvent>();
		for (var i = 0; i < requests.Length; i++)
		{
			results[i] = requests[i].Kind == UpgradeRequestKind.Revoke ? Revoke(i, requests[i]) : Apply(i, requests[i]);
			if (results[i].Changed)
			{
				events.Add(new UpgradeEvent(++_eventSeq, tick, requests[i].Team, requests[i].Upgrade,
					results[i].Status == UpgradeStatus.Applied, results[i].Applications, requests[i].Scope));
			}
		}
		if (_sink != null)
		{
			foreach (var e in events) { _sink(e); }
		}
		return results;
	}

	private static UpgradeResult Fail(int index, UpgradeRequest request, UpgradeStatus status, int applications, string detail = "") =>
		new(index, request, status, applications, detail);

	private UpgradeResult Apply(int index, UpgradeRequest request)
	{
		if (!_definitions.TryGetValue(request.Upgrade, out var def))
		{
			return Fail(index, request, UpgradeStatus.UnknownUpgrade, 0);
		}
		var count = ApplicationCount(request.Team, request.Upgrade);
		if (request.ExpectedRevision.HasValue && request.ExpectedRevision.Value != def.Revision)
		{
			return Fail(index, request, UpgradeStatus.StaleRevision, count, $"current revision {def.Revision}");
		}
		if (def.Repeat == UpgradeRepeatPolicy.OneTime && count > 0)
		{
			return Fail(index, request, UpgradeStatus.AlreadyApplied, count);
		}
		if (def.MaxApplications > 0 && count >= def.MaxApplications)
		{
			return Fail(index, request, UpgradeStatus.CapReached, count);
		}
		if (def.ExclusiveGroup.Length > 0 && ExclusiveConflict(request.Team, def))
		{
			return Fail(index, request, UpgradeStatus.ExclusiveGroupConflict, count);
		}
		if (def.Unlock.IsValid && !_unlocks!.IsUnlocked(request.Team, def.Unlock))
		{
			return Fail(index, request, UpgradeStatus.Locked, count);
		}
		if (def.RequirementId.Length > 0 && !_requirements!.Check(def.RequirementId, _requirementContext!(request.Team)).Passed)
		{
			return Fail(index, request, UpgradeStatus.PrerequisiteFailed, count);
		}
		if (request.Scope == UpgradeScope.None || (request.Scope & ~def.Scopes) != 0)
		{
			return Fail(index, request, UpgradeStatus.UnsupportedScope, count);
		}
		if (!TargetsFitScope(request))
		{
			return Fail(index, request, UpgradeStatus.InvalidTarget, count);
		}

		var hasCost = def.Cost.Count > 0 && !request.Paid;
		long reservation = 0;
		if (hasCost && !_economy.TryReserve(request.Team, def.Cost, out reservation))
		{
			return Fail(index, request, UpgradeStatus.Unaffordable, count);
		}

		var application = count + 1;
		var install = new Installation
		{
			Context = new UpgradeInstall(request.Team, def.Id, request.Scope, request.Targets, application),
		};
		var failure = Install(def, request, install);
		if (failure.Length > 0)
		{
			var rollback = Uninstall(def, install);
			if (hasCost) { _economy.Release(reservation); }
			return Fail(index, request, UpgradeStatus.EffectFailed, count, Join(failure, rollback));
		}
		if (hasCost && !_economy.Commit(reservation))
		{
			var rollback = Uninstall(def, install);
			_economy.Release(reservation);
			return Fail(index, request, UpgradeStatus.CommitFailed, count, rollback);
		}

		if (!_applied.TryGetValue((request.Team, def.Id), out var applied))
		{
			applied = new Applied();
			_applied[(request.Team, def.Id)] = applied;
		}
		applied.Installations.Add(install);
		return new UpgradeResult(index, request, UpgradeStatus.Applied, application);
	}

	private UpgradeResult Revoke(int index, UpgradeRequest request)
	{
		if (!_definitions.TryGetValue(request.Upgrade, out var def))
		{
			return Fail(index, request, UpgradeStatus.UnknownUpgrade, 0);
		}
		var count = ApplicationCount(request.Team, request.Upgrade);
		if (request.ExpectedRevision.HasValue && request.ExpectedRevision.Value != def.Revision)
		{
			return Fail(index, request, UpgradeStatus.StaleRevision, count, $"current revision {def.Revision}");
		}
		if (count == 0)
		{
			return Fail(index, request, UpgradeStatus.NotApplied, 0);
		}
		if (!def.Revocable)
		{
			return Fail(index, request, UpgradeStatus.NotRevocable, count);
		}
		var applied = _applied[(request.Team, request.Upgrade)];
		var detail = "";
		for (var i = applied.Installations.Count - 1; i >= 0; i--)
		{
			detail = Join(detail, Uninstall(def, applied.Installations[i]));
		}
		_applied.Remove((request.Team, request.Upgrade));
		return new UpgradeResult(index, request, UpgradeStatus.Revoked, 0, detail);
	}

	private bool ExclusiveConflict(TeamId team, UpgradeDefinition def)
	{
		foreach (var ((t, upgrade), state) in _applied)
		{
			if (t == team && upgrade != def.Id && state.Installations.Count > 0
				&& _definitions[upgrade].ExclusiveGroup == def.ExclusiveGroup)
			{
				return true;
			}
		}
		return false;
	}

	private bool TargetsFitScope(UpgradeRequest request)
	{
		var existing = (request.Scope & UpgradeScope.ExistingEntities) != 0;
		var targets = request.Targets;
		if (targets == null || (!existing && targets.Count > 0) || (existing && targets.Count == 0))
		{
			return false;
		}
		var seen = new HashSet<EntityId>();
		foreach (var target in targets)
		{
			if (!target.IsValid || !seen.Add(target) || !_isValidTarget(request.Team, target)) { return false; }
		}
		return true;
	}

	/// <summary>Installs every effect; returns "" on success or the reason. Whatever was installed is recorded in <paramref name="install"/>.</summary>
	private string Install(UpgradeDefinition def, UpgradeRequest request, Installation install)
	{
		if ((request.Scope & UpgradeScope.ExistingEntities) != 0 && def.Modifiers.Count > 0)
		{
			var source = ModifierSource.FromOwner(def.SourceKey);
			var specs = new List<ModifierSpec>(request.Targets.Count * def.Modifiers.Count);
			try
			{
				foreach (var target in request.Targets)
				{
					foreach (var m in def.Modifiers)
					{
						if (Fits(m, target))
						{
							specs.Add(new ModifierSpec(target, m.Attribute, m.Op, m.Value, source, m.Priority));
						}
					}
				}
			}
			catch (Exception e)
			{
				// The game's kindOf adapter threw: fail this request; the caller releases the held cost.
				return $"kindOf threw {e.GetType().Name}: {e.Message}";
			}
			var ids = new ModifierId[specs.Count];
			var error = _attributes.AddModifiers(specs.ToArray(), ids, out var failedIndex);
			if (error != AttributeError.None)
			{
				return $"modifier {failedIndex}: {error}";
			}
			install.Modifiers.AddRange(ids);
		}
		if ((request.Scope & UpgradeScope.FutureProduction) != 0 && def.Production.Count > 0)
		{
			Production.Add(request.Team, def.Id, install.Context.Application, def.Production);
			install.Production = true;
		}
		foreach (var capability in def.Capabilities)
		{
			// Counted before the call: an Install that refused or threw may have changed state, so it is removed too.
			var position = install.CapabilitiesInstalled++;
			try
			{
				if (!capability.Install(install.Context))
				{
					return $"capability {position} refused";
				}
			}
			catch (Exception e)
			{
				return $"capability {position} threw {e.GetType().Name}: {e.Message}";
			}
		}
		return "";
	}

	/// <summary>
	/// Removes one installation, newest effect first. Capability removal errors are reported in the returned
	/// text instead of stopping the rest of the undo.
	/// </summary>
	private string Uninstall(UpgradeDefinition def, Installation install)
	{
		var problems = "";
		for (var i = install.CapabilitiesInstalled - 1; i >= 0; i--)
		{
			try { def.Capabilities[i].Remove(install.Context); }
			catch (Exception e) { problems = Join(problems, $"capability {i} remove threw {e.GetType().Name}: {e.Message}"); }
		}
		if (install.Production)
		{
			Production.RemoveApplication(install.Context.Team, install.Context.Upgrade, install.Context.Application);
		}
		if (install.Modifiers.Count > 0)
		{
			_attributes.RemoveModifiers(install.Modifiers.ToArray());
		}
		foreach (var joined in install.Joined.Values)
		{
			_attributes.RemoveModifiers(joined);
		}
		return problems;
	}

	private static string Join(string a, string b) => a.Length == 0 ? b : b.Length == 0 ? a : a + "; " + b;
}
