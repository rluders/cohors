using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using Cohors.Core;
using Cohors.Environment;
using Cohors.Navigation.Grid;

namespace Cohors.Vision;

/// <summary>Occlusion policy of <see cref="GridVisionBackend"/> (M8-07).</summary>
public enum VisionPolicy
{
	/// <summary>The C-15 default: elevation is ignored, only blocked cells occlude (integer Bresenham).</summary>
	Flat,
	/// <summary>Opt-in 2.5D: one ground elevation and one optional occluder top per cell, sampled along the sight line.</summary>
	HeightAware2_5D,
}

/// <summary>
/// Settings of the height-aware policy, in world units. <see cref="DefaultBlockerHeight"/> is how far above its
/// ground a blocked cell with no explicit occluder top occludes (finite, so missing data is never an infinite wall);
/// <see cref="CellSampleHeight"/> is the height above ground at which a plain cell is looked at.
/// <see cref="HeightBand"/> is how far a viewer's or target's height may drift (with its cell unchanged) before
/// visibility is recomputed; 0 recomputes on any change. Visibility uses the heights of the last recompute, so
/// the error is below one band.
/// </summary>
public sealed record HeightAwareOptions(float DefaultBlockerHeight = 2f, float CellSampleHeight = 0f, float HeightBand = 0f);

/// <summary>
/// A timed reveal (#446): sight that a team gets without a viewer entity. It shows the cells within
/// <see cref="Radius"/> (world units) of its centre to <see cref="Team"/>, through blockers and heights unless
/// <see cref="LineOfSight"/> is set; then it sees like a viewer with eye <see cref="EyeHeight"/> above
/// <see cref="Height"/> (NaN: on the ground). With a valid <see cref="Entity"/> its centre and height are that tracked
/// target's, and the entity itself is always visible to the team, also with a radius of 0; while the entity is not
/// tracked the reveal shows nothing. A reveal is no viewer and no target: it never appears in an event of its own.
/// </summary>
public readonly record struct VisionReveal(
	ushort Team,
	float X,
	float Y,
	float Radius,
	bool LineOfSight = false,
	float EyeHeight = 0f,
	float Height = float.NaN,
	EntityId Entity = default);

/// <summary>One cell a debug trace sampled: ray height at the cell, the cell's occluder top, and whether it occluded.</summary>
public readonly record struct VisionRaySample(CellCoord Cell, double T, double RayHeight, double OccluderTop, bool Occludes, bool Blocks = false);

/// <summary>Result of <see cref="GridVisionBackend.TraceRay"/>; <c>InBounds</c> is false when an endpoint is outside the grid, the eye height is not finite or the height-aware policy is not active.</summary>
public sealed record VisionRayTrace(bool InBounds, bool Visible, double EyeHeight, double TargetHeight, IReadOnlyList<VisionRaySample> Samples)
{
	/// <summary>The first sampled cell (in walk order) whose occlusion actually blocked the ray, or null. A cell that occludes but was ignored by the corner rule is not a blocker.</summary>
	public VisionRaySample? FirstBlocker
	{
		get
		{
			foreach (var s in Samples)
			{
				if (s.Blocks)
				{
					return s;
				}
			}
			return null;
		}
	}
}

/// <summary>
/// The C# interim <see cref="IVisionBackend"/> (M5-01): per-viewer Bresenham line of sight over a
/// bitmap of blockers. No Godot types, so the C++ port (M5-02) can mirror it. See the interface for
/// the rules.
/// </summary>
public sealed class GridVisionBackend : IVisionBackend
{
	/// <summary>Slack in world units: a ray within this of an occluder top (or a straight ramp) is not occluded.</summary>
	public const double HeightEpsilon = 1e-6;

	private const byte Visible = 1;
	private const byte Explored = 2;

	/// <summary>Tolerance that makes the cone edge inclusive despite rounding.</summary>
	private const double ConeEpsilon = 1e-9;

	private int _width;
	private int _height;
	private float _cellSize;
	private float _originX;
	private float _originY;
	private int _teamCount;
	private byte[] _blockers = Array.Empty<byte>();
	private float[] _ground = Array.Empty<float>();
	private float[] _tops = Array.Empty<float>();
	private byte[] _occluders = Array.Empty<byte>();
	// Occluder tops given with the flat blockers (#421), NaN where none: the height data without an environment.
	private float[] _blockerTops = Array.Empty<float>();
	private int _blockerTopCount;
	private bool _heightAware;
	private EnvironmentGeometrySnapshot? _environment;
	// What the flat height arrays were last read from: the environment snapshot, or BlockerSource.
	private object? _pinned;
	private static readonly object BlockerSource = new();
	private HeightAwareOptions _options = new();
	private long[] _seenChunkRevisions = Array.Empty<long>();
	private byte[][] _state = Array.Empty<byte[]>();
	private byte[][] _next = Array.Empty<byte[]>();
	// The viewers and targets visibility is computed from. An update that keeps the cell (and, height-aware, the
	// height band) of an entry changes nothing visible, so it does not mark the grid dirty (see UpdateViewers).
	private readonly Dictionary<ulong, VisionViewer> _viewers = new();
	private readonly Dictionary<ulong, VisionTarget> _targets = new();
	// Timed reveals by handle (#446), and per team the tracked entities they keep visible.
	private readonly Dictionary<int, VisionReveal> _reveals = new();
	private HashSet<ulong>[] _revealedTargets = Array.Empty<HashSet<ulong>>();
	private HashSet<ulong>[] _visibleTargets = Array.Empty<HashSet<ulong>>();
	// Per team: targets above their cell that a viewer sees at their own height although their cell is hidden.
	private HashSet<ulong>[] _elevatedTargets = Array.Empty<HashSet<ulong>>();
	private bool _elevatedTargetsLeft; // _elevatedTargets may hold entries from the last height-aware recompute
	// Height-aware only, reused: the viewers' resolved sights grouped by team (see ResolveSights).
	private Sight[] _sights = Array.Empty<Sight>();
	private Sight[] _sightScratch = Array.Empty<Sight>();
	private int[] _teamSights = Array.Empty<int>();
	private bool _dirty = true;
	private bool _configured;

