namespace RTSFramework.Construction;

using RTSFramework.Core;

/// <summary>
/// Reserved -> UnderConstruction -> Completed; Reserved and UnderConstruction may become Cancelled or
/// Failed. Completed, Cancelled and Failed are final.
/// </summary>
public enum ConstructionState
{
	Reserved,
	UnderConstruction,
	Completed,
	Cancelled,
	Failed,
}

/// <summary>A read-only copy of a site. Safe to keep: it never changes after it is handed out.</summary>
public readonly record struct ConstructionSiteInfo(
	ConstructionSiteId Id, EntityId Owner, string DefinitionKey, PlacementPoint Position, double RotationRadians,
	ReservationToken Reservation, long RequiredWork, long CompletedWork, ConstructionState State, long Revision,
	object? Payload)
{
	/// <summary>0..1.</summary>
	public double Progress => RequiredWork <= 0 ? 0 : (double)CompletedWork / RequiredWork;

	public bool IsFinal => State is ConstructionState.Completed or ConstructionState.Cancelled or ConstructionState.Failed;
}

public enum ConstructionEventKind
{
	/// <summary>Placement committed; the footprint is reserved.</summary>
	Placed,
	/// <summary>First work arrived.</summary>
	Started,
	/// <summary>Work reached the requirement. The host now owns <see cref="ConstructionSiteInfo.Reservation"/>: spawn the building and bind it to the token.</summary>
	Completed,
	Cancelled,
	Failed,
}

/// <summary>
/// Transition-only event (no per-frame progress). <see cref="ReservationReleased"/> is true when a
/// Cancelled or Failed site's reservation was released; it is false for Completed (ownership moved to the
/// host) and false if the adapter reported the token was already gone.
/// </summary>
public readonly record struct ConstructionEvent(
	ConstructionEventKind Kind, ConstructionSiteInfo Site, ulong Tick, string Detail, bool ReservationReleased);

/// <summary>Where the system sends events. Synchronous, in order.</summary>
public delegate void ConstructionEventSink(in ConstructionEvent constructionEvent);

public enum ContributionStatus
{
	Applied,
	InvalidAmount,
	UnknownSite,
	/// <summary>Same builder, site and tick again.</summary>
	Duplicate,
	/// <summary>A tick older than one the site already accepted.</summary>
	StaleTick,
	InvalidBuilder,
}

/// <summary><see cref="Applied"/> is the work actually added, clamped to what was left.</summary>
public readonly record struct ContributionResult(ContributionStatus Status, long Applied, ConstructionSiteInfo Site)
{
	public bool Ok => Status == ContributionStatus.Applied;
}
