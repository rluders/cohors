#pragma warning disable IDE1006 // Method names are snake_case so GDScript can call them.
using System;
using Godot;
using Cohors.Core;

namespace Cohors.Economy;

/// <summary>
/// The Godot face of <see cref="ResourceEconomy"/> (C-17, M6-04). GDScript creates one by name
/// (<c>EconomyModule.new()</c>; CollectableComponent loads it by path, see there), registers nodes with
/// their packed EntityId and connects the two signals, which carry the E-05 payloads.
/// Stocks are created here and addressed by an int handle; a team can own one stock (<c>create_team_stock</c>,
/// <c>stock_of_team</c>). <c>stock_changed</c> fires once for each deposit or withdrawal that changes a stock,
/// whichever path made it (<c>deposit</c>, <c>withdraw</c>, <c>extract_into</c>, a harvest drop-off); the host
/// forwards it as <c>GameEvents.STOCK_CHANGED</c> (#406). <c>stock_capacity_changed</c> fires when a stock's
/// capacity really changes, whichever path changed it (<c>set_stock_capacity</c>, or C# through the stock), so an
/// interface follows the storage limit at once (#493).
/// </summary>
[GlobalClass]
public partial class EconomyModule : RefCounted
{
	[Signal] public delegate void resource_collectedEventHandler(long node, string type, int amount, int remaining, long collector);

	[Signal] public delegate void resource_depletedEventHandler(long node, string type);

	/// <summary>A stock's amount of `type` changed to `amount`; `delta` is the signed change, never 0.</summary>
	[Signal] public delegate void stock_changedEventHandler(int stock, string type, int amount, int delta);

	/// <summary>
	/// A stock's per-type capacity changed to `capacity` (2147483647 when unlimited); `team_of_stock(stock)` gives
	/// its owner. Never fires for the same value.
	/// </summary>
	[Signal] public delegate void stock_capacity_changedEventHandler(int stock, int capacity);

	private readonly ResourceEconomy _economy = new();
	private readonly System.Collections.Generic.List<ResourceStock> _stocks = new();
	private readonly System.Collections.Generic.Dictionary<int, int> _teamStocks = new();
	private readonly System.Collections.Generic.Dictionary<int, int> _stockTeams = new();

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
		var stock = new ResourceStock(capacity < 0 ? ResourceStock.Unlimited : capacity);
		var handle = _stocks.Count;
		_stocks.Add(stock);
		stock.Changed += (type, amount, delta) => EmitSignal(SignalName.stock_changed, handle, type, amount, delta);
		stock.CapacityChanged += capacity => EmitSignal(SignalName.stock_capacity_changed, handle, capacity);
		return handle;
	}

	/// <summary>
	/// Creates the stock of `team` (a negative capacity is unlimited, as in <c>create_stock</c>) and returns its
	/// handle, or -1, creating nothing, for a negative team or a team that already has one.
	/// </summary>
	public int create_team_stock(int team, int capacity)
	{
		if (team < 0 || _teamStocks.ContainsKey(team))
		{
			return -1;
		}
		var handle = create_stock(capacity);
		_teamStocks[team] = handle;
		_stockTeams[handle] = team;
		return handle;
	}

	/// <summary>The handle of the stock `team` owns, or -1 when it has none.</summary>
	public int stock_of_team(int team) => _teamStocks.TryGetValue(team, out var handle) ? handle : -1;

	/// <summary>The team that owns a stock, or -1 for a stock without a team or an unknown handle.</summary>
	public int team_of_stock(int stock) => _stockTeams.TryGetValue(stock, out var team) ? team : -1;

	public int stock_amount(int stock, string type) => Stock(stock)?.Amount(type) ?? 0;

	/// <summary>The per-type capacity of a stock (2147483647 when unlimited), or -1 for an unknown handle.</summary>
	public int stock_capacity(int stock) => Stock(stock)?.Capacity ?? -1;

	/// <summary>
	/// Changes a stock's capacity in place, so its handle stays valid. Shrinking below the content keeps it and
	/// refuses deposits until there is room. Returns false, changing nothing, for a negative capacity or an
	/// unknown handle; pass 2147483647 (`ResourceStock.Unlimited`) to remove the limit. Emits
	/// <c>stock_capacity_changed</c> when the value really changes.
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
