namespace Cohors.Production;

using System;
using System.Collections.Generic;
using Cohors.Core;
using Cohors.Economy;

/// <summary>
/// One producer's queue (C-18, M6-05): ordered items, one in progress at a time, progress that only
/// grows and stops at 1. Plain C#: no Godot types, no clock, no scenes. Time arrives through
/// <see cref="Advance"/>; a simulation host passes its fixed step, a Node host the physics step, so both
/// follow the same rules.
///
/// Events per call, in order: Queued; then (idle queue) Started; on <see cref="Advance"/>, per item
/// touched: Progress, then Completed, then the next item's Started. Time left over after a completion
/// carries into the next item, so a tick that crosses a boundary loses nothing. Each event fires once.
///
/// Population (#343): with a <see cref="PopulationLedger"/>, an item reserves its
/// <see cref="ProductionItem.Population"/> for the queue's team when it would start, not when it is
/// queued. If it does not fit, the queue holds in <see cref="ProductionStatus.PopulationBlocked"/>
/// (one Blocked event), keeps its items and retries on every <see cref="Advance"/>; time spent blocked does
/// not count. Cancelling the item in progress releases its reservation; completing it releases it right
/// before Completed, so the listener that spawns the unit adds it to the ledger in its place.
/// </summary>
public sealed class ProductionQueue
{
	/// <summary>Absorbs float drift so 30 steps of 1/30 s finish a 1 s item on the 30th, not the 31st.</summary>
	private const double Epsilon = 1e-9;

	private readonly List<ProductionItem> _items = new();
	private readonly ProductionPolicy _policy;
	private readonly ProductionEventSink? _sink;
	private double _elapsed;
	private double _lastProgress;
	private readonly PopulationLedger? _population;
	private bool _started;
	private bool _blocked;
	private int _reserved;

	/// <param name="population">Optional ledger the queue reserves from; null means no population limit.</param>
	/// <param name="team">The team whose population the queue's items use.</param>
	public ProductionQueue(
		EntityId producer,
		ProductionPolicy? policy = null,
		ProductionEventSink? sink = null,
		PopulationLedger? population = null,
		int team = 0)
	{
		_policy = policy ?? new ProductionPolicy();
		var problem = _policy.Validate();
		if (problem.Length > 0)
		{
			throw new ArgumentException(problem, nameof(policy));
		}
		Producer = producer;
		_sink = sink;
		_population = population;
		Team = team;
	}

	public EntityId Producer { get; }

	public int Team { get; }

	public PopulationLedger? Population => _population;

	/// <summary>Items held, the one in progress included.</summary>
	public int Count => _items.Count;

	public bool IsEmpty => _items.Count == 0;

	public bool IsFull => _items.Count >= _policy.MaxQueueSize;

	public int MaxQueueSize => _policy.MaxQueueSize;

	/// <summary>True while the head item has started (and holds its population).</summary>
	public bool IsProducing => _started;

	public ProductionStatus Status =>
		_items.Count == 0 ? ProductionStatus.Idle : _started ? ProductionStatus.Producing : ProductionStatus.PopulationBlocked;

	/// <summary>Population the item in progress holds in the ledger; 0 when blocked, idle or unbound.</summary>
	public int ReservedPopulation => _reserved;

	/// <summary>Progress of the item in progress, 0..1; 0 when empty.</summary>
	public double Progress => _items.Count == 0 ? 0 : ProgressOf(_items[0]);

	/// <summary>Seconds the item in progress has accumulated.</summary>
	public double Elapsed => _elapsed;

	public ProductionItem this[int index] => _items[index];

	public bool TryPeek(out ProductionItem item)
	{
		if (_items.Count == 0)
		{
			item = default;
			return false;
		}
		item = _items[0];
		return true;
	}

	/// <summary>
	/// Appends <paramref name="item"/>. A full queue or an invalid item (negative, NaN or infinite
	/// duration, negative cost or population) is rejected and the queue does not change; the caller warns.
	/// Population is not checked here: an item waits for capacity only when it would start.
	/// </summary>
	public EnqueueStatus Enqueue(ProductionItem item)
	{
		if (!double.IsFinite(item.DurationSeconds) || item.DurationSeconds < 0 || item.Cost < 0 || item.Population < 0)
		{
			return EnqueueStatus.InvalidItem;
		}
		if (IsFull)
		{
			return EnqueueStatus.Full;
		}
		_items.Add(item.Kind == null ? item with { Kind = "" } : item);
		var index = _items.Count - 1;
		Raise(ProductionEventKind.Queued, _items[index], 0, index);
		if (_items.Count == 1)
		{
			TryStartActive();
		}
		return EnqueueStatus.Accepted;
	}

