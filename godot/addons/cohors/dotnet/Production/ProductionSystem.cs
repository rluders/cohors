namespace Cohors.Production;

using System;
using System.Collections.Generic;
using Cohors.Core;
using Cohors.Economy;

/// <summary>
/// Production for simulation entities (C-18, M6-05): one <see cref="ProductionQueue"/> per producer
/// <see cref="EntityId"/>, all advanced by <see cref="Step"/> once per simulation tick. Producers step in
/// registration order, so a replay reproduces the same event order. Not a Node, no <c>_process</c>: the
/// host that owns the tick (e.g. after <c>SimulationWorld.Step</c>) calls <see cref="Step"/>.
/// With a <see cref="PopulationLedger"/>, every queue reserves from it for the team it was registered with
/// (#343); a queue whose head item does not fit holds as <see cref="ProductionStatus.PopulationBlocked"/>
/// and retries each step.
/// </summary>
public sealed class ProductionSystem
{
	private readonly Dictionary<EntityId, ProductionQueue> _queues = new();
	private readonly List<ProductionQueue> _order = new();
	private readonly ProductionEventSink? _sink;

	public ProductionSystem(double stepSeconds, ProductionEventSink? sink = null, PopulationLedger? population = null)
	{
		if (!double.IsFinite(stepSeconds) || stepSeconds <= 0)
		{
			throw new ArgumentOutOfRangeException(nameof(stepSeconds), "step must be positive");
		}
		StepSeconds = stepSeconds;
		_sink = sink;
		Population = population;
	}

	/// <summary>The ledger every queue reserves from, or null for no population limit.</summary>
	public PopulationLedger? Population { get; }

	public double StepSeconds { get; }

	public ulong Tick { get; private set; }

	public int ProducerCount => _order.Count;

	/// <summary>
	/// Registers a producer whose items use <paramref name="team"/>'s population, or returns its existing
	/// queue. Null for an invalid ID.
	/// </summary>
	public ProductionQueue? Register(EntityId producer, ProductionPolicy? policy = null, int team = 0)
	{
		if (!producer.IsValid)
		{
			return null;
		}
		if (_queues.TryGetValue(producer, out var existing))
		{
			return existing;
		}
		var queue = new ProductionQueue(producer, policy, _sink, Population, team);
		_queues.Add(producer, queue);
		_order.Add(queue);
		return queue;
	}

	/// <summary>
	/// Removes a producer (it died or was sold). Its items are dropped and the population held by the item in
	/// progress is released; call <see cref="ProductionQueue.Clear"/> first to read a refund.
	/// </summary>
	public bool Unregister(EntityId producer)
	{
		if (!_queues.Remove(producer, out var queue))
		{
			return false;
		}
		queue.Clear();
		_order.Remove(queue);
		return true;
	}

	public ProductionQueue? Get(EntityId producer) => _queues.TryGetValue(producer, out var q) ? q : null;

	/// <summary>Advances every queue by one fixed step. Returns the items completed this tick.</summary>
	public int Step()
	{
		var completed = 0;
		for (var i = 0; i < _order.Count; i++)
		{
			completed += _order[i].Advance(StepSeconds);
		}
		Tick++;
		return completed;
	}
}
