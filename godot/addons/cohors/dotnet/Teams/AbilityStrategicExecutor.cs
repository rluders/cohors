namespace Cohors.Teams;

using System;
using System.Collections.Generic;
using Cohors.Core;
using Cohors.Gameplay;
using Cohors.Unlocks;

/// <summary>
/// The <see cref="IStrategicExecutor"/> over the M10-02 <see cref="AbilityRuntime"/>: a team capability ID is an
/// ability ID registered in the runtime, and an activation is a staged runtime request, so cost reservation,
/// cooldown, charges, target rules and the result event are the runtime's, not duplicated here.
///
/// The runtime owns slots per <see cref="EntityId"/>, so each team gets one synthetic owner ID (default:
/// index = team, generation = <see cref="EntityId.MaxGeneration"/>; override it with <c>ownerOf</c> if that can
/// meet a real entity). It is never a battlefield entity. A slot is created on a team's first activation of a
/// capability and kept, so revoking and re-granting a capability does not reset its cooldown; <see cref="TeamReleased"/>
/// (called by <see cref="TeamContext"/> on elimination and when a remap empties the team) cancels the team's staged requests and removes its slots. A passive ability is refused: granting it would apply an effect nothing revokes.
///
/// <see cref="TryExecute"/> returns true when the request was <b>staged</b>: the runtime resolves it in its own
/// <c>Tick</c>, so call <c>team.Commit(tick)</c> and then <c>runtime.Tick(tick)</c> in the same simulation tick.
/// Cost, cooldown or target refusals arrive as <see cref="AbilityResult"/> in <c>runtime.Results</c>.
/// </summary>
public sealed class AbilityStrategicExecutor : IStrategicExecutor
{
	private readonly AbilityRuntime _runtime;
	private readonly Func<TeamId, EntityId> _ownerOf;
	private readonly Func<StrategicActivation, AbilityTarget> _targetOf;
	// The owner is stored with the slot: the slot index is only meaningful under the owner that granted it.
	private readonly Dictionary<(int Team, string Capability), (EntityId Owner, int Slot)> _slots = new();
	// Requests staged in the current tick, per team, so a release can cancel them before the owner's slots go.
	private readonly Dictionary<int, (long Tick, List<long> Sequences)> _pending = new();

	public AbilityStrategicExecutor(
		AbilityRuntime runtime,
		Func<StrategicActivation, AbilityTarget>? targetOf = null,
		Func<TeamId, EntityId>? ownerOf = null)
	{
		_runtime = runtime;
		_targetOf = targetOf ?? (static _ => AbilityTarget.None);
		_ownerOf = ownerOf ?? DefaultOwner;
	}

	/// <summary>The runtime the capabilities are activated in.</summary>
	public AbilityRuntime Runtime => _runtime;

	/// <summary>The synthetic runtime owner of a team.</summary>
	public static EntityId DefaultOwner(TeamId team) => new((uint)team.Value, EntityId.MaxGeneration);

	public bool TryExecute(in StrategicActivation activation, out string reason)
	{
		var key = (activation.Team.Value, activation.Capability);
		if (!_slots.TryGetValue(key, out var held))
		{
			// Granting a passive would apply its effect at once and nothing here would ever revoke it.
			if (!_runtime.TryGetSpec(activation.Capability, out var spec) || spec.Passive)
			{
				reason = spec == null ? "unknown_ability" : "passive_ability";
				return false;
			}
			var owner = _ownerOf(activation.Team);
			var slot = _runtime.Grant(owner, activation.Capability);
			if (slot < 0)
			{
				reason = "unknown_ability";
				return false;
			}
			held = (owner, slot);
			_slots[key] = held;
		}
		var sequence = _runtime.Submit(held.Owner, held.Slot, _targetOf(activation));
		if (!_pending.TryGetValue(activation.Team.Value, out var pending) || pending.Tick != activation.Tick)
		{
			pending = (activation.Tick, new List<long>());
			_pending[activation.Team.Value] = pending;
		}
		pending.Sequences.Add(sequence);
		reason = "";
		return true;
	}

	/// <summary>
	/// The runtime owner and slot of a team's capability, for cooldown and charge reads. False until the team's
	/// first accepted activation of it, and again after <see cref="TeamReleased"/>.
	/// </summary>
	public bool TryGetSlot(TeamId team, string capability, out EntityId owner, out int slot)
	{
		var found = _slots.TryGetValue((team.Value, capability), out var held);
		owner = held.Owner;
		slot = found ? held.Slot : -1;
		return found;
	}

	/// <summary>
	/// Releases every team this executor holds runtime state for (as <see cref="TeamReleased"/> does for one), for a
	/// host that replaces the executor while the runtime lives on.
	/// </summary>
	public void ReleaseAll()
	{
		var teams = new SortedSet<int>(_pending.Keys);
		foreach (var key in _slots.Keys)
		{
			teams.Add(key.Team);
		}
		foreach (var team in teams)
		{
			TeamReleased(new TeamId(team));
		}
	}

	public void TeamReleased(TeamId team)
	{
		// A request from the released lifetime must not resolve against a slot granted after the release.
		if (_pending.Remove(team.Value, out var pending))
		{
			foreach (var sequence in pending.Sequences)
			{
				_runtime.CancelRequest(sequence);
			}
		}
		var owners = new HashSet<EntityId>();
		foreach (var (key, held) in new List<KeyValuePair<(int Team, string Capability), (EntityId Owner, int Slot)>>(_slots))
		{
			if (key.Team == team.Value)
			{
				owners.Add(held.Owner);
				_slots.Remove(key);
			}
		}
		owners.Add(_ownerOf(team));
		foreach (var owner in owners)
		{
			_runtime.RemoveOwner(owner);
		}
	}
}
