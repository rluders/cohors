namespace Cohors.Simulation;

using System;
using Cohors.Core;

/// <summary>
/// One entity's presentation state (snapshot schema v2). Positions are simulation-plane (x, y); <see cref="Height"/>
/// is the elevation above the plane (3D y). 2D presentation ignores it.
/// </summary>
public readonly record struct SnapshotEntity(float X, float Y, float Facing, ushort Team, float Radius, byte VisualState,
	float Height = 0f);

/// <summary>The snapshot schema. Bump <see cref="Version"/> and append fields only; never reorder.</summary>
public static class SnapshotSchema
{
	/// <summary>Schema version of the packed layout in docs/simulation-snapshot.md.</summary>
	public const int Version = 2;

	/// <summary>
	/// Per-slot arrays, in layout order: id u64, x f32, y f32, prev_x f32, prev_y f32, facing f32, team u16,
	/// radius f32, visual_state u8, height f32, prev_height f32 (v2).
	/// </summary>
	public static readonly string[] Fields =
		{ "id", "x", "y", "prev_x", "prev_y", "facing", "team", "radius", "visual_state", "height", "prev_height" };
}

/// <summary>
/// SnapshotBuffer (C-13, M4-03): two packed (structure-of-arrays) buffers indexed by <c>EntityId.Index</c>.
/// The simulation writes the "next" buffer between <see cref="BeginTick"/> and <see cref="Commit"/>;
/// presentation reads the "current" buffer through <see cref="Current"/>. <see cref="Commit"/> swaps the
/// indices, builds the dirty lists and raises <see cref="SimulationTicked"/> and <see cref="SnapshotReady"/>
/// once each (E-09), never per entity.
///
/// Consistency: readers only ever see a fully committed tick. A <see cref="SnapshotView"/> stays valid until
/// the next <see cref="BeginTick"/> after the one that follows it (one full tick of slack); take a new view
/// after each <see cref="SnapshotReady"/>. The simulation is single-writer; a reader on another thread must
/// take its view from the <see cref="SnapshotReady"/> callback or after it has observed it.
///
/// Dirty reporting is by value: an entity is dirty only if its stored state differs from the previous
/// snapshot. Spawned, changed and despawned IDs are separate lists. A slot reused in one tick reports
/// the old ID as despawned and the new one as spawned. When the touched IDs exceed
/// <see cref="FullThreshold"/> of the live entities, the lists are empty and <see cref="SnapshotView.IsFull"/>
/// is set: the reader resyncs from the whole snapshot.
/// </summary>
public sealed class SnapshotBuffer
{
	internal sealed class Buffer
	{
		public ulong[] Ids;
		public float[] X, Y, PrevX, PrevY, Facing, Radius, Height, PrevHeight;
		public ushort[] Team;
		public byte[] Visual;

		public Buffer(int capacity)
		{
			Ids = new ulong[capacity];
			X = new float[capacity]; Y = new float[capacity];
			PrevX = new float[capacity]; PrevY = new float[capacity];
			Facing = new float[capacity]; Radius = new float[capacity];
			Team = new ushort[capacity]; Visual = new byte[capacity];
			Height = new float[capacity]; PrevHeight = new float[capacity];
		}

		public void Resize(int capacity)
		{
			Array.Resize(ref Ids, capacity);
			Array.Resize(ref X, capacity); Array.Resize(ref Y, capacity);
			Array.Resize(ref PrevX, capacity); Array.Resize(ref PrevY, capacity);
			Array.Resize(ref Facing, capacity); Array.Resize(ref Radius, capacity);
			Array.Resize(ref Team, capacity); Array.Resize(ref Visual, capacity);
			Array.Resize(ref Height, capacity); Array.Resize(ref PrevHeight, capacity);
		}

		public void CopyFrom(Buffer other, int count)
		{
			Array.Copy(other.Ids, Ids, count);
			Array.Copy(other.X, X, count); Array.Copy(other.Y, Y, count);
			Array.Copy(other.Facing, Facing, count); Array.Copy(other.Radius, Radius, count);
			Array.Copy(other.Team, Team, count); Array.Copy(other.Visual, Visual, count);
			Array.Copy(other.Height, Height, count);
			// prev := the committed position, so an entity that does not move interpolates in place.
			Array.Copy(other.X, PrevX, count); Array.Copy(other.Y, PrevY, count);
			Array.Copy(other.Height, PrevHeight, count);
		}

		public void Clear(int slot)
		{
			Ids[slot] = 0; X[slot] = Y[slot] = PrevX[slot] = PrevY[slot] = Facing[slot] = Radius[slot] = 0;
			Height[slot] = PrevHeight[slot] = 0;
			Team[slot] = 0; Visual[slot] = 0;
		}
	}

	private readonly Buffer[] _buffers;
	private int _current;   // index of the readable buffer; the other one is "next"
	private int _highWater; // slots [0, _highWater) may be live
	private bool _writing;
	private int _liveCount;

	private int[] _touched = new int[64];
	private int _touchedCount;
	private uint[] _touchStamp;
	private uint _stamp;