	public int WidthCells => _width;
	public int HeightCells => _height;
	public int TeamCount => _teamCount;

	public void Configure(NavigationWorld world, int teamCount)
	{
		ArgumentNullException.ThrowIfNull(world);
		if (teamCount < 1 || teamCount > ushort.MaxValue)
		{
			throw new ArgumentOutOfRangeException(nameof(teamCount), "the backend needs between 1 and 65535 teams");
		}
		_width = world.WidthCells;
		_height = world.HeightCells;
		_cellSize = world.CellSize;
		_originX = world.OriginX;
		_originY = world.OriginY;
		_teamCount = teamCount;
		_blockers = new byte[_width * _height];
		_ground = new float[_width * _height];
		_tops = new float[_width * _height];
		Array.Fill(_tops, float.NaN);
		_occluders = new byte[_width * _height];
		_blockerTops = new float[_width * _height];
		Array.Fill(_blockerTops, float.NaN);
		_blockerTopCount = 0;
		_environment = null;
		_pinned = null;
		_seenChunkRevisions = new long[world.ChunksX * world.ChunksY];
		Array.Fill(_seenChunkRevisions, -1L);
		_state = new byte[teamCount][];
		_next = new byte[teamCount][];
		_visibleTargets = new HashSet<ulong>[teamCount];
		_elevatedTargets = new HashSet<ulong>[teamCount];
		_revealedTargets = new HashSet<ulong>[teamCount];
		_elevatedTargetsLeft = false;
		for (var t = 0; t < teamCount; t++)
		{
			_state[t] = new byte[_width * _height];
			_next[t] = new byte[_width * _height];
			_visibleTargets[t] = new HashSet<ulong>();
			_elevatedTargets[t] = new HashSet<ulong>();
			_revealedTargets[t] = new HashSet<ulong>();
		}
		_viewers.Clear();
		_targets.Clear();
		_reveals.Clear();
		_configured = true;
		_dirty = true;
		SyncBlockers(world);
	}

	/// <summary>
	/// The active occlusion policy: <see cref="VisionPolicy.HeightAware2_5D"/> once <see cref="EnableHeightAware"/>
	/// was called and there is height data (an environment snapshot, or a blocker with a top from
	/// <see cref="SetBlockerTop"/>), else <see cref="VisionPolicy.Flat"/> (the default).
	/// </summary>
	public VisionPolicy Policy => HeightActive ? VisionPolicy.HeightAware2_5D : VisionPolicy.Flat;

	private bool HeightActive => _heightAware && (_environment != null || _blockerTopCount > 0);

	/// <summary>
	/// Opts in to the <see cref="VisionPolicy.HeightAware2_5D"/> policy. Ground elevation, occluder bit and
	/// occluder top all come from the shared <see cref="EnvironmentGeometrySnapshot"/> given to
	/// <see cref="SetEnvironment"/>. Without one, the flat blockers occlude on flat ground (elevation 0) up to their
	/// <see cref="SetBlockerTop"/> top or <see cref="HeightAwareOptions.DefaultBlockerHeight"/>, once at least one
	/// blocker has a top; with no height data at all the policy stays Flat. Visibility is recomputed on the next
	/// <see cref="Compute"/>.
	/// </summary>
	public void EnableHeightAware(HeightAwareOptions? options = null)
	{
		RequireConfigured();
		var o = options ?? new HeightAwareOptions();
		if (!float.IsFinite(o.DefaultBlockerHeight) || o.DefaultBlockerHeight < 0f || !float.IsFinite(o.CellSampleHeight)
			|| !float.IsFinite(o.HeightBand) || o.HeightBand < 0f)
		{
			throw new ArgumentOutOfRangeException(nameof(options), "heights must be finite and the default blocker height and height band non-negative");
		}
		_options = o;
		_heightAware = true;
		_dirty = true;
	}

	/// <summary>Back to the default <see cref="VisionPolicy.Flat"/> policy.</summary>
	public void DisableHeightAware()
	{
		RequireConfigured();
		_heightAware = false;
		_dirty = true;
	}

	/// <summary>
	/// Sets the committed environment geometry the height-aware policy reads (M8-10), or null to clear it. The
	/// snapshot must have this grid's size and cell layout. It is pinned at the start of each <see cref="Compute"/>
	/// (and <see cref="TraceRay"/>): hand over the latest committed snapshot before computing; a newer one replaces
	/// the old at the next compute, all at once. Nothing is copied into a second geometry store beyond the
	/// per-compute flat arrays the kernel reads.
	/// </summary>
	public void SetEnvironment(EnvironmentGeometrySnapshot? snapshot)
	{
		RequireConfigured();
		if (snapshot != null && !LayoutMatches(snapshot))
		{
			throw new ArgumentException("the environment snapshot's size or cell layout differs from the configured grid", nameof(snapshot));
		}
		if (!ReferenceEquals(snapshot, _environment))
		{
			_environment = snapshot;
			_dirty |= _heightAware;
		}
	}