	/// <summary>
	/// Advances the item in progress by <paramref name="seconds"/>. Non-positive or non-finite values do
	/// nothing. A population-blocked queue first retries its head item and advances only if it started.
	/// Returns the number of items completed.
	/// </summary>
	public int Advance(double seconds)
	{
		if (_items.Count == 0 || !double.IsFinite(seconds) || seconds <= 0)
		{
			return 0;
		}
		if (!_started && !TryStartActive())
		{
			return 0;
		}
		var completed = 0;
		var remaining = seconds;
		while (_items.Count > 0)
		{
			var item = _items[0];
			var needed = item.DurationSeconds - _elapsed;
			if (remaining < needed - Epsilon)
			{
				_elapsed += remaining;
				EmitProgress(item);
				break;
			}
			remaining = Math.Max(0, remaining - needed);
			_elapsed = item.DurationSeconds;
			EmitProgress(item);
			_items.RemoveAt(0);
			_elapsed = 0;
			_lastProgress = 0;
			completed++;
			ReleaseActive();
			Raise(ProductionEventKind.Completed, item, 1, 0);
			// A Completed listener may have queued into the now empty queue, which started that item already
			// (and reserved its population): starting it again would reserve twice and release once.
			if (_items.Count > 0 && !_started && !TryStartActive())
			{
				break;
			}
		}
		return completed;
	}

	/// <summary>
	/// Removes the item at <paramref name="index"/> (0 = in progress). Cancelling the active item releases
	/// its population and starts the next one from zero (or blocks it). The refund is
	/// <c>floor(cost * CancelRefundFraction)</c>, so 0 by default.
	/// </summary>
	public CancelResult Cancel(int index = 0)
	{
		if (index < 0 || index >= _items.Count)
		{
			return CancelResult.None;
		}
		var item = _items[index];
		_items.RemoveAt(index);
		if (index == 0)
		{
			_elapsed = 0;
			_lastProgress = 0;
			ReleaseActive();
			if (_items.Count > 0)
			{
				TryStartActive();
			}
		}
		var refund = (long)Math.Floor(item.Cost * _policy.CancelRefundFraction);
		return new CancelResult(true, item, refund);
	}

	/// <summary>Cancels everything; returns the summed refund (0 unless the policy refunds).</summary>
	public long Clear()
	{
		long refund = 0;
		while (_items.Count > 0)
		{
			refund += Cancel(_items.Count - 1).RefundAmount;
		}
		return refund;
	}

	private double ProgressOf(ProductionItem item) =>
		item.DurationSeconds <= 0 ? 0 : Math.Min(1.0, _elapsed / item.DurationSeconds);

	/// <summary>Starts the head item if its population fits; otherwise holds (one Blocked per hold).</summary>
	private bool TryStartActive()
	{
		_elapsed = 0;
		_lastProgress = 0;
		var item = _items[0];
		if (_population != null && !_population.TryReserve(Team, item.Population))
		{
			if (!_blocked)
			{
				_blocked = true;
				Raise(ProductionEventKind.Blocked, item, 0, 0);
			}
			return false;
		}
		_reserved = _population != null ? item.Population : 0;
		_started = true;
		_blocked = false;
		Raise(ProductionEventKind.Started, item, 0, 0);
		return true;
	}

	/// <summary>Ends the head item's hold: gives its reservation back and clears the blocked state.</summary>
	private void ReleaseActive()
	{
		if (_reserved > 0)
		{
			_population?.Release(Team, _reserved);
		}
		_reserved = 0;
		_started = false;
		_blocked = false;
	}

	private void EmitProgress(ProductionItem item)
	{
		// A zero-duration item is done the moment time reaches it, so its progress is 1.
		var progress = item.DurationSeconds <= 0 ? 1.0 : ProgressOf(item);
		if (progress <= _lastProgress)
		{
			return;
		}
		_lastProgress = progress;
		Raise(ProductionEventKind.Progress, item, progress, 0);
	}

	private void Raise(ProductionEventKind kind, ProductionItem item, double progress, int index)
	{
		var e = new ProductionEvent(kind, Producer, item, progress, index);
		_sink?.Invoke(in e);
	}
}
