namespace Cohors.Production;

using System;
using Cohors.Core;

/// <summary>
/// What a queue holds (C-18). The module never knows what an item is: <see cref="Handle"/> is the
/// caller's opaque key (a GDScript wrapper keeps the PackedScene under it), <see cref="Kind"/> a free
/// label. Producing an item means reporting completion; whoever listens spawns the result.
/// <see cref="Population"/> is what the produced entity will cost in its team's population (#343): the
/// queue reserves it when the item starts, so 0 never waits for capacity.
/// </summary>
public readonly record struct ProductionItem(int Handle, string Kind, double DurationSeconds, long Cost = 0, int Population = 0);

/// <summary>
/// Queue rules as data (C-18). The cancel refund is zero unless this says otherwise: the module does not
/// touch an economy, it reports <see cref="CancelResult.RefundAmount"/> for the listener to apply (C-17).
/// </summary>
public sealed record ProductionPolicy
{
	public const int DefaultMaxQueueSize = 5;

	/// <summary>Most items a queue holds, the one in progress included.</summary>
	public int MaxQueueSize { get; init; } = DefaultMaxQueueSize;

	/// <summary>Fraction of <see cref="ProductionItem.Cost"/> given back on cancel, 0..1.</summary>
	public double CancelRefundFraction { get; init; }

	/// <summary>"" when valid, else the reason.</summary>
	public string Validate()
	{
		if (MaxQueueSize < 1)
		{
			return "MaxQueueSize must be at least 1";
		}
		if (double.IsNaN(CancelRefundFraction) || CancelRefundFraction < 0 || CancelRefundFraction > 1)
		{
			return "CancelRefundFraction must be within 0..1";
		}
		return "";
	}
}

/// <summary>
/// E-06 event kinds. One tick raises them in this order: Queued, Started (or Blocked), Progress, Completed,
/// then the next item's Started (or Blocked).
/// </summary>
public enum ProductionEventKind
{
	Queued,
	Started,
	Progress,
	Completed,
	/// <summary>The item at the head cannot start: its population does not fit. Raised once per hold.</summary>
	Blocked,
}

/// <summary>What the queue is doing.</summary>
public enum ProductionStatus
{
	Idle,
	Producing,
	/// <summary>The head item waits for population capacity; it starts on the first advance that fits it.</summary>
	PopulationBlocked,
}

/// <summary>
/// One E-06 event. <see cref="Index"/> is the position in the queue at the moment of the event (0 =
/// active item). <see cref="Progress"/> is 0..1 and is 0 for Queued/Started, 1 for Completed.
/// </summary>
public readonly record struct ProductionEvent(
	ProductionEventKind Kind, EntityId Producer, ProductionItem Item, double Progress, int Index);

public enum EnqueueStatus
{
	Accepted,
	Full,
	InvalidItem,
}

/// <summary>Outcome of a cancel. Nothing is refunded unless the policy says so.</summary>
public readonly record struct CancelResult(bool Cancelled, ProductionItem Item, long RefundAmount)
{
	public static readonly CancelResult None = new(false, default, 0);
}

/// <summary>Where a queue sends E-06 events. Synchronous, in order.</summary>
public delegate void ProductionEventSink(in ProductionEvent productionEvent);
