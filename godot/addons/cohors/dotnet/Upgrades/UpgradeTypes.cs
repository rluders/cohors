namespace Cohors.Upgrades;

using System;
using System.Collections.Generic;
using Cohors.Attributes;
using Cohors.Core;
using Cohors.Unlocks;

/// <summary>Stable, game-authored identity of one upgrade. Empty is invalid.</summary>
public readonly record struct UpgradeId(string Value)
{
	public bool IsValid => !string.IsNullOrEmpty(Value);

	public override string ToString() => IsValid ? $"upgrade:{Value}" : "upgrade:invalid";
}

/// <summary>
/// Where an upgrade lands. The two scopes are independent policies: <see cref="ExistingEntities"/> installs
/// effects on the entities the request names now; <see cref="FutureProduction"/> records a team policy that
/// production reads when it enqueues later items. Neither touches the other's targets. An entity created after
/// the commit gets the modifiers through <see cref="UpgradeSystem.ApplyToNewEntity"/>.
/// </summary>
[Flags]
public enum UpgradeScope : byte
{
	None = 0,
	ExistingEntities = 1,
	FutureProduction = 2,
}

public enum UpgradeRepeatPolicy : byte
{
	/// <summary>Applies once per team; a second request is rejected as <see cref="UpgradeStatus.AlreadyApplied"/>.</summary>
	OneTime = 0,
	/// <summary>Applies again each time, up to <see cref="UpgradeDefinition.MaxApplications"/> (0 = no cap).</summary>
	Repeatable = 1,
}

/// <summary>One line of an upgrade's price. The framework never interprets <see cref="Resource"/>: the economy adapter does.</summary>
public readonly record struct UpgradeCostLine(string Resource, long Amount);

/// <summary>
/// An M10-01 modifier installed on the target entities. <see cref="AppliesTo"/> narrows it to one kind of entity
/// (the game's own label, "footman"), read through the system's <c>kindOf</c> adapter; "" means every target.
/// </summary>
public readonly record struct UpgradeModifier(AttributeId Attribute, ModifierOp Op, float Value, int Priority = 0, string AppliesTo = "");

/// <summary>
/// One entry of the team production policy (consumed by C-18 hosts through <see cref="ProductionUpgradePolicies"/>).
/// <see cref="Key"/> is the game's own label ("build_time_scale"); <see cref="ProducerKind"/> narrows it to one kind of
/// producer, "" meaning every producer of the team.
/// </summary>
public readonly record struct UpgradeProductionEffect(string Key, float Value, string ProducerKind = "");

/// <summary>What a capability effect is installed for: one application of one upgrade.</summary>
public readonly record struct UpgradeInstall(
	TeamId Team, UpgradeId Upgrade, UpgradeScope Scope, IReadOnlyList<EntityId> Targets, int Application);

/// <summary>
/// An effect that goes through a public capability contract instead of a modifier (unlock an ability, grant a
/// flag...). <see cref="Install"/> returns false (or throws) to fail the whole transaction; <see cref="Remove"/>
/// undoes one install, both for rollback and for an explicit revoke. Neither may inspect the economy.
/// </summary>
public interface IUpgradeCapabilityEffect
{
	bool Install(in UpgradeInstall install);

	void Remove(in UpgradeInstall install);
}

/// <summary>
/// The economy side of the transaction (C-17 adapter). The framework passes the definition's cost through and
/// learns only whether it could be held, committed or given back; it never reads stock levels.
/// </summary>
public interface IUpgradeEconomy
{
	/// <summary>Holds the cost for the team. False when it cannot be paid; nothing is held then.</summary>
	bool TryReserve(TeamId team, IReadOnlyList<UpgradeCostLine> cost, out long reservation);

	/// <summary>Makes the held cost final. False leaves the hold in place for <see cref="Release"/>.</summary>
	bool Commit(long reservation);

	/// <summary>Gives a held, uncommitted cost back.</summary>
	void Release(long reservation);
}

