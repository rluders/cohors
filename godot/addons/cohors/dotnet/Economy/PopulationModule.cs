#pragma warning disable IDE1006 // Method names are snake_case so GDScript can call them.
using Godot;
using Cohors.Core;

namespace Cohors.Economy;

/// <summary>
/// The Godot face of <see cref="PopulationLedger"/> (#343). GDScript creates one by name
/// (<c>PopulationModule.new()</c>), keeps it in step with the world (<c>add</c> on spawn or construction
/// complete, <c>remove</c> on death) and hands it to each <c>ProductionComponent.use_population</c>. <c>population_changed</c> fires once per change of a team's numbers.
/// </summary>
[GlobalClass]
public partial class PopulationModule : RefCounted
{
	[Signal] public delegate void population_changedEventHandler(int team, int used, int capacity);

	private readonly PopulationLedger _ledger = new();

	public PopulationModule()
	{
		_ledger.Changed += e => EmitSignal(SignalName.population_changed, e.Team, e.Used, e.Capacity);
	}

	/// <summary>Registers an entity; false for an invalid or known id, a negative team or amount.</summary>
	public bool add(long entity, int team, int provides, int costs) =>
		_ledger.Add(EntityId.FromGodot(entity), team, provides, costs);

	public bool remove(long entity) => _ledger.Remove(EntityId.FromGodot(entity));

	public bool has(long entity) => _ledger.Contains(EntityId.FromGodot(entity));

	/// <summary>Takes a registered entity out of its team's numbers or puts it back (#455, a downed unit). False when it is not registered.</summary>
	public bool set_counted(long entity, bool counted) => _ledger.SetCounted(EntityId.FromGodot(entity), counted);

	public bool is_counted(long entity) => _ledger.IsCounted(EntityId.FromGodot(entity));

	public int capacity(int team) => _ledger.Capacity(team);

	public int used(int team) => _ledger.Used(team);

	public int reserved(int team) => _ledger.Reserved(team);

	public int available(int team) => _ledger.Available(team);

	public bool can_afford(int team, int amount) => _ledger.CanAfford(team, amount);

	public int get_hard_maximum() => _ledger.HardMaximum;

	public bool set_hard_maximum(int hard_maximum) => _ledger.SetHardMaximum(hard_maximum);

	/// <summary>The ledger behind this module, for other C# faces (ProductionModel) that share it.</summary>
	internal PopulationLedger Ledger => _ledger;
}
