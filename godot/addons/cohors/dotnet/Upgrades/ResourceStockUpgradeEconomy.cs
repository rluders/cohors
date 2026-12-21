namespace RTSFramework.Upgrades;

using System;
using System.Collections.Generic;
using RTSFramework.Economy;
using RTSFramework.Unlocks;

/// <summary>
/// <see cref="IUpgradeEconomy"/> over the public C-17 <see cref="ResourceStock"/>: one stock per team, cost lines
/// name resource types. A reservation withdraws the whole cost immediately (all or nothing) and remembers what it
/// took; commit forgets the hold, release deposits it back. Nothing outside <see cref="ResourceStock"/>'s public
/// surface is used. Refund of a release is exact unless the stock was filled meanwhile (capacity), in which case
/// the overflow is reported by <see cref="LostOnRelease"/> rather than silently dropped.
/// </summary>
public sealed class ResourceStockUpgradeEconomy : IUpgradeEconomy
{
	private readonly Func<TeamId, ResourceStock?> _stockOf;
	private readonly Dictionary<long, (ResourceStock Stock, List<UpgradeCostLine> Taken)> _holds = new();
	private long _next;

	/// <summary>Amount that could not be returned because the stock had no room (0 in normal operation).</summary>
	public long LostOnRelease { get; private set; }

	public int OpenReservations => _holds.Count;

	public ResourceStockUpgradeEconomy(Func<TeamId, ResourceStock?> stockOf)
	{
		_stockOf = stockOf ?? throw new ArgumentNullException(nameof(stockOf));
	}

	public bool TryReserve(TeamId team, IReadOnlyList<UpgradeCostLine> cost, out long reservation)
	{
		reservation = 0;
		var stock = _stockOf(team);
		if (stock == null)
		{
			return false;
		}
		var needed = new Dictionary<string, long>();
		foreach (var line in cost)
		{
			needed[line.Resource] = needed.GetValueOrDefault(line.Resource) + line.Amount;
		}
		foreach (var (type, amount) in needed)
		{
			if (amount > int.MaxValue || stock.Amount(type) < amount)
			{
				return false;
			}
		}
		var taken = new List<UpgradeCostLine>(needed.Count);
		foreach (var (type, amount) in needed)
		{
			if (amount > 0)
			{
				taken.Add(new UpgradeCostLine(type, stock.Withdraw(type, (int)amount)));
			}
		}
		reservation = ++_next;
		_holds[reservation] = (stock, taken);
		return true;
	}

	public bool Commit(long reservation) => _holds.Remove(reservation);

	public void Release(long reservation)
	{
		if (!_holds.Remove(reservation, out var hold))
		{
			return;
		}
		foreach (var line in hold.Taken)
		{
			var back = hold.Stock.Deposit(line.Resource, (int)line.Amount);
			LostOnRelease += line.Amount - back;
		}
	}
}
