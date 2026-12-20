namespace RTSFramework.Simulation;

using System;
using RTSFramework.Core;

/// <summary>Where a unit is on its path (M4-02). The navigation stage owns the meaning of the index.</summary>
public enum PathStatus : byte
{
	None = 0,
	Pending = 1,
	Following = 2,
	Arrived = 3,
	Blocked = 4,
}

/// <summary>
/// Structure-of-arrays storage for the simulation (C-12, M4-02): one packed array per component, all
/// indexed by <see cref="EntityId.Index"/>, so 10,000 units are about a dozen arrays and no per-unit
/// object. Components: transform (position x/y/z and yaw), velocity (x/y/z), team, radius, speed, path
/// state (status plus waypoint index) and a component mask.
///
/// Component mask: 64 bits (<see cref="ulong"/>), so at most <see cref="MaxComponents"/> = 64 components;
/// bit n is component n. Bits 0..<see cref="BuiltInComponents"/>-1 are the built-in components below;
/// the rest are free for later features. 2D worlds use x/z or x/y by convention and leave the third axis 0.
///
/// The arrays are the simulation's own: never hand them to presentation. Snapshots (M4-03) are the
/// boundary. The spans returned here are valid until the next growth (<see cref="Create"/> or
/// <see cref="EnsureCapacity"/>); do not hold them across a call that may allocate entities.
/// Not thread-safe: the simulation tick owns it.
/// </summary>
public sealed class EntityStorage
{
	public const int MaxComponents = 64;
	public const int BuiltInComponents = 6;

	public const ulong TransformBit = 1UL << 0;
	public const ulong VelocityBit = 1UL << 1;
	public const ulong TeamBit = 1UL << 2;
	public const ulong RadiusBit = 1UL << 3;
	public const ulong SpeedBit = 1UL << 4;
	public const ulong PathBit = 1UL << 5;

	/// <summary>Every built-in component, set on a unit by <see cref="Create"/>.</summary>
	public const ulong UnitMask = TransformBit | VelocityBit | TeamBit | RadiusBit | SpeedBit | PathBit;

	/// <summary>Bytes of component data per slot (the allocator adds 9 more).</summary>
	public const int BytesPerSlot =
		4 * sizeof(float)   // position x/y/z, yaw
		+ 3 * sizeof(float) // velocity
		+ sizeof(ushort)    // team
		+ sizeof(float)     // radius
		+ sizeof(float)     // speed
		+ sizeof(byte)      // path status
		+ sizeof(int)       // path waypoint index
		+ sizeof(ulong)     // component mask
		+ sizeof(uint);     // creation serial

	private readonly EntityIdAllocator _ids;
	private float[] _posX, _posY, _posZ, _yaw;
	private float[] _velX, _velY, _velZ;
	private ushort[] _team;
	private float[] _radius, _speed;
	private byte[] _pathStatus;
	private int[] _pathIndex;
	private ulong[] _mask;
	private uint[] _born; // creation serial per slot, so Live can skip slots (re)used during a pass
	private uint _serial;

	public EntityStorage(int initialCapacity = 64)
	{
		_ids = new EntityIdAllocator(initialCapacity);
		var n = _ids.Capacity;
		_posX = new float[n]; _posY = new float[n]; _posZ = new float[n]; _yaw = new float[n];
		_velX = new float[n]; _velY = new float[n]; _velZ = new float[n];
		_team = new ushort[n];
		_radius = new float[n]; _speed = new float[n];
		_pathStatus = new byte[n]; _pathIndex = new int[n];
		_mask = new ulong[n];
		_born = new uint[n];
	}

	public int Count => _ids.Count;
	public int Capacity => _ids.Capacity;
	public int HighWater => _ids.HighWater;

	/// <summary>Bytes held at the current capacity: component arrays plus the allocator.</summary>
	public long EstimatedBytes => EstimateBytes(Capacity);

	/// <summary>Bytes needed for <paramref name="capacity"/> slots (component arrays plus allocator).</summary>
	public static long EstimateBytes(int capacity) =>
		(long)capacity * (BytesPerSlot + sizeof(uint) + sizeof(bool) + sizeof(uint));

