using System;
using System.Collections.Generic;

namespace RTSFramework.Navigation.Grid;

/// <summary>
/// A bounded cache of <see cref="FlowField"/>s (M2-07). The key is the goal cell plus the diagonal
/// policy, and an entry is valid only while every chunk it depends on keeps its revision
/// (<see cref="FlowField.IsCurrent"/>); a stale entry is dropped and rebuilt. Eviction is least
/// recently used, keeping at most <see cref="MaxEntries"/> fields and <see cref="MaxBytes"/> bytes.
/// A single field larger than <see cref="MaxBytes"/> is returned but not cached. One cache serves
/// one grid; giving it another grid clears it. Main thread only.
/// </summary>
public sealed class FlowFieldCache
{
	public const int DefaultMaxEntries = 32;
	public const long DefaultMaxBytes = 16L * 1024 * 1024;

	private readonly Dictionary<(CellCoord Goal, DiagonalPolicy Policy), LinkedListNode<FlowField>> _entries = new();
	private readonly LinkedList<FlowField> _lru = new();
	private NavigationWorld? _world;

	public FlowFieldCache(int maxEntries = DefaultMaxEntries, long maxBytes = DefaultMaxBytes)
	{
		if (maxEntries < 1 || maxBytes < 1)
		{
			throw new ArgumentOutOfRangeException(nameof(maxEntries), "the cache needs room for at least one field");
		}
		MaxEntries = maxEntries;
		MaxBytes = maxBytes;
	}

	public int MaxEntries { get; }
	public long MaxBytes { get; }
	public int Count => _entries.Count;
	public long Bytes { get; private set; }
	public long Hits { get; private set; }
	public long Misses { get; private set; }
	public long Invalidations { get; private set; }
	public long Evictions { get; private set; }

	/// <summary>The current field for the goal: cached when still valid, else built (and cached). Null for an invalid goal.</summary>
	public FlowField? Get(NavigationWorld world, CellCoord goal, DiagonalPolicy diagonals)
	{
		ArgumentNullException.ThrowIfNull(world);
		if (!ReferenceEquals(world, _world))
		{
			Clear();
			_world = world;
		}
		var key = (goal, diagonals);
		if (_entries.TryGetValue(key, out var node))
		{
			if (node.Value.IsCurrent(world))
			{
				Hits++;
				_lru.Remove(node);
				_lru.AddFirst(node);
				return node.Value;
			}
			Invalidations++;
			Remove(key, node);
		}
		Misses++;
		var field = FlowField.Build(world, goal, diagonals);
		if (field == null || field.Bytes > MaxBytes)
		{
			return field;
		}
		while (_entries.Count >= MaxEntries || Bytes + field.Bytes > MaxBytes)
		{
			var oldest = _lru.Last!;
			Remove((oldest.Value.Goal, oldest.Value.Diagonals), oldest);
			Evictions++;
		}
		_entries[key] = _lru.AddFirst(field);
		Bytes += field.Bytes;
		return field;
	}

	public void Clear()
	{
		_entries.Clear();
		_lru.Clear();
		Bytes = 0;
		_world = null;
	}

	private void Remove((CellCoord, DiagonalPolicy) key, LinkedListNode<FlowField> node)
	{
		_entries.Remove(key);
		_lru.Remove(node);
		Bytes -= node.Value.Bytes;
	}
}
