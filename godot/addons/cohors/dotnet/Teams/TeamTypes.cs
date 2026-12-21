namespace RTSFramework.Teams;

using System;
using System.Collections.Generic;
using RTSFramework.Attributes;
using RTSFramework.Unlocks;

/// <summary>One modifier of a <see cref="TeamGrant"/>. The attribute meaning (build speed, income...) is the game's.</summary>
public readonly record struct TeamModifier(
	AttributeId Attribute,
	ModifierOp Op,
	float Value,
	int Priority = 0,
	long ExpiresAtTick = ModifierSpec.NoExpiry);

/// <summary>
/// Everything one specialization, doctrine or commander grants a team: passive modifiers and capability IDs
/// (strategic abilities the game activates through its ability runtime). Revoking the grant by its key removes
/// all of it together.
/// </summary>
public sealed class TeamGrant
{
	public TeamGrant(IEnumerable<TeamModifier>? modifiers = null, IEnumerable<string>? capabilities = null)
	{
		Modifiers = modifiers == null ? Array.Empty<TeamModifier>() : new List<TeamModifier>(modifiers).ToArray();
		Capabilities = capabilities == null ? Array.Empty<string>() : new List<string>(capabilities).ToArray();
	}

	public IReadOnlyList<TeamModifier> Modifiers { get; }

	/// <summary>Capability IDs, normally the IDs of M10-02 ability definitions. Opaque to the core.</summary>
	public IReadOnlyList<string> Capabilities { get; }
}

public enum TeamCommandKind : byte
{
	Grant = 0,
	Revoke,
	/// <summary>Moves every grant of one team to another.</summary>
	Remap,
	/// <summary>Removes every grant of a team and refuses later changes to it.</summary>
	Eliminate,
	Activate,
}

/// <summary>Why a staged change was refused at the tick boundary. Nothing changes on a refusal.</summary>
public enum TeamError : byte
{
	None = 0,
	/// <summary>A negative team (the neutral/unowned side) has no strategic state.</summary>
	InvalidTeam,
	TeamEliminated,
	DuplicateGrant,
	UnknownGrant,
	/// <summary>A grant modifier or capability was rejected by the attribute system or is empty.</summary>
	InvalidGrant,
	/// <summary>A remap target already holds one of the moved grant keys, or is the source team.</summary>
	RemapConflict,
	/// <summary>The team does not hold the capability.</summary>
	CapabilityNotHeld,
	NoExecutor,
	/// <summary>The executor (the ability runtime adapter) refused or threw; see <see cref="TeamCommandResult.Detail"/>.</summary>
	ExecutorRefused,
}

/// <summary>The outcome of one staged change, in staging order. Failed changes carry their reason.</summary>
public readonly record struct TeamCommandResult(
	long Tick,
	TeamCommandKind Kind,
	TeamId Team,
	TeamError Error,
	string Detail)
{
	public bool Succeeded => Error == TeamError.None;
}

/// <summary>What the executor receives for a strategic activation.</summary>
public readonly record struct StrategicActivation(long Tick, TeamId Team, string Capability, long Payload);

/// <summary>
/// The seam to the game's ability runtime (M10-02, #228): validates cost and target, starts cooldowns, runs the
/// effect. The team context only checks that the team is not eliminated and holds the capability, then calls it
/// once, at the tick boundary, in staging order. An exception counts as a refusal. <see cref="AbilityStrategicExecutor"/> is the
/// adapter over the M10-02 <c>AbilityRuntime</c>.
/// </summary>
public interface IStrategicExecutor
{
	bool TryExecute(in StrategicActivation activation, out string reason);

	/// <summary>Called when a team's grants are gone for good (elimination) or moved away (remap), so the executor can drop per-team runtime state.</summary>
	void TeamReleased(TeamId team) { }
}