	/// <summary>Creates a unit with every built-in component set to the given values; Invalid when full.</summary>
	public EntityId Create(float x, float y, float z, ushort team, float radius, float speed)
	{
		var id = _ids.Allocate();
		if (!id.IsValid)
		{
			return id;
		}
		if (_ids.Capacity > _posX.Length)
		{
			GrowComponents(_ids.Capacity);
		}
		var i = (int)id.Index;
		_posX[i] = x; _posY[i] = y; _posZ[i] = z; _yaw[i] = 0;
		_velX[i] = 0; _velY[i] = 0; _velZ[i] = 0;
		_team[i] = team;
		_radius[i] = radius;
		_speed[i] = speed;
		_pathStatus[i] = (byte)PathStatus.None;
		_pathIndex[i] = 0;
		_mask[i] = UnitMask;
		_born[i] = ++_serial;
		return id;
	}

	/// <summary>Destroys <paramref name="id"/>: clears its mask and frees the index. False for a stale ID.</summary>
	public bool Destroy(EntityId id)
	{
		if (!_ids.IsAlive(id))
		{
			return false;
		}
		_mask[id.Index] = 0;
		return _ids.Free(id);
	}

	public bool IsAlive(EntityId id) => _ids.IsAlive(id);

	/// <summary>The array index for a live ID; false for an invalid or stale ID.</summary>
	public bool TryGetIndex(EntityId id, out int index)
	{
		index = (int)id.Index;
		return _ids.IsAlive(id);
	}

	/// <summary>Grows every array to at least <paramref name="capacity"/> slots; indices are preserved.</summary>
	public void EnsureCapacity(int capacity)
	{
		_ids.EnsureCapacity(capacity);
		if (_ids.Capacity > _posX.Length)
		{
			GrowComponents(_ids.Capacity);
		}
	}

	// Typed accessors by ID. A stale ID reads as default and writes nothing.

	public bool TryGetPosition(EntityId id, out float x, out float y, out float z)
	{
		if (TryGetIndex(id, out var i)) { x = _posX[i]; y = _posY[i]; z = _posZ[i]; return true; }
		x = y = z = 0;
		return false;
	}

	public bool SetPosition(EntityId id, float x, float y, float z)
	{
		if (!TryGetIndex(id, out var i)) { return false; }
		_posX[i] = x; _posY[i] = y; _posZ[i] = z;
		return true;
	}

	public bool TryGetVelocity(EntityId id, out float x, out float y, out float z)
	{
		if (TryGetIndex(id, out var i)) { x = _velX[i]; y = _velY[i]; z = _velZ[i]; return true; }
		x = y = z = 0;
		return false;
	}

	public bool SetVelocity(EntityId id, float x, float y, float z)
	{
		if (!TryGetIndex(id, out var i)) { return false; }
		_velX[i] = x; _velY[i] = y; _velZ[i] = z;
		return true;
	}

	public bool TryGetTeam(EntityId id, out ushort team)
	{
		if (TryGetIndex(id, out var i)) { team = _team[i]; return true; }
		team = 0;
		return false;
	}

	public bool SetTeam(EntityId id, ushort team)
	{
		if (!TryGetIndex(id, out var i)) { return false; }
		_team[i] = team;
		return true;
	}

	public bool TryGetRadius(EntityId id, out float radius)
	{
		if (TryGetIndex(id, out var i)) { radius = _radius[i]; return true; }
		radius = 0;
		return false;
	}

	public bool SetRadius(EntityId id, float radius)
	{
		if (!TryGetIndex(id, out var i)) { return false; }
		_radius[i] = radius;
		return true;
	}

	public bool TryGetSpeed(EntityId id, out float speed)
	{
		if (TryGetIndex(id, out var i)) { speed = _speed[i]; return true; }
		speed = 0;
		return false;
	}

	public bool SetSpeed(EntityId id, float speed)
	{
		if (!TryGetIndex(id, out var i)) { return false; }
		_speed[i] = speed;
		return true;
	}

	public bool TryGetPath(EntityId id, out PathStatus status, out int waypointIndex)
	{
		if (TryGetIndex(id, out var i)) { status = (PathStatus)_pathStatus[i]; waypointIndex = _pathIndex[i]; return true; }
		status = PathStatus.None;
		waypointIndex = 0;
		return false;
	}