	private ulong[] _spawned = new ulong[64], _changed = new ulong[64], _despawned = new ulong[64];
	private int _spawnedCount, _changedCount, _despawnedCount;
	private bool _full;

	/// <summary>Fraction of live entities that, when touched in one tick, turns the dirty lists into a full flag.</summary>
	public double FullThreshold { get; set; } = 0.5;

	/// <summary>Ticks committed so far. The first snapshot is tick 1.</summary>
	public ulong Tick { get; private set; }

	/// <summary>Slots allocated per buffer.</summary>
	public int Capacity => _buffers[0].Ids.Length;

	/// <summary>Raised once per <see cref="Commit"/> with the tick number.</summary>
	public event Action<ulong>? SimulationTicked;

	/// <summary>Raised once per <see cref="Commit"/>, after <see cref="SimulationTicked"/>, with this buffer.</summary>
	public event Action<SnapshotBuffer>? SnapshotReady;

	public SnapshotBuffer(int initialCapacity = 1024)
	{
		if (initialCapacity < 1) throw new ArgumentOutOfRangeException(nameof(initialCapacity));
		_buffers = new[] { new Buffer(initialCapacity), new Buffer(initialCapacity) };
		_touchStamp = new uint[initialCapacity];
	}

	/// <summary>The last committed snapshot. Before the first commit it is empty.</summary>
	public SnapshotView Current => new(this, _buffers[_current], _highWater, Tick, _liveCount);

	/// <summary>Start writing the next tick: the next buffer becomes a copy of the current one.</summary>
	public void BeginTick()
	{
		if (_writing) throw new InvalidOperationException("BeginTick called twice without Commit.");
		_writing = true;
		_buffers[1 - _current].CopyFrom(_buffers[_current], _highWater);
		_touchedCount = 0;
		_stamp++;
		if (_stamp == 0) { Array.Clear(_touchStamp); _stamp = 1; }
	}

	/// <summary>Write (spawn or update) an entity into the next snapshot. Only the final value per tick counts.</summary>
	public void Set(EntityId id, in SnapshotEntity entity)
	{
		RequireWriting();
		if (!id.IsValid) throw new ArgumentException("Invalid EntityId.", nameof(id));
		var slot = (int)id.Index;
		Ensure(slot);
		var next = _buffers[1 - _current];
		var previouslyLive = next.Ids[slot] != 0;
		next.Ids[slot] = id.Packed;
		next.X[slot] = entity.X; next.Y[slot] = entity.Y;
		next.Facing[slot] = entity.Facing; next.Radius[slot] = entity.Radius;
		next.Team[slot] = entity.Team; next.Visual[slot] = entity.VisualState;
		next.Height[slot] = entity.Height;
		// A spawn (or a reused slot) has no previous position: interpolate in place.
		if (!previouslyLive || _buffers[_current].Ids[slot] != id.Packed)
		{
			next.PrevX[slot] = entity.X; next.PrevY[slot] = entity.Y; next.PrevHeight[slot] = entity.Height;
		}
		Touch(slot);
		if (slot >= _highWater) _highWater = slot + 1;
	}

	/// <summary>Remove an entity from the next snapshot. Returns false if that exact ID is not present.</summary>
	public bool Remove(EntityId id)
	{
		RequireWriting();
		var slot = (int)id.Index;
		var next = _buffers[1 - _current];
		if (!id.IsValid || slot >= Capacity || next.Ids[slot] != id.Packed) return false;
		next.Clear(slot);
		Touch(slot);
		return true;
	}

	/// <summary>
	/// Publish the written tick: classify dirty IDs against the previous snapshot, swap the buffers,
	/// then raise <see cref="SimulationTicked"/> and <see cref="SnapshotReady"/>, once each.
	/// </summary>
	public void Commit()
	{
		RequireWriting();
		var cur = _buffers[_current];
		var next = _buffers[1 - _current];
		_spawnedCount = _changedCount = _despawnedCount = 0;
		for (var i = 0; i < _touchedCount; i++)
		{
			var s = _touched[i];
			var before = cur.Ids[s];
			var after = next.Ids[s];
			if (before == 0 && after == 0) continue;
			if (before == after)
			{
				if (cur.X[s] != next.X[s] || cur.Y[s] != next.Y[s] || cur.Facing[s] != next.Facing[s]
					|| cur.Radius[s] != next.Radius[s] || cur.Team[s] != next.Team[s] || cur.Visual[s] != next.Visual[s]
					|| cur.Height[s] != next.Height[s])
					Push(ref _changed, ref _changedCount, after);
				continue;
			}
			if (before != 0) Push(ref _despawned, ref _despawnedCount, before);
			if (after != 0) Push(ref _spawned, ref _spawnedCount, after);
		}
		_liveCount += _spawnedCount - _despawnedCount;
		var dirty = _spawnedCount + _changedCount + _despawnedCount;
		_full = dirty > 0 && dirty > FullThreshold * Math.Max(_liveCount, 1);
		if (_full) _spawnedCount = _changedCount = _despawnedCount = 0;

		_current = 1 - _current;
		_writing = false;
		Tick++;
		SimulationTicked?.Invoke(Tick);
		SnapshotReady?.Invoke(this);
	}