	private bool LayoutMatches(EnvironmentGeometrySnapshot snapshot)
	{
		if (snapshot.WidthCells != _width || snapshot.HeightCells != _height)
		{
			return false;
		}
		var first = snapshot.CellToWorld(new CellCoord(0, 0));
		return Math.Abs(first.X - (_originX + _cellSize * 0.5f)) < 1e-3f * _cellSize
			&& Math.Abs(first.Y - (_originY + _cellSize * 0.5f)) < 1e-3f * _cellSize
			&& Math.Abs(snapshot.CellToWorld(new CellCoord(1, 0)).X - first.X - _cellSize) < 1e-3f * _cellSize;
	}

	/// <summary>
	/// Sets the occluder top (absolute Y) of a flat blocker for the height-aware policy without an environment (#421);
	/// NaN clears it, and the blocker then occludes up to <see cref="HeightAwareOptions.DefaultBlockerHeight"/>. A top
	/// is read only while its cell is a blocker, but it counts as height data until cleared. Ignored while an environment is set:
	/// the environment's occluders and tops win. Out-of-grid cells are ignored.
	/// </summary>
	public void SetBlockerTop(CellCoord cell, float top)
	{
		RequireConfigured();
		if (float.IsInfinity(top))
		{
			throw new ArgumentOutOfRangeException(nameof(top), "a blocker top must be finite, or NaN for none");
		}
		if (!InBounds(cell.X, cell.Y))
		{
			return;
		}
		var i = cell.Y * _width + cell.X;
		var old = _blockerTops[i];
		if (float.IsNaN(old) ? float.IsNaN(top) : old == top)
		{
			return;
		}
		_blockerTopCount += (float.IsNaN(top) ? -1 : 0) + (float.IsNaN(old) ? 1 : 0);
		_blockerTops[i] = top;
		InvalidateBlockerHeights();
	}

	private void InvalidateBlockerHeights()
	{
		if (ReferenceEquals(_pinned, BlockerSource))
		{
			_pinned = null;
		}
		_dirty |= _heightAware && _environment == null;
	}

	/// <summary>
	/// Pins the height data for this batch: <see cref="SetEnvironment"/>'s snapshot, or without one the flat blockers
	/// and their tops on flat ground. When it differs from what the flat arrays were read from, they are rebuilt in one
	/// pass and visibility is invalidated.
	/// </summary>
	private void PinEnvironment()
	{
		if (!HeightActive)
		{
			return;
		}
		var source = (object?)_environment ?? BlockerSource;
		if (ReferenceEquals(_pinned, source))
		{
			return;
		}
		_pinned = source;
		_dirty = true;
		if (_environment == null)
		{
			Array.Clear(_ground);
			Array.Copy(_blockers, _occluders, _blockers.Length);
			for (var c = 0; c < _tops.Length; c++)
			{
				_tops[c] = _blockers[c] != 0 ? _blockerTops[c] : float.NaN;
			}
			return;
		}
		var snapshot = _environment;
		var i = 0;
		for (var y = 0; y < _height; y++)
		{
			for (var x = 0; x < _width; x++, i++)
			{
				var cell = snapshot.GetCell(new CellCoord(x, y));
				_ground[i] = cell.GroundElevation;
				_occluders[i] = cell.IsOccluder ? (byte)1 : (byte)0;
				_tops[i] = cell.HasTopHeight ? cell.OccluderTopHeight : float.NaN;
			}
		}
	}

	/// <summary>
	/// Explains one height-aware sight line between two cells for debug overlays: every sampled cell with the
	/// ray height, the cell's occluder top and whether it occluded. Uses the same kernel as <see cref="Compute"/>.
	/// <paramref name="targetCell"/> is judged as a cell target (its sample height per the options).
	/// </summary>
	public VisionRayTrace TraceRay(CellCoord viewerCell, float eyeHeight, CellCoord targetCell)
	{
		RequireConfigured();
		PinEnvironment();
		var samples = new List<VisionRaySample>();
		if (!HeightActive || !float.IsFinite(eyeHeight) || !InBounds(viewerCell.X, viewerCell.Y) || !InBounds(targetCell.X, targetCell.Y))
		{
			return new VisionRayTrace(false, false, 0, 0, samples);
		}
		var eye = _ground[viewerCell.Y * _width + viewerCell.X] + (double)eyeHeight;
		var tgt = TargetHeight(targetCell.X, targetCell.Y);
		var visible = HeightLineOfSight(viewerCell.X, viewerCell.Y, eye, targetCell.X, targetCell.Y, tgt, samples);
		return new VisionRayTrace(true, visible, eye, tgt, samples);
	}

	public void SyncBlockers(NavigationWorld world)
	{
		RequireConfigured();
		if (world.WidthCells != _width || world.HeightCells != _height)
		{
			throw new ArgumentException("the world's size differs from the configured grid", nameof(world));
		}
		var chunkSize = world.ChunkSize;
		for (var cy = 0; cy < world.ChunksY; cy++)
		{
			for (var cx = 0; cx < world.ChunksX; cx++)
			{
				var revision = world.ChunkRevision(new ChunkCoord(cx, cy));
				var slot = cy * world.ChunksX + cx;
				if (revision == _seenChunkRevisions[slot])
				{
					continue;
				}
				_seenChunkRevisions[slot] = revision;
				var x1 = Math.Min(_width, (cx + 1) * chunkSize);
				var y1 = Math.Min(_height, (cy + 1) * chunkSize);
				for (var y = cy * chunkSize; y < y1; y++)
				{
					for (var x = cx * chunkSize; x < x1; x++)
					{
						var cell = world.GetCell(new CellCoord(x, y));
						var blocked = cell.Blocked ? (byte)1 : (byte)0;
						if (_blockers[y * _width + x] != blocked)
						{
							_blockers[y * _width + x] = blocked;
							_dirty = true;
							if (ReferenceEquals(_pinned, BlockerSource))
							{
								_pinned = null;
							}
						}
					}
				}
			}
		}
	}

