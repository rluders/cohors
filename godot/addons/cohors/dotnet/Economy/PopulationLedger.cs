using System;
using System.Collections.Generic;
using Cohors.Core;

namespace Cohors.Economy;

/// <summary>
/// E-05 population: one team's numbers changed. <see cref="Used"/> counts living consumers and the
/// reservations of items in production; <see cref="Capacity"/> is the providers' sum, capped at the
/// ledger's hard maximum. <see cref="Used"/> can exceed <see cref="Capacity"/> after a provider dies.
/// </summary>
public readonly record struct PopulationChanged(int Team, int Used, int Capacity);

/// <summary>
/// Population (supply) capacity per team (#343). Every entity declares what it <c>provides</c> (a house, a
/// depot) and what it <c>costs</c> (a unit); a team's capacity is the sum of its providers, never above
/// <see cref="HardMaximum"/>, and its used count the sum of its consumers plus what production has reserved.
/// <para>
/// The host keeps the ledger in step with the world: <see cref="Add"/> when a unit spawns or a building's
/// construction completes (a site under construction provides nothing), <see cref="Remove"/> when it dies.
/// Production reserves on start (<see cref="TryReserve"/>) and releases on cancel or right before the item
/// completes, so the host's <see cref="Add"/> of the produced unit takes the reservation's place.
/// </para>
/// <para>
/// When a provider dies the capacity drops and can fall below what is used: nothing is killed, production
/// simply cannot start a costing item until capacity frees up again. Plain C#, keyed by EntityId and an
/// integer team (negative teams are neutral and have no population).
/// </para>
/// </summary>
public sealed class PopulationLedger
{
	public const int DefaultHardMaximum = 200;

	private readonly record struct Entry(int Team, int Provides, int Costs, bool Counted = true);

	private sealed class Totals
	{
		public long Provided;
		public long Consumed;
		public long Reserved;
	}

	private readonly Dictionary<EntityId, Entry> _entities = new();
	private readonly Dictionary<int, Totals> _teams = new();

	public PopulationLedger(int hardMaximum = DefaultHardMaximum)
	{
		if (hardMaximum < 0)
		{
			throw new ArgumentOutOfRangeException(nameof(hardMaximum), "hard maximum must not be negative");
		}
		HardMaximum = hardMaximum;
	}

	/// <summary>Raised after a team's used count or capacity changed, once per call that changed it.</summary>
	public event Action<PopulationChanged>? Changed;

	/// <summary>The most capacity any team can have, whatever its providers add up to.</summary>
	public int HardMaximum { get; private set; }

	/// <summary>
	/// Changes the cap; teams whose capacity changes raise <see cref="Changed"/>. False (no change) for a
	/// negative value.
	/// </summary>
	public bool SetHardMaximum(int hardMaximum)
	{
		if (hardMaximum < 0)
		{
			return false;
		}
		var before = new List<(int Team, int Capacity)>();
		foreach (var team in _teams.Keys)
		{
			before.Add((team, Capacity(team)));
		}
		HardMaximum = hardMaximum;
		foreach (var (team, capacity) in before)
		{
			if (Capacity(team) != capacity)
			{
				Raise(team);
			}
		}
		return true;
	}

	public int EntityCount => _entities.Count;

	/// <summary>
	/// Registers <paramref name="entity"/> for <paramref name="team"/>. False for an invalid or already
	/// registered ID, a negative team or a negative amount; nothing changes then.
	/// </summary>
	public bool Add(EntityId entity, int team, int provides, int costs)
	{
		if (!entity.IsValid || team < 0 || provides < 0 || costs < 0 || _entities.ContainsKey(entity))
		{
			return false;
		}
		_entities.Add(entity, new Entry(team, provides, costs));
		var totals = TotalsOf(team);
		totals.Provided += provides;
		totals.Consumed += costs;
		if (provides != 0 || costs != 0)
		{
			Raise(team);
		}
		return true;
	}