	private void RequireWriting()
	{
		if (!_writing) throw new InvalidOperationException("Call BeginTick before writing.");
	}

	private void Touch(int slot)
	{
		if (_touchStamp[slot] == _stamp) return;
		_touchStamp[slot] = _stamp;
		if (_touchedCount == _touched.Length) Array.Resize(ref _touched, _touched.Length * 2);
		_touched[_touchedCount++] = slot;
	}

	private void Ensure(int slot)
	{
		if (slot < Capacity) return;
		var capacity = Capacity;
		while (capacity <= slot) capacity *= 2;
		foreach (var b in _buffers) b.Resize(capacity);
		Array.Resize(ref _touchStamp, capacity);
	}

	private static void Push(ref ulong[] list, ref int count, ulong value)
	{
		if (count == list.Length) Array.Resize(ref list, list.Length * 2);
		list[count++] = value;
	}

	internal ReadOnlySpan<ulong> Spawned => _spawned.AsSpan(0, _spawnedCount);
	internal ReadOnlySpan<ulong> Changed => _changed.AsSpan(0, _changedCount);
	internal ReadOnlySpan<ulong> Despawned => _despawned.AsSpan(0, _despawnedCount);
	internal bool IsFull => _full;

	/// <summary>A read-only view of one committed tick.</summary>
	public readonly struct SnapshotView
	{
		private readonly SnapshotBuffer _owner;
		private readonly Buffer _b;
		private readonly int _slots;

		internal SnapshotView(SnapshotBuffer owner, Buffer b, int slots, ulong tick, int live)
		{
			_owner = owner; _b = b; _slots = slots; Tick = tick; LiveCount = live;
		}

		public int SchemaVersion => SnapshotSchema.Version;
		public ulong Tick { get; }
		public int LiveCount { get; }

		/// <summary>Slots to read: arrays are indexed by <c>EntityId.Index</c>; a slot with ID 0 is empty.</summary>
		public int SlotCount => _slots;

		public ReadOnlySpan<ulong> Ids => _b.Ids.AsSpan(0, _slots);
		public ReadOnlySpan<float> X => _b.X.AsSpan(0, _slots);
		public ReadOnlySpan<float> Y => _b.Y.AsSpan(0, _slots);
		public ReadOnlySpan<float> PrevX => _b.PrevX.AsSpan(0, _slots);
		public ReadOnlySpan<float> PrevY => _b.PrevY.AsSpan(0, _slots);
		public ReadOnlySpan<float> Facing => _b.Facing.AsSpan(0, _slots);
		public ReadOnlySpan<ushort> Team => _b.Team.AsSpan(0, _slots);
		public ReadOnlySpan<float> Radius => _b.Radius.AsSpan(0, _slots);
		public ReadOnlySpan<byte> VisualState => _b.Visual.AsSpan(0, _slots);
		/// <summary>Elevation above the simulation plane (3D y); 0 for entities on a flat ground plane.</summary>
		public ReadOnlySpan<float> Height => _b.Height.AsSpan(0, _slots);
		public ReadOnlySpan<float> PrevHeight => _b.PrevHeight.AsSpan(0, _slots);

		/// <summary>True when the dirty lists were replaced by "resync everything".</summary>
		public bool IsFull => _owner.IsFull;
		public ReadOnlySpan<ulong> SpawnedIds => _owner.Spawned;
		public ReadOnlySpan<ulong> ChangedIds => _owner.Changed;
		public ReadOnlySpan<ulong> DespawnedIds => _owner.Despawned;

		public bool TryGet(EntityId id, out SnapshotEntity entity)
		{
			var s = (int)id.Index;
			if (!id.IsValid || s >= _slots || _b.Ids[s] != id.Packed) { entity = default; return false; }
			entity = new SnapshotEntity(_b.X[s], _b.Y[s], _b.Facing[s], _b.Team[s], _b.Radius[s], _b.Visual[s], _b.Height[s]);
			return true;
		}

		/// <summary>Interpolated plane position and height of a slot; alpha 0 = previous tick, 1 = this tick.</summary>
		public (float X, float Y, float Height) Interpolate(int slot, float alpha) =>
			(_b.PrevX[slot] + (_b.X[slot] - _b.PrevX[slot]) * alpha,
			 _b.PrevY[slot] + (_b.Y[slot] - _b.PrevY[slot]) * alpha,
			 _b.PrevHeight[slot] + (_b.Height[slot] - _b.PrevHeight[slot]) * alpha);
	}

	/// <summary>Interpolation alpha for a renderer: time since the snapshot's tick over the tick length, clamped to [0, 1].</summary>
	public static float Alpha(double secondsSinceTick, double tickSeconds)
	{
		if (!(tickSeconds > 0)) return 1f;
		return (float)Math.Clamp(secondsSinceTick / tickSeconds, 0.0, 1.0);
	}
}