	public int UpdateViewers(ReadOnlySpan<VisionViewer> viewers)
	{
		RequireConfigured();
		var accepted = 0;
		foreach (var v in viewers)
		{
			if (!v.Id.IsValid || v.Team >= _teamCount || !float.IsFinite(v.X) || !float.IsFinite(v.Y)
				|| !float.IsFinite(v.Radius) || v.Radius < 0f || !float.IsFinite(v.FacingX) || !float.IsFinite(v.FacingY)
				|| !float.IsFinite(v.ConeAngle) || !float.IsFinite(v.EyeHeight) || float.IsInfinity(v.Height))
			{
				continue;
			}
			accepted++;
			// One lookup per viewer. Same cell and sight (and, height-aware, height band): nothing to recompute. The
			// flat policy reads no height; it stores the latest values, so a later switch to height-aware has them.
			// Height-aware keeps the values it computed with until one drifts a band away.
			ref var slot = ref CollectionsMarshal.GetValueRefOrAddDefault(_viewers, v.Id.Packed, out var known);
			if (known && SameSight(slot, v))
			{
				if (!_heightAware)
				{
					slot = v;
				}
				continue;
			}
			slot = v;
			_dirty = true;
		}
		return accepted;
	}

	public bool RemoveViewer(EntityId id)
	{
		var removed = _viewers.Remove(id.Packed);
		_dirty |= removed;
		return removed;
	}

	public int UpdateTargets(ReadOnlySpan<VisionTarget> targets)
	{
		RequireConfigured();
		var accepted = 0;
		foreach (var t in targets)
		{
			if (!t.Id.IsValid || !float.IsFinite(t.X) || !float.IsFinite(t.Y) || float.IsInfinity(t.Height))
			{
				continue;
			}
			accepted++;
			ref var slot = ref CollectionsMarshal.GetValueRefOrAddDefault(_targets, t.Id.Packed, out var known);
			if (known && CellOf(slot.X, slot.Y) == CellOf(t.X, t.Y) && (!_heightAware || SameBand(slot.Height, t.Height)))
			{
				if (!_heightAware)
				{
					slot = t; // same cell: visibility cannot change (see UpdateViewers)
				}
				continue;
			}
			slot = t;
			_dirty = true;
		}
		return accepted;
	}

	public bool RemoveTarget(EntityId id)
	{
		var removed = _targets.Remove(id.Packed);
		_dirty |= removed;
		return removed;
	}

	/// <summary>
	/// Adds or replaces the timed reveal <paramref name="handle"/> (#446). False (and nothing changes) for a team out of
	/// range, a non-finite centre, a negative or non-finite radius or eye height, or an infinite height. The backend
	/// keeps no time: the caller removes the reveal when it ends. Visibility is recomputed on the next tick.
	/// </summary>
	public bool SetReveal(int handle, in VisionReveal reveal)
	{
		RequireConfigured();
		if (reveal.Team >= _teamCount || !float.IsFinite(reveal.X) || !float.IsFinite(reveal.Y) || !float.IsFinite(reveal.Radius)
			|| reveal.Radius < 0f || !float.IsFinite(reveal.EyeHeight) || float.IsInfinity(reveal.Height))
		{
			return false;
		}
		_reveals[handle] = reveal;
		_dirty = true;
		return true;
	}

	/// <summary>Removes a timed reveal; false when unknown. What only it showed is hidden on the next tick.</summary>
	public bool RemoveReveal(int handle)
	{
		var removed = _reveals.Remove(handle);
		_dirty |= removed;
		return removed;
	}

	/// <summary>How many timed reveals are set.</summary>
	public int RevealCount => _reveals.Count;

	public VisionBatch Compute(ulong tick)
	{
		RequireConfigured();
		PinEnvironment();
		if (!_dirty)
		{
			return new VisionBatch(tick, Array.Empty<VisionChanged>(), Array.Empty<EntityRevealed>(), Array.Empty<EntityHidden>());
		}
		var visionChanged = new List<VisionChanged>();
		var revealed = new List<EntityRevealed>();
		var hidden = new List<EntityHidden>();
		_dirty = false;
		var heightActive = HeightActive;
		for (var t = 0; t < _teamCount; t++)
		{
			Array.Clear(_next[t]);
			if (heightActive)
			{
				_elevatedTargets[t].Clear();
			}
		}
		foreach (var viewer in _viewers.Values)
		{
			Mark(viewer, _next[viewer.Team]);
		}
		MarkReveals();
		if (heightActive)
		{
			MarkElevatedTargets();
		}
		else if (_elevatedTargetsLeft)
		{
			for (var t = 0; t < _teamCount; t++)
			{
				_elevatedTargets[t].Clear(); // back to Flat: heights no longer reveal anything
			}
		}
		_elevatedTargetsLeft = heightActive;
		var cellsRevealed = new List<int>();
		var cellsHidden = new List<int>();
		for (var t = 0; t < _teamCount; t++)
		{
			DiffTeam((ushort)t, cellsRevealed, cellsHidden, out var explored);
			if (cellsRevealed.Count > 0 || cellsHidden.Count > 0)
			{
				visionChanged.Add(new VisionChanged(tick, (ushort)t, cellsRevealed.ToArray(), cellsHidden.ToArray(), explored));
			}
			DiffTargets((ushort)t, tick, revealed, hidden);
		}
		return new VisionBatch(tick, visionChanged, revealed, hidden);
	}

