namespace RTSFramework.Simulation;

using System;
using RTSFramework.Core;

/// <summary>
/// The EntityId allocator (C-01, M4-02): stable index, generation bump on free, invalid sentinel, and a
/// LIFO free list. A freed index is reissued with the next generation, so a stale ID never resolves to
/// the new occupant. A slot whose generation reached <see cref="EntityId.MaxGeneration"/> is retired on
/// free instead of wrapping, like the GDScript <c>EntityRegistry</c>.
/// Not thread-safe: the simulation tick owns it.
/// </summary>
public sealed class EntityIdAllocator
{
	private uint[] _generations;
	private bool[] _alive;
	private uint[] _free;
	private int _freeCount;
	private int _highWater;

	public EntityIdAllocator(int initialCapacity = 64)
	{
		ArgumentOutOfRangeException.ThrowIfNegative(initialCapacity);
		_generations = new uint[initialCapacity];
		_alive = new bool[initialCapacity];
		_free = new uint[initialCapacity];
	}

	/// <summary>Live entities.</summary>
	public int Count { get; private set; }

	/// <summary>Slots allocated in the arrays; indices below this never move when it grows.</summary>
	public int Capacity => _generations.Length;

	/// <summary>One past the highest index ever issued; iteration runs below it.</summary>
	public int HighWater => _highWater;

	/// <summary>Allocates an ID, reusing the most recently freed index first. Invalid when no index is left.</summary>
	public EntityId Allocate()
	{
		uint index;
		if (_freeCount > 0)
		{
			index = _free[--_freeCount];
			_generations[index] = EntityId.NextGeneration(_generations[index]);
		}
		else
		{
			if (_highWater > EntityId.MaxIndex)
			{
				return EntityId.Invalid;
			}
			if (_highWater == _generations.Length)
			{
				Grow(Math.Max(_generations.Length * 2, 16));
			}
			index = (uint)_highWater++;
			_generations[index] = EntityId.FirstGeneration;
		}
		_alive[index] = true;
		Count++;
		return new EntityId(index, _generations[index]);
	}

	/// <summary>Frees <paramref name="id"/>. False for an invalid, stale, or already freed ID.</summary>
	public bool Free(EntityId id)
	{
		if (!IsAlive(id))
		{
			return false;
		}
		_alive[id.Index] = false;
		Count--;
		if (_generations[id.Index] < EntityId.MaxGeneration)
		{
			_free[_freeCount++] = id.Index;
		}
		return true;
	}

	/// <summary>True when <paramref name="id"/> is the current, live ID of its index.</summary>
	public bool IsAlive(EntityId id) =>
		id.IsValid && id.Index < (uint)_highWater && _alive[id.Index] && _generations[id.Index] == id.Generation;

	/// <summary>True when the slot at <paramref name="index"/> holds a live entity.</summary>
	public bool IsIndexAlive(int index) => (uint)index < (uint)_highWater && _alive[index];

	/// <summary>The current ID of a live slot; Invalid when the slot is free.</summary>
	public EntityId IdAt(int index) =>
		IsIndexAlive(index) ? new EntityId((uint)index, _generations[index]) : EntityId.Invalid;

	/// <summary>Grows every array to at least <paramref name="capacity"/> slots; indices are preserved.</summary>
	public void EnsureCapacity(int capacity)
	{
		if (capacity > _generations.Length)
		{
			Grow(capacity);
		}
	}

	/// <summary>Bytes held by the allocator arrays (generations, alive flags, free list).</summary>
	public long EstimatedBytes => (long)Capacity * (sizeof(uint) + sizeof(bool) + sizeof(uint));

	private void Grow(int capacity)
	{
		Array.Resize(ref _generations, capacity);
		Array.Resize(ref _alive, capacity);
		Array.Resize(ref _free, capacity);
	}
}