	public bool SetPath(EntityId id, PathStatus status, int waypointIndex)
	{
		if (!TryGetIndex(id, out var i)) { return false; }
		_pathStatus[i] = (byte)status;
		_pathIndex[i] = waypointIndex;
		return true;
	}

	public ulong GetMask(EntityId id) => TryGetIndex(id, out var i) ? _mask[i] : 0;

	public bool SetMask(EntityId id, ulong mask)
	{
		if (!TryGetIndex(id, out var i)) { return false; }
		_mask[i] = mask;
		return true;
	}

	public bool HasComponents(EntityId id, ulong bits) => TryGetIndex(id, out var i) && (_mask[i] & bits) == bits;

	// Batch access for simulation stages: spans over slots [0, HighWater). Free slots have mask 0; skip
	// them with IsIndexAlive or the mask. Valid until the storage grows.

	public Span<float> PositionX => _posX.AsSpan(0, HighWater);
	public Span<float> PositionY => _posY.AsSpan(0, HighWater);
	public Span<float> PositionZ => _posZ.AsSpan(0, HighWater);
	public Span<float> Yaw => _yaw.AsSpan(0, HighWater);
	public Span<float> VelocityX => _velX.AsSpan(0, HighWater);
	public Span<float> VelocityY => _velY.AsSpan(0, HighWater);
	public Span<float> VelocityZ => _velZ.AsSpan(0, HighWater);
	public Span<ushort> Team => _team.AsSpan(0, HighWater);
	public Span<float> Radius => _radius.AsSpan(0, HighWater);
	public Span<float> Speed => _speed.AsSpan(0, HighWater);
	public Span<byte> PathStatuses => _pathStatus.AsSpan(0, HighWater);
	public Span<int> PathIndices => _pathIndex.AsSpan(0, HighWater);
	public ReadOnlySpan<ulong> Masks => _mask.AsSpan(0, HighWater);

	public bool IsIndexAlive(int index) => _ids.IsIndexAlive(index);

	public EntityId IdAt(int index) => _ids.IdAt(index);

	/// <summary>
	/// Allocation-free iteration over live slots whose mask contains <paramref name="required"/>:
	/// <c>foreach (var i in storage.Live(EntityStorage.UnitMask))</c>. The range is fixed at the start
	/// (HighWater then), each slot is checked when reached, so destroying the current or a later entity
	/// during iteration is safe (it is skipped or already visited) and entities created during iteration
	/// are not visited by this pass, including ones that reuse a slot freed ahead of the cursor.
	/// </summary>
	public LiveEnumerable Live(ulong required = 0) => new(this, required);

	public readonly struct LiveEnumerable
	{
		private readonly EntityStorage _storage;
		private readonly ulong _required;

		internal LiveEnumerable(EntityStorage storage, ulong required)
		{
			_storage = storage;
			_required = required;
		}

		public Enumerator GetEnumerator() => new(_storage, _required);
	}

	public struct Enumerator
	{
		private readonly EntityStorage _storage;
		private readonly ulong _required;
		private readonly int _end;
		private readonly uint _startSerial;
		private int _next;

		internal Enumerator(EntityStorage storage, ulong required)
		{
			_storage = storage;
			_required = required;
			_end = storage.HighWater;
			_startSerial = storage._serial;
			_next = 0;
			Current = -1;
		}

		public int Current { get; private set; }

		public bool MoveNext()
		{
			while (_next < _end)
			{
				var i = _next++;
				if (_storage._ids.IsIndexAlive(i) && _storage._born[i] <= _startSerial && (_storage._mask[i] & _required) == _required)
				{
					Current = i;
					return true;
				}
			}
			return false;
		}
	}

	private void GrowComponents(int n)
	{
		Array.Resize(ref _posX, n); Array.Resize(ref _posY, n); Array.Resize(ref _posZ, n); Array.Resize(ref _yaw, n);
		Array.Resize(ref _velX, n); Array.Resize(ref _velY, n); Array.Resize(ref _velZ, n);
		Array.Resize(ref _team, n);
		Array.Resize(ref _radius, n); Array.Resize(ref _speed, n);
		Array.Resize(ref _pathStatus, n); Array.Resize(ref _pathIndex, n);
		Array.Resize(ref _mask, n);
		Array.Resize(ref _born, n);
	}
}