	public bool IsVisible(ushort team, CellCoord cell) =>
		team < _teamCount && InBounds(cell.X, cell.Y) && (_state[team][cell.Y * _width + cell.X] & Visible) != 0;

	public bool IsExplored(ushort team, CellCoord cell) =>
		team < _teamCount && InBounds(cell.X, cell.Y) && (_state[team][cell.Y * _width + cell.X] & Explored) != 0;

	public bool IsEntityVisible(ushort team, EntityId id) => team < _teamCount && _visibleTargets[team].Contains(id.Packed);

	// --- Internals -----------------------------------------------------------------------------

	private void RequireConfigured()
	{
		if (!_configured)
		{
			throw new InvalidOperationException("Configure the backend before using it");
		}
	}

	private bool InBounds(int x, int y) => x >= 0 && y >= 0 && x < _width && y < _height;

	private (int X, int Y) CellOf(float x, float y) =>
		((int)MathF.Floor((x - _originX) / _cellSize), (int)MathF.Floor((y - _originY) / _cellSize));

	/// <summary>True when an update to <paramref name="next"/> leaves what <paramref name="previous"/> sees unchanged.</summary>
	private bool SameSight(in VisionViewer previous, in VisionViewer next) =>
		previous.Team == next.Team && CellOf(previous.X, previous.Y) == CellOf(next.X, next.Y)
		&& previous.Radius == next.Radius && previous.FacingX == next.FacingX && previous.FacingY == next.FacingY
		&& previous.ConeAngle == next.ConeAngle
		&& (!_heightAware || (SameBand(previous.Height, next.Height) && SameBand(previous.EyeHeight, next.EyeHeight)));

	/// <summary>Both NaN (on the ground), or both finite and less than one <see cref="HeightAwareOptions.HeightBand"/> apart (equal for a band of 0).</summary>
	private bool SameBand(float a, float b) =>
		float.IsNaN(a) ? float.IsNaN(b) : !float.IsNaN(b) && (a == b || Math.Abs(a - b) < _options.HeightBand);

	/// <summary>Fills <c>_sights</c> with every in-grid viewer's sight; returns how many.</summary>
	/// <summary>
	/// Fills <c>_sights</c> with every in-grid viewer's sight, grouped by team: team t's sights are
	/// <c>_sights[_teamSights[t].._teamSights[t + 1]]</c>. Reuses its arrays.
	/// </summary>
	private void ResolveSights()
	{
		var sources = _viewers.Count + _reveals.Count;
		if (_sights.Length < sources)
		{
			var size = Math.Max(sources, _sights.Length * 2);
			_sights = new Sight[size];
			_sightScratch = new Sight[size];
		}
		if (_teamSights.Length != _teamCount + 1)
		{
			_teamSights = new int[_teamCount + 1];
		}
		Array.Clear(_teamSights);
		var count = 0;
		foreach (var viewer in _viewers.Values)
		{
			if (SightOf(viewer, out var sight))
			{
				_sightScratch[count++] = sight;
				_teamSights[sight.Team + 1]++;
			}
		}
		foreach (var reveal in _reveals.Values)
		{
			// A reveal that ignores heights already shows every cell in its radius, so it adds no sight line.
			if (reveal.LineOfSight && RevealViewer(reveal, out var viewer) && SightOf(viewer, out var sight))
			{
				_sightScratch[count++] = sight;
				_teamSights[sight.Team + 1]++;
			}
		}
		for (var t = 0; t < _teamCount; t++)
		{
			_teamSights[t + 1] += _teamSights[t];
		}
		// Stable counting sort by team; _teamSights[t] walks up to team t's end and is restored after.
		for (var i = 0; i < count; i++)
		{
			ref readonly var sight = ref _sightScratch[i];
			_sights[_teamSights[sight.Team]++] = sight;
		}
		for (var t = _teamCount; t > 0; t--)
		{
			_teamSights[t] = _teamSights[t - 1];
		}
		_teamSights[0] = 0;
	}

	/// <summary>A viewer's sight, resolved once: its cell, squared radius in cells, facing cone and absolute eye height.</summary>
	private readonly record struct Sight(ushort Team, int X, int Y, double Limit, bool UseCone, double Fx, double Fy, double CosHalf, double Eye);

	/// <summary>The viewer's sight, or false when it stands outside the grid.</summary>
	private bool SightOf(in VisionViewer viewer, out Sight sight)
	{
		var (vx, vy) = CellOf(viewer.X, viewer.Y);
		if (!InBounds(vx, vy))
		{
			sight = default;
			return false;
		}
		var radiusCells = (double)viewer.Radius / _cellSize;
		var useCone = viewer.ConeAngle > 0f && viewer.ConeAngle < 2 * MathF.PI
			&& (viewer.FacingX != 0f || viewer.FacingY != 0f);
		double fx = 0, fy = 0, cosHalf = 0;
		if (useCone)
		{
			var length = Math.Sqrt((double)viewer.FacingX * viewer.FacingX + (double)viewer.FacingY * viewer.FacingY);
			fx = viewer.FacingX / length;
			fy = viewer.FacingY / length;
			cosHalf = Math.Cos(viewer.ConeAngle / 2.0);
		}
		sight = new Sight(viewer.Team, vx, vy, radiusCells * radiusCells, useCone, fx, fy, cosHalf, HeightActive ? EyeOf(viewer, vx, vy) : 0d);
		return true;
	}