/// <summary>
/// An immutable, game-authored upgrade. The framework stores and executes it; it defines no tree, era or
/// balance. <see cref="Revision"/> changes whenever the game edits the definition, so a request built from an
/// older copy fails as stale. <see cref="SourceKey"/> is the stable key the modifiers carry as their owner.
/// </summary>
public sealed class UpgradeDefinition
{
	public UpgradeDefinition(
		UpgradeId id,
		ulong revision,
		ulong sourceKey,
		UpgradeScope scopes,
		UpgradeRepeatPolicy repeat = UpgradeRepeatPolicy.OneTime,
		int maxApplications = 0,
		string exclusiveGroup = "",
		bool revocable = false,
		IEnumerable<UpgradeCostLine>? cost = null,
		IEnumerable<UpgradeModifier>? modifiers = null,
		IEnumerable<UpgradeProductionEffect>? production = null,
		IEnumerable<IUpgradeCapabilityEffect>? capabilities = null,
		UnlockId unlock = default,
		string requirementId = "")
	{
		Id = id;
		Unlock = unlock;
		RequirementId = requirementId ?? "";
		Revision = revision;
		SourceKey = sourceKey;
		Scopes = scopes;
		Repeat = repeat;
		MaxApplications = repeat == UpgradeRepeatPolicy.OneTime ? 1 : maxApplications;
		ExclusiveGroup = exclusiveGroup ?? "";
		Revocable = revocable;
		Cost = cost == null ? Array.Empty<UpgradeCostLine>() : new List<UpgradeCostLine>(cost).ToArray();
		Modifiers = modifiers == null ? Array.Empty<UpgradeModifier>() : new List<UpgradeModifier>(modifiers).ToArray();
		Production = production == null ? Array.Empty<UpgradeProductionEffect>() : new List<UpgradeProductionEffect>(production).ToArray();
		Capabilities = capabilities == null ? Array.Empty<IUpgradeCapabilityEffect>() : new List<IUpgradeCapabilityEffect>(capabilities).ToArray();
	}

	public UpgradeId Id { get; }
	public ulong Revision { get; }
	public ulong SourceKey { get; }
	/// <summary>The scopes a request may ask for. Modifiers need <see cref="UpgradeScope.ExistingEntities"/>, production effects <see cref="UpgradeScope.FutureProduction"/>.</summary>
	public UpgradeScope Scopes { get; }
	public UpgradeRepeatPolicy Repeat { get; }
	/// <summary>Most applications per team; 0 means no cap. Always 1 for <see cref="UpgradeRepeatPolicy.OneTime"/>.</summary>
	public int MaxApplications { get; }
	/// <summary>Upgrades sharing a non-empty group exclude each other per team. "" = no group.</summary>
	public string ExclusiveGroup { get; }
	/// <summary>Whether a revoke request is accepted. Revoking never refunds.</summary>
	public bool Revocable { get; }
	/// <summary>The #236 unlock a team must hold to take this upgrade; default (no ID) = not gated by unlock state.</summary>
	public UnlockId Unlock { get; }
	/// <summary>The #218 requirement id the gate must pass for the team; "" = no prerequisite.</summary>
	public string RequirementId { get; }
	public IReadOnlyList<UpgradeCostLine> Cost { get; }
	public IReadOnlyList<UpgradeModifier> Modifiers { get; }
	public IReadOnlyList<UpgradeProductionEffect> Production { get; }
	public IReadOnlyList<IUpgradeCapabilityEffect> Capabilities { get; }

	/// <summary>"" when valid, else the reason.</summary>
	public string Validate()
	{
		if (!Id.IsValid) { return "the upgrade needs a non-empty ID"; }
		if (Scopes == UpgradeScope.None || (Scopes & ~(UpgradeScope.ExistingEntities | UpgradeScope.FutureProduction)) != 0)
		{
			return "Scopes must name ExistingEntities, FutureProduction or both";
		}
		if (MaxApplications < 0) { return "MaxApplications cannot be negative"; }
		if (Modifiers.Count > 0 && (Scopes & UpgradeScope.ExistingEntities) == 0)
		{
			return "modifiers need the ExistingEntities scope";
		}
		if (Production.Count > 0 && (Scopes & UpgradeScope.FutureProduction) == 0)
		{
			return "production effects need the FutureProduction scope";
		}
		foreach (var line in Cost)
		{
			if (string.IsNullOrEmpty(line.Resource) || line.Amount <= 0) { return "a cost line needs a resource and a positive amount"; }
		}
		foreach (var m in Modifiers)
		{
			if (!float.IsFinite(m.Value)) { return "a modifier value must be finite"; }
		}
		foreach (var p in Production)
		{
			if (string.IsNullOrEmpty(p.Key) || !float.IsFinite(p.Value)) { return "a production effect needs a key and a finite value"; }
		}
		foreach (var c in Capabilities)
		{
			if (c == null) { return "a capability effect cannot be null"; }
		}
		return "";
	}
}

