namespace RTSFramework.Players;

using System;
using System.Collections.Generic;
using RTSFramework.Attributes;

/// <summary>
/// A stable player identity (M10-04). The game assigns it (a slot, a lobby seat, an account hash) and keeps it
/// across the match; the framework never issues or renumbers it. It is not an <c>EntityId</c> and not a team:
/// a player owns entities by team today (<c>EntityStorage.Team</c>), and its own state lives here.
/// </summary>
public readonly record struct PlayerId(uint Value)
{
	public static readonly PlayerId None = new(uint.MaxValue);

	public bool IsValid => Value != uint.MaxValue;

	public override string ToString() => IsValid ? $"player{Value}" : "none";
}

public enum PlayerStatus : byte
{
	Active = 0,
	/// <summary>Out of the match: every effect and capability is gone and nothing new is accepted; the record stays until <see cref="PlayerCommandKind.Leave"/>.</summary>
	Eliminated = 1,
}

/// <summary>One modifier of a <see cref="PlayerGrant"/>. The attribute meaning (build speed, income...) is the game's.</summary>
public readonly record struct PlayerModifier(
	AttributeId Attribute,
	ModifierOp Op,
	float Value,
	int Priority = 0,
	long ExpiresAtTick = ModifierSpec.NoExpiry);

/// <summary>
/// Everything one specialization, doctrine or commander grants a player or team: passive modifiers and
/// capability IDs (strategic abilities the game activates through its ability runtime). Revoking the grant
/// by its key removes all of it together.
/// </summary>
public sealed class PlayerGrant
{
	public PlayerGrant(IEnumerable<PlayerModifier>? modifiers = null, IEnumerable<string>? capabilities = null)
	{
		Modifiers = modifiers == null ? Array.Empty<PlayerModifier>() : new List<PlayerModifier>(modifiers).ToArray();
		Capabilities = capabilities == null ? Array.Empty<string>() : new List<string>(capabilities).ToArray();
	}

	public IReadOnlyList<PlayerModifier> Modifiers { get; }

	/// <summary>Capability IDs, normally the IDs of M10-02 ability definitions. Opaque to the core.</summary>
	public IReadOnlyList<string> Capabilities { get; }
}

public enum PlayerCommandKind : byte
{
	Join = 0,
	Leave,
	Eliminate,
	SetTeam,
	Grant,
	Revoke,
	TeamGrant,
	TeamRevoke,
	Activate,
}

/// <summary>Why a staged change was refused at the tick boundary. Nothing changes on a refusal.</summary>
public enum PlayerError : byte
{
	None = 0,
	InvalidPlayer,
	PlayerExists,
	UnknownPlayer,
	PlayerEliminated,
	/// <summary>A team grant targets a team with no active player.</summary>
	UnknownTeam,
	DuplicateGrant,
	UnknownGrant,
	/// <summary>A grant modifier or capability was rejected by the attribute system or is empty.</summary>
	InvalidGrant,
	/// <summary>The player (or its team) does not hold the capability.</summary>
	CapabilityNotHeld,
	NoExecutor,
	/// <summary>The executor (the ability runtime adapter) refused; see <see cref="PlayerCommandResult.Detail"/>.</summary>
	ExecutorRefused,
}

/// <summary>The outcome of one staged change, in staging order. Failed changes carry their reason.</summary>
public readonly record struct PlayerCommandResult(
	long Tick,
	PlayerCommandKind Kind,
	PlayerId Player,
	ushort Team,
	PlayerError Error,
	string Detail)
{
	public bool Succeeded => Error == PlayerError.None;
}

/// <summary>What the executor receives for a strategic activation.</summary>
public readonly record struct StrategicActivation(long Tick, PlayerId Player, ushort Team, string Capability, long Payload);

/// <summary>
/// The seam to the game's ability runtime (M10-02): validates cost and target, starts cooldowns, runs the
/// effect. The player context only checks that the player is active and holds the capability, then calls it
/// once, at the tick boundary, in staging order.
/// </summary>
public interface IStrategicExecutor
{
	bool TryExecute(in StrategicActivation activation, out string reason);
}