	/// <summary>Absolute eye height: the viewer's own height (never below its cell's ground; NaN stands on it) plus its eye offset.</summary>
	private double EyeOf(in VisionViewer viewer, int vx, int vy)
	{
		double ground = _ground[vy * _width + vx];
		return (float.IsNaN(viewer.Height) ? ground : Math.Max(ground, viewer.Height)) + viewer.EyeHeight;
	}

	/// <summary>Range and cone test of the cell (<paramref name="x"/>, <paramref name="y"/>), not the viewer's own cell.</summary>
	private static bool InReach(in Sight s, int x, int y)
	{
		int dx = x - s.X, dy = y - s.Y;
		if ((double)(dx * dx + dy * dy) > s.Limit)
		{
			return false;
		}
		return !s.UseCone || dx * s.Fx + dy * s.Fy >= Math.Sqrt(dx * dx + dy * dy) * s.CosHalf - ConeEpsilon;
	}

	/// <summary>Marks every cell the viewer sees in <paramref name="grid"/>.</summary>
	private void Mark(in VisionViewer viewer, byte[] grid)
	{
		var (vx, vy) = CellOf(viewer.X, viewer.Y);
		if (!InBounds(vx, vy))
		{
			return;
		}
		var radiusCells = (double)viewer.Radius / _cellSize;
		var limit = radiusCells * radiusCells;
		var reach = (int)Math.Floor(radiusCells);
		var useCone = viewer.ConeAngle > 0f && viewer.ConeAngle < 2 * MathF.PI
			&& (viewer.FacingX != 0f || viewer.FacingY != 0f);
		double fx = 0, fy = 0, cosHalf = 0;
		if (useCone)
		{
			var length = Math.Sqrt((double)viewer.FacingX * viewer.FacingX + (double)viewer.FacingY * viewer.FacingY);
			fx = viewer.FacingX / length;
			fy = viewer.FacingY / length;
			cosHalf = Math.Cos(viewer.ConeAngle / 2.0);
		}
		var heightActive = HeightActive;
		var eye = heightActive ? EyeOf(viewer, vx, vy) : 0d;
		grid[vy * _width + vx] = Visible;
		var x0 = Math.Max(0, vx - reach);
		var x1 = Math.Min(_width - 1, vx + reach);
		var y0 = Math.Max(0, vy - reach);
		var y1 = Math.Min(_height - 1, vy + reach);
		for (var y = y0; y <= y1; y++)
		{
			for (var x = x0; x <= x1; x++)
			{
				int dx = x - vx, dy = y - vy;
				if ((dx == 0 && dy == 0) || (double)(dx * dx + dy * dy) > limit)
				{
					continue;
				}
				if (useCone && dx * fx + dy * fy < Math.Sqrt(dx * dx + dy * dy) * cosHalf - ConeEpsilon)
				{
					continue;
				}
				if (heightActive ? HeightLineOfSight(vx, vy, eye, x, y, TargetHeight(x, y), null) : HasLineOfSight(vx, vy, x, y))
				{
					grid[y * _width + x] = Visible;
				}
			}
		}
	}

	/// <summary>
	/// Marks what the timed reveals show in <c>_next</c> and fills <c>_revealedTargets</c> with the entities they keep
	/// visible. A reveal that ignores line of sight marks every in-grid cell whose centre is within its radius of its
	/// centre cell (that cell always), through blockers and heights; one with line of sight marks like a viewer.
	/// </summary>
	private void MarkReveals()
	{
		for (var t = 0; t < _teamCount; t++)
		{
			_revealedTargets[t].Clear();
		}
		foreach (var reveal in _reveals.Values)
		{
			if (!RevealViewer(reveal, out var viewer))
			{
				continue; // its entity is not tracked now
			}
			if (reveal.Entity.IsValid)
			{
				_revealedTargets[reveal.Team].Add(reveal.Entity.Packed);
				if (reveal.Radius <= 0f)
				{
					continue; // radius 0: the entity alone, not its cell
				}
			}
			if (reveal.LineOfSight)
			{
				Mark(viewer, _next[reveal.Team]);
			}
			else
			{
				MarkDisc(viewer.X, viewer.Y, viewer.Radius, _next[reveal.Team]);
			}
		}
	}

	/// <summary>The viewer a reveal sees as: at its entity's tracked position and height, or at its own centre. False while its entity is not tracked.</summary>
	private bool RevealViewer(in VisionReveal reveal, out VisionViewer viewer)
	{
		float x = reveal.X, y = reveal.Y, height = reveal.Height;
		if (reveal.Entity.IsValid)
		{
			if (!_targets.TryGetValue(reveal.Entity.Packed, out var target))
			{
				viewer = default;
				return false;
			}
			(x, y, height) = (target.X, target.Y, target.Height);
		}
		viewer = new VisionViewer(reveal.Entity, reveal.Team, x, y, reveal.Radius, EyeHeight: reveal.EyeHeight, Height: height);
		return true;
	}

	/// <summary>Marks every in-grid cell whose centre is within <paramref name="radius"/> world units of the centre of the cell at (<paramref name="x"/>, <paramref name="y"/>), ignoring blockers and heights.</summary>
	private void MarkDisc(float x, float y, float radius, byte[] grid)
	{
		var (cx, cy) = CellOf(x, y);
		var radiusCells = (double)radius / _cellSize;
		var limit = radiusCells * radiusCells;
		var reach = (int)Math.Floor(radiusCells);
		var x0 = Math.Max(0, cx - reach);
		var x1 = Math.Min(_width - 1, cx + reach);
		var y0 = Math.Max(0, cy - reach);
		var y1 = Math.Min(_height - 1, cy + reach);
		for (var gy = y0; gy <= y1; gy++)
		{
			for (var gx = x0; gx <= x1; gx++)
			{
				int dx = gx - cx, dy = gy - cy;
				if ((double)(dx * dx + dy * dy) <= limit)
				{
					grid[gy * _width + gx] = Visible;
				}
			}
		}
	}

