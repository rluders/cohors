#pragma warning disable IDE1006 // Contract method names are snake_case so GDScript can call them.
using Godot;
using Cohors.Core;
using Cohors.Economy;

namespace Cohors.Production;

/// <summary>
/// GDScript-facing handle on one <see cref="ProductionQueue"/> (C-18, M6-05). Items are opaque
/// integer handles: the GDScript side keeps what each handle means (a PackedScene) and spawns it when
/// <c>completed</c> fires. This class never instantiates a scene. Signals mirror E-06 and fire once per
/// event, in queue order.
/// </summary>
[GlobalClass]
public partial class ProductionModel : RefCounted
{
	[Signal] public delegate void queuedEventHandler(long handle, int index);
	[Signal] public delegate void startedEventHandler(long handle);
	[Signal] public delegate void progressEventHandler(long handle, double progress);
	[Signal] public delegate void completedEventHandler(long handle);
	/// <summary>The head item waits for population capacity (#343); <c>started</c> follows when it fits.</summary>
	[Signal] public delegate void blockedEventHandler(long handle);

	private ProductionQueue _queue;
	private EntityId _producer = EntityId.Invalid;
	private ProductionPolicy _policy = new();
	private PopulationLedger? _population;
	private int _team;

	public ProductionModel()
	{
		_queue = new ProductionQueue(EntityId.Invalid, null, OnEvent);
	}

	/// <summary>Sets the producer and rules; replaces any queued items. Returns false for bad rules.</summary>
	public bool configure(long producer, int max_queue_size, double cancel_refund_fraction)
	{
		var policy = new ProductionPolicy { MaxQueueSize = max_queue_size, CancelRefundFraction = cancel_refund_fraction };
		if (policy.Validate().Length > 0)
		{
			GD.PushWarning($"ProductionModel: {policy.Validate()}");
			return false;
		}
		_producer = EntityId.FromGodot(producer);
		_policy = policy;
		Rebuild();
		return true;
	}

	/// <summary>
	/// Makes items reserve from <paramref name="population"/> (a <c>PopulationModule</c>) for
	/// <paramref name="team"/>; null removes the limit. Replaces any queued items, releasing what they held.
	/// False (with a warning) when <paramref name="population"/> is not a PopulationModule.
	/// </summary>
	public bool use_population(GodotObject? population, int team)
	{
		if (population != null && population is not PopulationModule)
		{
			GD.PushWarning("ProductionModel: use_population needs a PopulationModule.");
			return false;
		}
		_population = (population as PopulationModule)?.Ledger;
		_team = team;
		Rebuild();
		return true;
	}

	/// <summary>Queues an item. False (with a warning) when the queue is full or the item is invalid.</summary>
	public bool enqueue(long handle, string kind, double duration_seconds, long cost) =>
		enqueue_with_population(handle, kind, duration_seconds, cost, 0);

	/// <summary>
	/// Queues an item whose produced unit costs <paramref name="population"/> (checked when it would start,
	/// see <see cref="use_population"/>). False (with a warning) when the queue is full or the item is invalid.
	/// </summary>
	public bool enqueue_with_population(long handle, string kind, double duration_seconds, long cost, int population)
	{
		var status = _queue.Enqueue(new ProductionItem((int)handle, kind, duration_seconds, cost, population));
		switch (status)
		{
			case EnqueueStatus.Full:
				GD.PushWarning("Production queue is full.");
				return false;
			case EnqueueStatus.InvalidItem:
				GD.PushWarning("Production item has an invalid duration, cost or population.");
				return false;
			default:
				return true;
		}
	}

	/// <summary>Advances the item in progress; returns items completed.</summary>
	public int advance(double seconds) => _queue.Advance(seconds);

	/// <summary>Cancels the item at <paramref name="index"/> (0 = in progress); returns the refund amount, -1 when no such item.</summary>
	public long cancel(int index)
	{
		var result = _queue.Cancel(index);
		return result.Cancelled ? result.RefundAmount : -1;
	}

	public long clear() => _queue.Clear();
	public int get_count() => _queue.Count;
	public int get_max_size() => _queue.MaxQueueSize;
	public bool is_full() => _queue.IsFull;
	public bool is_empty() => _queue.IsEmpty;
	public bool is_producing() => _queue.IsProducing;
	/// <summary>True while the head item waits for population capacity.</summary>
	public bool is_population_blocked() => _queue.Status == ProductionStatus.PopulationBlocked;
	/// <summary><see cref="ProductionStatus"/> as an int: 0 idle, 1 producing, 2 population blocked.</summary>
	public int get_status() => (int)_queue.Status;
	public double get_progress() => _queue.Progress;

	/// <summary>Handle at <paramref name="index"/>, or -1.</summary>
	public long get_handle(int index) => index >= 0 && index < _queue.Count ? _queue[index].Handle : -1;

	private void Rebuild()
	{
		_queue.Clear();
		_queue = new ProductionQueue(_producer, _policy, OnEvent, _population, _team);
	}

	private void OnEvent(in ProductionEvent e)
	{
		switch (e.Kind)
		{
			case ProductionEventKind.Queued:
				EmitSignal(SignalName.queued, e.Item.Handle, e.Index);
				break;
			case ProductionEventKind.Started:
				EmitSignal(SignalName.started, e.Item.Handle);
				break;
			case ProductionEventKind.Progress:
				EmitSignal(SignalName.progress, e.Item.Handle, e.Progress);
				break;
			case ProductionEventKind.Completed:
				EmitSignal(SignalName.completed, e.Item.Handle);
				break;
			case ProductionEventKind.Blocked:
				EmitSignal(SignalName.blocked, e.Item.Handle);
				break;
		}
	}
}
