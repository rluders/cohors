using System;
using System.Collections.Generic;

namespace Cohors.Economy;

/// <summary>
/// A stockpile or player wallet (C-17, M6-04): amounts per resource type behind an optional capacity.
/// It is not a resource node: a node is a world entity that gives resources up and runs out; a stock
/// holds what an owner already has and refuses what does not fit. Amounts are integers.
/// <see cref="Changed"/> reports every deposit or withdrawal that changes an amount (#406), and
/// <see cref="CapacityChanged"/> every change of the capacity (#493).
/// </summary>
public sealed class ResourceStock
{
	private readonly Dictionary<string, int> _amounts = new();

	/// <summary>Per-type capacity; <see cref="Unlimited"/> (the default) never refuses a deposit.</summary>
	public int Capacity { get; private set; }

	public const int Unlimited = int.MaxValue;

	/// <summary>
	/// Raised once for each deposit or withdrawal that changes an amount, with the type, the new amount and
	/// the signed change. A refused or zero change raises nothing; a capacity change raises nothing either,
	/// since it never changes an amount (it raises <see cref="CapacityChanged"/>).
	/// </summary>
	public event Action<string, int, int>? Changed;

	/// <summary>
	/// Raised with the new capacity each time <see cref="SetCapacity"/> changes it; setting the same value, or a
	/// refused negative one, raises nothing (#493).
	/// </summary>
	public event Action<int>? CapacityChanged;

	public ResourceStock(int capacity = Unlimited)
	{
		SetCapacity(capacity);
	}

	/// <summary>
	/// Changes the per-type capacity, for storage that grows or shrinks during a match. Shrinking below what a
	/// type holds keeps the content: that type accepts no deposit until withdrawals bring it under the capacity.
	/// A negative capacity throws and leaves the stock unchanged. Raises <see cref="CapacityChanged"/> when the
	/// value really changes.
	/// </summary>
	public void SetCapacity(int capacity)
	{
		if (capacity < 0)
		{
			throw new ArgumentOutOfRangeException(nameof(capacity), "capacity cannot be negative");
		}
		if (capacity == Capacity)
		{
			return;
		}
		Capacity = capacity;
		CapacityChanged?.Invoke(capacity);
	}

	public int Amount(string type) => _amounts.TryGetValue(type, out var amount) ? amount : 0;

	/// <summary>How much more of <paramref name="type"/> fits; 0 when the stock holds more than its capacity.</summary>
	public int Room(string type) => Math.Max(Capacity - Amount(type), 0);

	/// <summary>Adds up to <paramref name="amount"/>; returns what was accepted (0 for amount &lt;= 0 or a full stock).</summary>
	public int Deposit(string type, int amount)
	{
		if (amount <= 0 || string.IsNullOrEmpty(type))
		{
			return 0;
		}
		var accepted = Math.Min(amount, Room(type));
		if (accepted > 0)
		{
			_amounts[type] = Amount(type) + accepted;
			Changed?.Invoke(type, _amounts[type], accepted);
		}
		return accepted;
	}

	/// <summary>Removes up to <paramref name="amount"/>; returns what was actually taken.</summary>
	public int Withdraw(string type, int amount)
	{
		if (amount <= 0)
		{
			return 0;
		}
		var taken = Math.Min(amount, Amount(type));
		if (taken > 0)
		{
			_amounts[type] = Amount(type) - taken;
			Changed?.Invoke(type, _amounts[type], -taken);
		}
		return taken;
	}
}