	/// <summary>
	/// Height-aware only: a target above its cell's sample height whose cell a team does not see is still seen by
	/// that team when one of its viewers, in range and cone, has a clear line from its eye to the target's own height.
	/// Raising a sight line's end only raises the line, so a target at or below the cell sample needs no extra test.
	/// </summary>
	private void MarkElevatedTargets()
	{
		var resolved = false; // sights are resolved on the first elevated target, so a map without one pays nothing
		foreach (var (key, target) in _targets)
		{
			if (float.IsNaN(target.Height))
			{
				continue;
			}
			var (x, y) = CellOf(target.X, target.Y);
			if (!InBounds(x, y) || target.Height <= TargetHeight(x, y) + HeightEpsilon)
			{
				continue;
			}
			var cell = y * _width + x;
			if (!resolved)
			{
				ResolveSights();
				resolved = true;
			}
			for (var team = 0; team < _teamCount; team++)
			{
				if (_next[team][cell] != 0)
				{
					continue; // the team sees the cell, so the target too
				}
				for (var i = _teamSights[team]; i < _teamSights[team + 1]; i++)
				{
					ref readonly var s = ref _sights[i];
					if (InReach(s, x, y) && HeightLineOfSight(s.X, s.Y, s.Eye, x, y, target.Height, null))
					{
						_elevatedTargets[team].Add(key);
						break; // one viewer is enough
					}
				}
			}
		}
	}

	private bool HasLineOfSight(int x0, int y0, int x1, int y1)
	{
		int dx = Math.Abs(x1 - x0), sx = x0 < x1 ? 1 : -1;
		int dy = -Math.Abs(y1 - y0), sy = y0 < y1 ? 1 : -1;
		var err = dx + dy;
		int x = x0, y = y0;
		while (true)
		{
			var e2 = 2 * err;
			var px = x;
			var py = y;
			if (e2 >= dy)
			{
				err += dy;
				x += sx;
			}
			if (e2 <= dx)
			{
				err += dx;
				y += sy;
			}
			// No corner cutting (matches pathfinding): a diagonal step is blocked when both
			// orthogonal neighbours are blockers.
			if (x != px && y != py
				&& _blockers[py * _width + x] != 0 && _blockers[y * _width + px] != 0)
			{
				return false;
			}
			if (x == x1 && y == y1)
			{
				return true;
			}
			if (_blockers[y * _width + x] != 0)
			{
				return false;
			}
		}
	}

	// --- Height-aware policy (M8-07) -------------------------------------------------------------

	/// <summary>A cell's own occluder top (explicit, or ground + DefaultBlockerHeight when blocked), else its ground.</summary>
	private double ExplicitTop(int i)
	{
		double ground = _ground[i];
		var explicitTop = _tops[i];
		if (!float.IsNaN(explicitTop))
		{
			return Math.Max(ground, explicitTop);
		}
		return _occluders[i] != 0 ? ground + _options.DefaultBlockerHeight : ground;
	}

	/// <summary>Absolute world-Y a cell target is seen at: its occluder top when that is above the ground (walls are seen by their top), else ground + sample height.</summary>
	private double TargetHeight(int x, int y)
	{
		var i = y * _width + x;
		var top = ExplicitTop(i);
		return top > _ground[i] ? top : _ground[i] + (double)_options.CellSampleHeight;
	}

	/// <summary>
	/// The height cell <paramref name="i"/> occludes up to when the ray crosses it at plane point (<paramref name="px"/>,
	/// <paramref name="py"/>) (cell-centre units): the terrain there (bilinear between the four nearest cell-centre
	/// elevations, so a planar ramp is reproduced exactly wherever the ray crosses it), raised to the cell's explicit
	/// occluder top, or for a blocked cell without one to its ground + DefaultBlockerHeight (never infinite).
	/// </summary>
	private double OccluderTop(int i, double px, double py)
	{
		var terrain = TerrainAt(px, py);
		var explicitTop = _tops[i];
		if (!float.IsNaN(explicitTop))
		{
			return Math.Max(terrain, explicitTop);
		}
		return _occluders[i] != 0 ? Math.Max(terrain, _ground[i] + (double)_options.DefaultBlockerHeight) : terrain;
	}

	/// <summary>Terrain height at a plane point: bilinear over cell-centre elevations (clamped to the grid).</summary>
	private double TerrainAt(double px, double py)
	{
		var fx = Math.Floor(px);
		var fy = Math.Floor(py);
		var tx = px - fx;
		var ty = py - fy;
		int x0 = Math.Clamp((int)fx, 0, _width - 1), x1 = Math.Clamp((int)fx + 1, 0, _width - 1);
		int y0 = Math.Clamp((int)fy, 0, _height - 1), y1 = Math.Clamp((int)fy + 1, 0, _height - 1);
		double g00 = _ground[y0 * _width + x0], g10 = _ground[y0 * _width + x1];
		double g01 = _ground[y1 * _width + x0], g11 = _ground[y1 * _width + x1];
		return (g00 * (1 - tx) + g10 * tx) * (1 - ty) + (g01 * (1 - tx) + g11 * tx) * ty;
	}

