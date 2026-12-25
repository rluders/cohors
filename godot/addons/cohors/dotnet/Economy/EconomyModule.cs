#pragma warning disable IDE1006 // Method names are snake_case so GDScript can call them.
using System;
using Godot;
using Cohors.Core;

namespace Cohors.Economy;

/// <summary>
/// The Godot face of <see cref="ResourceEconomy"/> (C-17, M6-04). GDScript (CollectableComponent) creates
/// one by path, registers nodes with their packed EntityId and connects the two signals, which carry the
/// E-05 payloads. Stocks are created here and addressed by an int handle.
/// </summary>
public partial class EconomyModule : RefCounted
{
	[Signal] public delegate void resource_collectedEventHandler(long node, string type, int amount, int remaining, long collector);

	[Signal] public delegate void resource_depletedEventHandler(long node, string type);

	private readonly ResourceEconomy _economy = new();
	private readonly System.Collections.Generic.List<ResourceStock> _stocks = new();

	public EconomyModule()
	{
		_economy.Collected += e => EmitSignal(SignalName.resource_collected, e.Node.ToGodot(), e.Type, e.Amount, e.Remaining, e.Collector.ToGodot());
		_economy.Depleted += e => EmitSignal(SignalName.resource_depleted, e.Node.ToGodot(), e.Type);
	}

	public bool add_node(long id, string type, int amount) => _economy.AddNode(EntityId.FromGodot(id), type, amount);

	/// <summary>Registers a source holding several resource entries (parallel `types` and `amounts` arrays).</summary>
	public bool add_source(long id, string[] types, int[] amounts) =>
		BuildQuantities(types, amounts) is { } q && _economy.AddSource(EntityId.FromGodot(id), q);

	/// <summary>Host-chosen salvage for a wreck; the core never calls this on destruction.</summary>
	public bool add_salvage(long id, string[] types, int[] amounts) =>
		BuildQuantities(types, amounts) is { } q && _economy.AddSalvage(EntityId.FromGodot(id), q);

	public int remaining_of(long id, string type) => _economy.Remaining(EntityId.FromGodot(id), type);

	public long revision(long id) => _economy.Revision(EntityId.FromGodot(id));

	public bool is_depleted_of(long id, string type) => _economy.IsDepleted(EntityId.FromGodot(id), type);

	public bool remove_node(long id) => _economy.RemoveNode(EntityId.FromGodot(id));

	public bool has_node(long id) => _economy.HasNode(EntityId.FromGodot(id));

	public int remaining(long id) => _economy.Remaining(EntityId.FromGodot(id));

	public bool is_depleted(long id) => _economy.IsDepleted(EntityId.FromGodot(id));

	public int extract(long source, string type, int requested, long collector) =>
		_economy.Extract(EntityId.FromGodot(source), type, requested, EntityId.FromGodot(collector));

	public int deplete(long node, long collector) =>
		_economy.Deplete(EntityId.FromGodot(node), EntityId.FromGodot(collector));

	/// <summary>Creates a stock and returns its handle.</summary>
	public int create_stock(int capacity)
	{
		_stocks.Add(new ResourceStock(capacity < 0 ? ResourceStock.Unlimited : capacity));
		return _stocks.Count - 1;
	}

	public int stock_amount(int stock, string type) => Stock(stock)?.Amount(type) ?? 0;

	/// <summary>The per-type capacity of a stock (2147483647 when unlimited), or -1 for an unknown handle.</summary>
	public int stock_capacity(int stock) => Stock(stock)?.Capacity ?? -1;

	/// <summary>
	/// Changes a stock's capacity in place, so its handle stays valid. Shrinking below the content keeps it and
	/// refuses deposits until there is room. Returns false, changing nothing, for a negative capacity or an
	/// unknown handle; pass 2147483647 (`ResourceStock.Unlimited`) to remove the limit.
	/// </summary>
	public bool set_stock_capacity(int stock, int capacity)
	{
		if (capacity < 0 || Stock(stock) is not { } s)
		{
			return false;
		}
		s.SetCapacity(capacity);
		return true;
	}

	public int deposit(int stock, string type, int amount) => Stock(stock)?.Deposit(type, amount) ?? 0;

	public int withdraw(int stock, string type, int amount) => Stock(stock)?.Withdraw(type, amount) ?? 0;

	/// <summary>Moves up to `requested` of `type` into a stock; `expected_revision` &lt; 0 skips the revision check.</summary>
	public int extract_into(long source, string type, int stock, int requested, long collector, long expected_revision) =>
		Stock(stock) is { } s
			? _economy.ExtractInto(EntityId.FromGodot(source), type, s, requested, EntityId.FromGodot(collector), expected_revision >= 0 ? expected_revision : null)
			: 0;

	private static ResourceQuantity[]? BuildQuantities(string[] types, int[] amounts)
	{
		if (types.Length != amounts.Length)
		{
			return null;
		}
		var result = new ResourceQuantity[types.Length];
		for (var i = 0; i < types.Length; i++)
		{
			result[i] = new ResourceQuantity(types[i], amounts[i]);
		}
		return result;
	}

	/// <summary>The economy behind this module, for other C# faces (the harvest facade) that share it.</summary>
	internal ResourceEconomy Economy => _economy;

	/// <summary>The stock behind a handle, or null.</summary>
	internal ResourceStock? StockAt(int handle) => Stock(handle);

	private ResourceStock? Stock(int handle) => handle >= 0 && handle < _stocks.Count ? _stocks[handle] : null;
}