	/// <summary>Unregisters a dead or removed entity. False when it was not registered.</summary>
	public bool Remove(EntityId entity)
	{
		if (!_entities.Remove(entity, out var entry))
		{
			return false;
		}
		if (!entry.Counted)
		{
			return true;
		}
		var totals = TotalsOf(entry.Team);
		totals.Provided -= entry.Provides;
		totals.Consumed -= entry.Costs;
		if (entry.Provides != 0 || entry.Costs != 0)
		{
			Raise(entry.Team);
		}
		return true;
	}

	/// <summary>
	/// Takes a registered entity out of its team's numbers, or puts it back (#455: a downed unit that does not count).
	/// It stays registered, so <see cref="Remove"/> still works and subtracts nothing twice. False when it is not
	/// registered; a call that changes nothing returns true.
	/// </summary>
	public bool SetCounted(EntityId entity, bool counted)
	{
		if (!_entities.TryGetValue(entity, out var entry))
		{
			return false;
		}
		if (entry.Counted == counted)
		{
			return true;
		}
		_entities[entity] = entry with { Counted = counted };
		int sign = counted ? 1 : -1;
		var totals = TotalsOf(entry.Team);
		totals.Provided += sign * entry.Provides;
		totals.Consumed += sign * entry.Costs;
		if (entry.Provides != 0 || entry.Costs != 0)
		{
			Raise(entry.Team);
		}
		return true;
	}

	/// <summary>False for an entity taken out with <see cref="SetCounted"/> or not registered.</summary>
	public bool IsCounted(EntityId entity) => _entities.TryGetValue(entity, out var entry) && entry.Counted;

	public bool Contains(EntityId entity) => _entities.ContainsKey(entity);

	/// <summary>Sum of the team's providers, capped at <see cref="HardMaximum"/>.</summary>
	public int Capacity(int team) => _teams.TryGetValue(team, out var t) ? (int)Math.Min(t.Provided, HardMaximum) : 0;

	/// <summary>Living consumers plus reservations.</summary>
	public int Used(int team) => _teams.TryGetValue(team, out var t) ? Clamp(t.Consumed + t.Reserved) : 0;

	/// <summary>What production holds for items in progress.</summary>
	public int Reserved(int team) => _teams.TryGetValue(team, out var t) ? Clamp(t.Reserved) : 0;

	/// <summary>Capacity minus used; negative after a provider died.</summary>
	public int Available(int team) => Capacity(team) - Used(team);

	/// <summary>True when <paramref name="amount"/> more fits. A zero amount always fits.</summary>
	public bool CanAfford(int team, int amount) => amount <= 0 || (team >= 0 && amount <= Available(team));

	/// <summary>
	/// Holds <paramref name="amount"/> for <paramref name="team"/> if it fits. A zero amount succeeds without a
	/// change; a negative amount, a negative team or an amount that does not fit returns false.
	/// </summary>
	public bool TryReserve(int team, int amount)
	{
		if (amount < 0 || team < 0)
		{
			return false;
		}
		if (amount == 0)
		{
			return true;
		}
		if (!CanAfford(team, amount))
		{
			return false;
		}
		TotalsOf(team).Reserved += amount;
		Raise(team);
		return true;
	}

	/// <summary>Gives back a reservation. Never releases more than the team holds.</summary>
	public void Release(int team, int amount)
	{
		if (amount <= 0 || !_teams.TryGetValue(team, out var totals) || totals.Reserved == 0)
		{
			return;
		}
		totals.Reserved -= Math.Min(amount, totals.Reserved);
		Raise(team);
	}

	private Totals TotalsOf(int team)
	{
		if (!_teams.TryGetValue(team, out var totals))
		{
			totals = new Totals();
			_teams.Add(team, totals);
		}
		return totals;
	}

	private static int Clamp(long value) => (int)Math.Clamp(value, 0, int.MaxValue);

	private void Raise(int team) => Changed?.Invoke(new PopulationChanged(team, Used(team), Capacity(team)));
}