	/// <summary>
	/// Deterministic 2.5D line of sight from the viewer cell centre at absolute height <paramref name="eye"/> to the
	/// target cell centre at absolute height <paramref name="targetHeight"/> (a cell's <see cref="TargetHeight"/>, or a
	/// tracked target's own height). A supercover walk (exact integer comparisons) visits every cell the centre-to-centre
	/// segment crosses; the ray height is linear along the segment and sampled at the projection of each cell
	/// centre onto it, where the cell's terrain is evaluated too. A cell occludes when the ray is below its top by
	/// more than <see cref="HeightEpsilon"/>. The target cell is never tested (a wall can be seen). A segment passing
	/// exactly through a cell corner is blocked only when both cells beside the corner occlude (the same no-leak
	/// rule as the Flat corner rule); a cell ignored by that rule is not reported as a blocker.
	/// </summary>
	private bool HeightLineOfSight(int x0, int y0, double eye, int x1, int y1, double targetHeight, List<VisionRaySample>? trace)
	{
		if (x0 == x1 && y0 == y1)
		{
			return true;
		}
		int dxs = x1 - x0, dys = y1 - y0;
		int dx = Math.Abs(dxs), dy = Math.Abs(dys);
		int sx = dxs < 0 ? -1 : 1, sy = dys < 0 ? -1 : 1;
		var lengthSq = (double)dxs * dxs + (double)dys * dys;
		var blocked = false;

		bool Occludes(int cx, int cy, out int sample)
		{
			var t = Math.Clamp(((double)(cx - x0) * dxs + (double)(cy - y0) * dys) / lengthSq, 0d, 1d);
			var rayHeight = eye + (targetHeight - eye) * t;
			var top = OccluderTop(cy * _width + cx, x0 + t * dxs, y0 + t * dys);
			var occludes = rayHeight < top - HeightEpsilon;
			sample = -1;
			if (trace != null)
			{
				sample = trace.Count;
				trace.Add(new VisionRaySample(new CellCoord(cx, cy), t, rayHeight, top, occludes));
			}
			return occludes;
		}

		void Block(int sample)
		{
			blocked = true;
			if (sample >= 0)
			{
				trace![sample] = trace[sample] with { Blocks = true };
			}
		}

		int x = x0, y = y0, ix = 1, iy = 1;
		while (x != x1 || y != y1)
		{
			// Next vertical edge at t = (2*ix - 1) / (2*dx), next horizontal edge at (2*iy - 1) / (2*dy).
			var cmp = ix > dx ? 1L : iy > dy ? -1L : (long)(2 * ix - 1) * dy - (long)(2 * iy - 1) * dx;
			if (cmp < 0)
			{
				x += sx;
				ix++;
			}
			else if (cmp > 0)
			{
				y += sy;
				iy++;
			}
			else
			{
				// Exactly through a corner of the next diagonal cell.
				if (Occludes(x + sx, y, out var sa) & Occludes(x, y + sy, out var sb))
				{
					Block(sa);
					Block(sb);
				}
				x += sx;
				y += sy;
				ix++;
				iy++;
			}
			if ((x != x1 || y != y1) && Occludes(x, y, out var sc))
			{
				Block(sc);
			}
			if (blocked && trace == null)
			{
				return false;
			}
		}
		return !blocked;
	}

	/// <summary>Commits <c>_next[team]</c> into the team's state and lists the cells that changed.</summary>
	private void DiffTeam(ushort team, List<int> revealed, List<int> hidden, out int newlyExplored)
	{
		revealed.Clear();
		hidden.Clear();
		newlyExplored = 0;
		var state = _state[team];
		var next = _next[team];
		for (var i = 0; i < state.Length; i++)
		{
			var wasVisible = (state[i] & Visible) != 0;
			var isVisible = next[i] != 0;
			if (wasVisible == isVisible)
			{
				continue;
			}
			if (isVisible)
			{
				revealed.Add(i);
				if ((state[i] & Explored) == 0)
				{
					newlyExplored++;
				}
				state[i] = Visible | Explored;
			}
			else
			{
				hidden.Add(i);
				state[i] = Explored;
			}
		}
	}

	private void DiffTargets(ushort team, ulong tick, List<EntityRevealed> revealed, List<EntityHidden> hidden)
	{
		var seen = _visibleTargets[team];
		var gained = new List<ulong>();
		var lost = new List<ulong>();
		foreach (var (key, target) in _targets)
		{
			var (x, y) = CellOf(target.X, target.Y);
			var visible = (InBounds(x, y) && (_state[team][y * _width + x] & Visible) != 0)
				|| (_elevatedTargetsLeft && _elevatedTargets[team].Contains(key))
				|| _revealedTargets[team].Contains(key);
			if (visible && !seen.Contains(key))
			{
				gained.Add(key);
			}
			else if (!visible && seen.Contains(key))
			{
				lost.Add(key);
			}
		}
		foreach (var key in seen)
		{
			if (!_targets.ContainsKey(key))
			{
				lost.Add(key);
			}
		}
		if (gained.Count > 0)
		{
			gained.Sort();
			foreach (var key in gained)
			{
				seen.Add(key);
			}
			revealed.Add(new EntityRevealed(tick, team, gained.ConvertAll(EntityId.FromPacked).ToArray()));
		}
		if (lost.Count > 0)
		{
			lost.Sort();
			foreach (var key in lost)
			{
				seen.Remove(key);
			}
			hidden.Add(new EntityHidden(tick, team, lost.ConvertAll(EntityId.FromPacked).ToArray()));
		}
	}
}
