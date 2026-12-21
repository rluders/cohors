namespace RTSFramework.Teams;

using System;
using System.Collections.Generic;
using RTSFramework.Core;
using RTSFramework.Gameplay;
using RTSFramework.Unlocks;

/// <summary>
/// The <see cref="IStrategicExecutor"/> over the M10-02 <see cref="AbilityRuntime"/>: a team capability ID is an
/// ability ID registered in the runtime, and an activation is a staged runtime request, so cost reservation,
/// cooldown, charges, target rules and the result event are the runtime's, not duplicated here.
///
/// The runtime owns slots per <see cref="EntityId"/>, so each team gets one synthetic owner ID (default:
/// index = team, generation = <see cref="EntityId.MaxGeneration"/>; override it with <c>ownerOf</c> if that can
/// meet a real entity). It is never a battlefield entity. A slot is created on a team's first activation of a
/// capability and kept, so revoking and re-granting a capability does not reset its cooldown; <see cref="TeamReleased"/>
/// (called by <see cref="TeamContext"/> on elimination and when a remap empties the team) removes the team's slots.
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
	private readonly Dictionary<(int Team, string Capability), int> _slots = new();

	public AbilityStrategicExecutor(
		AbilityRuntime runtime,
		Func<StrategicActivation, AbilityTarget>? targetOf = null,
		Func<TeamId, EntityId>? ownerOf = null)
	{
		_runtime = runtime;
		_targetOf = targetOf ?? (static _ => AbilityTarget.None);
		_ownerOf = ownerOf ?? DefaultOwner;
	}

	/// <summary>The synthetic runtime owner of a team.</summary>
	public static EntityId DefaultOwner(TeamId team) => new((uint)team.Value, EntityId.MaxGeneration);

	public bool TryExecute(in StrategicActivation activation, out string reason)
	{
		var owner = _ownerOf(activation.Team);
		var key = (activation.Team.Value, activation.Capability);
		if (!_slots.TryGetValue(key, out var slot))
		{
			slot = _runtime.Grant(owner, activation.Capability);
			if (slot < 0)
			{
				reason = "unknown_ability";
				return false;
			}
			_slots[key] = slot;
		}
		_runtime.Submit(owner, slot, _targetOf(activation));
		reason = "";
		return true;
	}

	public void TeamReleased(TeamId team)
	{
		_runtime.RemoveOwner(_ownerOf(team));
		foreach (var key in new List<(int Team, string Capability)>(_slots.Keys))
		{
			if (key.Team == team.Value)
			{
				_slots.Remove(key);
			}
		}
	}
}
