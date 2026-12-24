namespace Cohors.Unlocks;

using System;

/// <summary>
/// Owner scope of unlock state (M10-06). Wraps the integer team the combat and command code already use, so a
/// future host can introduce a separate player key without reinterpreting team numbers.
/// </summary>
public readonly record struct TeamId(int Value)
{
	public override string ToString() => $"team:{Value}";
}

/// <summary>Stable, game-authored identity of one unlockable capability or definition. Empty is invalid.</summary>
public readonly record struct UnlockId(string Value)
{
	public bool IsValid => !string.IsNullOrEmpty(Value);

	public override string ToString() => IsValid ? $"unlock:{Value}" : "unlock:invalid";
}

public enum UnlockRequestKind
{
	Unlock,
	Revoke,
}

/// <summary>
/// A request to change one (team, unlock) pair. <see cref="ExpectedRevision"/> null means "whatever it is now";
/// a value makes the request fail with <see cref="UnlockStatus.StaleRevision"/> unless it equals the current one.
/// </summary>
public readonly record struct UnlockRequest(
	TeamId Team, UnlockId Unlock, UnlockRequestKind Kind, ulong? ExpectedRevision = null)
{
	public static UnlockRequest Unlocking(TeamId team, UnlockId unlock, ulong? expectedRevision = null) =>
		new(team, unlock, UnlockRequestKind.Unlock, expectedRevision);

	public static UnlockRequest Revoking(TeamId team, UnlockId unlock, ulong? expectedRevision = null) =>
		new(team, unlock, UnlockRequestKind.Revoke, expectedRevision);
}

/// <summary>Outcome of one request. Only <see cref="Unlocked"/> and <see cref="Revoked"/> change state.</summary>
public enum UnlockStatus
{
	/// <summary>Committed: locked -> unlocked.</summary>
	Unlocked,
	/// <summary>Committed: unlocked -> locked.</summary>
	Revoked,
	/// <summary>No change: it was already unlocked.</summary>
	AlreadyUnlocked,
	/// <summary>No change: it was already locked.</summary>
	AlreadyLocked,
	/// <summary>No change: the ID is not a registered definition.</summary>
	UnknownUnlock,
	/// <summary>No change: <see cref="UnlockRequest.ExpectedRevision"/> did not match the current revision.</summary>
	StaleRevision,
}

/// <summary>
/// Result of one staged request, in input order. <see cref="Revision"/> is the pair's revision after the request
/// (for <see cref="UnlockStatus.StaleRevision"/>, the current one the caller should retry with).
/// </summary>
public readonly record struct UnlockResult(int Index, UnlockRequest Request, UnlockStatus Status, ulong Revision)
{
	public bool Changed => Status is UnlockStatus.Unlocked or UnlockStatus.Revoked;
}

/// <summary>
/// A committed transition. Delivered after the whole step committed, in request order, once per transition.
/// <see cref="Sequence"/> counts events from 1.
/// </summary>
public readonly record struct UnlockEvent(
	ulong Sequence, ulong Tick, TeamId Team, UnlockId Unlock, bool IsUnlocked, ulong Revision);

/// <summary>Where unlock transitions are sent.</summary>
public delegate void UnlockEventSink(in UnlockEvent unlockEvent);