public enum UpgradeRequestKind : byte
{
	Apply,
	Revoke,
}

/// <summary>
/// A request, staged until the next tick boundary. <see cref="ExpectedRevision"/> null means "whatever it is
/// now"; a value fails the request as stale unless it equals the definition's revision.
/// <see cref="Targets"/> names the entities for <see cref="UpgradeScope.ExistingEntities"/> and must be empty
/// otherwise; a future-production application is team-wide. <see cref="Paid"/> (#480): the cost was charged before
/// the request (research charged when it was queued), so applying it reserves and commits nothing; whoever charged
/// it refunds a refused one.
/// </summary>
public sealed record UpgradeRequest(
	TeamId Team,
	UpgradeId Upgrade,
	UpgradeRequestKind Kind,
	UpgradeScope Scope,
	IReadOnlyList<EntityId> Targets,
	ulong? ExpectedRevision = null)
{
	/// <summary>Already paid: an apply skips the economy (no <c>Unaffordable</c>, no charge).</summary>
	public bool Paid { get; init; }

	public static UpgradeRequest Applying(TeamId team, UpgradeId upgrade, UpgradeScope scope,
		IEnumerable<EntityId>? targets, ulong? expectedRevision = null) =>
		new(team, upgrade, UpgradeRequestKind.Apply, scope,
			targets == null ? Array.Empty<EntityId>() : new List<EntityId>(targets).ToArray(), expectedRevision);

	public static UpgradeRequest Revoking(TeamId team, UpgradeId upgrade, ulong? expectedRevision = null) =>
		new(team, upgrade, UpgradeRequestKind.Revoke, UpgradeScope.None, Array.Empty<EntityId>(), expectedRevision);
}

/// <summary>Outcome of one request. Only <see cref="Applied"/> and <see cref="Revoked"/> change state; every other status leaves the attribute set, the policies, the economy and the counters untouched.</summary>
public enum UpgradeStatus : byte
{
	Applied,
	Revoked,
	UnknownUpgrade,
	StaleRevision,
	/// <summary>One-time upgrade already applied for the team.</summary>
	AlreadyApplied,
	/// <summary>Repeatable upgrade at <see cref="UpgradeDefinition.MaxApplications"/>.</summary>
	CapReached,
	/// <summary>Another upgrade of the same exclusive group is applied for the team.</summary>
	ExclusiveGroupConflict,
	Locked,
	PrerequisiteFailed,
	/// <summary>The scope is empty or not offered by the definition.</summary>
	UnsupportedScope,
	/// <summary>The target list does not fit the scope, or a target is invalid or duplicated.</summary>
	InvalidTarget,
	Unaffordable,
	/// <summary>An effect failed to install; everything installed so far was removed and the cost released.</summary>
	EffectFailed,
	/// <summary>The economy refused to commit the held cost; the effects were removed and the cost released.</summary>
	CommitFailed,
	/// <summary>Revoke of an upgrade the team has not applied.</summary>
	NotApplied,
	NotRevocable,
}

public readonly record struct UpgradeResult(int Index, UpgradeRequest Request, UpgradeStatus Status, int Applications, string Detail = "")
{
	public bool Changed => Status is UpgradeStatus.Applied or UpgradeStatus.Revoked;
}

/// <summary>A committed apply or revoke. Delivered after the whole step, in request order. <see cref="Sequence"/> counts from 1.</summary>
public readonly record struct UpgradeEvent(
	ulong Sequence, ulong Tick, TeamId Team, UpgradeId Upgrade, bool IsApplied, int Applications, UpgradeScope Scope);

public delegate void UpgradeEventSink(in UpgradeEvent upgradeEvent);
