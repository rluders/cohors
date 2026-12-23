namespace RTSFramework.Simulation;

using System;
using System.Collections.Generic;
using RTSFramework.Core;
using RTSFramework.Movement;

/// <summary>
/// How a new Move, Wander, AttackMove or Hold order meets the orders a unit already holds (M8-02, #340). Stop is its own
/// <see cref="SimCommandKind"/>: it cancels the active order and every pending one.
/// </summary>
public enum OrderPolicy : byte
{
	/// <summary>Cancel the active order and every pending one; the new order becomes active. The default, and what an immediate order always did.</summary>
	Replace = 0,
	/// <summary>Join the tail of the pending queue; the new order is active at once when the unit is idle. A full queue rejects it and keeps the others.</summary>
	Append = 1,
	/// <summary>Cancel the active order only; the new order becomes active and the pending orders keep their place behind it.</summary>
	Interrupt = 2,
}

/// <summary>What the queue does with the pending orders when the active one fails.</summary>
public enum OrderFailurePolicy : byte
{
	/// <summary>Drop the failed order and start the next pending one.</summary>
	SkipFailed = 0,
	/// <summary>Cancel every pending order (reason <see cref="OrderReasons.QueueStopped"/>) and go idle.</summary>
	StopQueue = 1,
}

/// <summary>Where an order is in its life. Only <see cref="Queued"/> and <see cref="Active"/> are live.</summary>
public enum OrderState : byte
{
	Queued = 0,
	Active = 1,
	Completed = 2,
	Failed = 3,
	Cancelled = 4,
}

/// <summary>The order lifecycle events a world records (M8-02). Each order produces <c>Queued</c> or <c>Started</c>, then exactly one terminal event.</summary>
public enum OrderEventKind : byte
{
	/// <summary>Accepted behind an active order.</summary>
	Queued = 0,
	/// <summary>Became the active order; the unit's executor takes over.</summary>
	Started = 1,
	Completed = 2,
	/// <summary>The active order could not be carried out (see the reason).</summary>
	Failed = 3,
	Cancelled = 4,
	/// <summary>Refused at submission, before it got an order ID (stale unit, invalid order, full queue).</summary>
	Rejected = 5,
}

/// <summary>Reason codes carried by order events.</summary>
public static class OrderReasons
{
	public const string None = "";
	public const string Replaced = "replaced";
	public const string Interrupted = "interrupted";
	public const string Stopped = "stopped";
	public const string QueueStopped = "queue_stopped";
	public const string Unroutable = "unroutable";
	public const string QueueFull = "queue_full";
	public const string StaleRecipient = "stale_recipient";
	public const string InvalidOrder = "invalid_order";
	/// <summary>An Engage for a unit whose active order is not an AttackMove (#340).</summary>
	public const string NotAttackMoving = "not_attack_moving";
}

/// <summary>One lifecycle event. <see cref="Sequence"/> is the world-wide index of the command that created the order.</summary>
public readonly record struct OrderEvent(ulong Tick, OrderEventKind Kind, EntityId Entity, ulong OrderId, ulong Sequence,
	SimCommandKind Command, string Reason);

/// <summary>A read-only view of one order of a unit, for inspection.</summary>
public readonly record struct OrderInfo(ulong OrderId, ulong Sequence, SimCommandKind Kind, OrderState State, Vec2 Target, float Radius);

/// <summary>
/// The persistent order of one unit: intent only. It names no executor; the world hands the active order
/// to its movement executor when it starts, and observes completion or failure from the outside.
/// </summary>
internal readonly record struct Order(ulong Id, ulong Sequence, SimCommandKind Kind, Vec2 Target, float Radius);

/// <summary>
/// A unit's order state: at most one active order and a bounded FIFO of pending ones. Pure data and
/// transitions; it knows nothing of the world, events or tasks (M8-02). Allocated on a unit's first order.
/// </summary>
internal sealed class OrderQueue
{
	private readonly List<Order> _pending = new();

	public bool HasActive { get; private set; }

	public Order Active { get; private set; }

	public int PendingCount => _pending.Count;

	public Order PendingAt(int index) => _pending[index];

	public bool IsIdle => !HasActive && _pending.Count == 0;

	public void Activate(Order order)
	{
		Active = order;
		HasActive = true;
	}

	public void ClearActive() => HasActive = false;

	/// <summary>False when <paramref name="capacity"/> pending orders are already waiting; nothing changes then.</summary>
	public bool TryEnqueue(Order order, int capacity)
	{
		if (_pending.Count >= capacity)
		{
			return false;
		}
		_pending.Add(order);
		return true;
	}

	/// <summary>Removes and returns the oldest pending order.</summary>
	public bool TryDequeue(out Order order)
	{
		if (_pending.Count == 0)
		{
			order = default;
			return false;
		}
		order = _pending[0];
		_pending.RemoveAt(0);
		return true;
	}

	public void ClearPending() => _pending.Clear();
}
