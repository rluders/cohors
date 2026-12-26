namespace Cohors.Combat;

using System;
using System.Collections.Generic;
using Godot;
using Cohors.Core;
using Cohors.Environment;
using Cohors.Movement;
using Cohors.Navigation;
using Cohors.Navigation.Grid;

/// <summary>
/// GDScript-facing handle on the cover and terrain queries (M8-09): the same contract as
/// <see cref="CoverQuery"/>, over a grid and shared geometry publisher this bridge owns. Edits
/// (<c>SetElevation</c>, <c>SetOccluder</c>, <c>ClearOccluder</c>, <c>SetTerrainTag</c>) are staged and
/// become visible to queries at <c>commit()</c>, as for any other snapshot consumer. GDScript passes ground positions
/// (3D: x,z; 2D: x,y) and heights, and gets plain Dictionaries of facts back; mapping them to damage
/// or accuracy stays in the game's script. One call per pair or per batch, never per entity per frame.
///
/// Cover positions (#452): <c>find_positions</c> searches the cells a unit can reach for the least exposed
/// ones (<see cref="CoverPositionFinder"/>); <c>claim</c>/<c>release</c> hold a cell per entity
/// (<see cref="CoverReservations"/>); <c>check_claim</c> re-tests a held cell against the present threats;
/// <c>submit</c>/<c>process</c> run many searches with a budget per tick (<see cref="CoverPositionScheduler"/>).
/// Walkability is the movement domain's grid: <c>ground</c> is this bridge's own grid (<c>set_blocked</c>),
/// other domains are bound with <c>set_domain_grid</c>.
/// </summary>
[GlobalClass]
public partial class CoverBridge : RefCounted
{
	/// <summary>The domain whose walkability is this bridge's own grid.</summary>
	public const string GroundDomain = "ground";

	private NavigationWorld _world = new(1, 1, 1f, 1);
	private EnvironmentGeometryPublisher _publisher;
	private SnapshotCoverGeometry _geometry;
	private readonly Dictionary<string, NavigationWorld> _domains = new();
	private readonly CoverReservations _reservations = new();
	private readonly CoverPositionScheduler _scheduler = new();
	private readonly CoverPositionFinder _finder = new();
	private readonly List<CoverAssignment> _assignments = new();
	private readonly List<GodotObject> _channels = new();
	private readonly Callable _listener;
	private CoverCandidate[] _candidates = new CoverCandidate[8];

	public CoverBridge()
	{
		_publisher = new EnvironmentGeometryPublisher(_world);
		_geometry = new SnapshotCoverGeometry(_publisher.Current);
		_listener = Callable.From<GodotObject>(OnEvent);
	}

	/// <summary>Builds an empty grid. Replaces any earlier data, domain grids, claims and queued searches.</summary>
	public void configure(int widthCells, int heightCells, float cellSize, Vector2 origin)
	{
		_world = new NavigationWorld(widthCells, heightCells, cellSize, 16, origin.X, origin.Y);
		_publisher = new EnvironmentGeometryPublisher(_world);
		_geometry = new SnapshotCoverGeometry(_publisher.Current);
		_domains.Clear();
		_reservations.Clear();
		_scheduler.Clear();
	}

	/// <summary>
	/// Marks a cell of the ground domain as not walkable (or walkable again). A blocked cell is also a
	/// navigation-derived occluder of unknown height (a wall) unless authored occlusion says otherwise. Staged until <c>commit()</c>
	/// for cover; searches read walkability at once.
	/// </summary>
	public bool set_blocked(Vector2I cell, bool blocked) => _world.SetBlocked(new CellCoord(cell.X, cell.Y), blocked);

	/// <summary>
	/// Binds the walkable cells of a movement domain other than <c>ground</c> (for example the grid of its grid
	/// backend). The grid must have this bridge's layout (size, cell size, origin); a null grid unbinds the domain.
	/// </summary>
	public bool set_domain_grid(StringName domain, NavigationGridResource? grid)
	{
		var id = domain.ToString();
		if (id.Length == 0 || id == GroundDomain) return false;
		if (grid == null)
		{
			return _domains.Remove(id);
		}
		var world = grid.World;
		if (world == null || world.WidthCells != _world.WidthCells || world.HeightCells != _world.HeightCells
			|| world.CellSize != _world.CellSize || world.OriginX != _world.OriginX || world.OriginY != _world.OriginY)
			return false;
		_domains[id] = world;
		return true;
	}

	public bool set_elevation(Vector2I cell, float elevation) => _world.SetElevation(new CellCoord(cell.X, cell.Y), elevation);

	/// <summary>Stages an occluder with a known top height (≥ 0; false otherwise or outside the grid).</summary>
	public bool set_occluder(Vector2I cell, float topHeight) =>
		float.IsFinite(topHeight) && topHeight >= 0f
		&& _publisher.StageOcclusion(new CellCoord(cell.X, cell.Y), OcclusionState.Occluder, topHeight);

	/// <summary>Stages "no occlusion data" for the cell (the authored data is removed).</summary>
	public bool clear_occluder(Vector2I cell) => _publisher.StageOcclusion(new CellCoord(cell.X, cell.Y), OcclusionState.Unknown);

	/// <summary>Stages an opaque terrain tag id (1..65535; 0 clears it).</summary>
	public bool set_terrain_tag(Vector2I cell, int tag) =>
		tag >= 0 && tag <= ushort.MaxValue && _publisher.StageTerrainTag(new CellCoord(cell.X, cell.Y), (ushort)tag);

	/// <summary>Publishes staged edits as one snapshot generation; queries read it from now on.</summary>
	public void commit()
	{
		_geometry = new SnapshotCoverGeometry(_publisher.Commit());
	}

	public long get_revision() => (long)_geometry.Revision;

	/// <summary>Keys: status ("ok", "invalid_input", "out_of_bounds"), revision, exposure, cover_class ("none","light","heavy","full"), samples, blocked_samples, first_blocking_cell.</summary>
	public Godot.Collections.Dictionary query(Vector2 attackerGround, float attackerHeight, Vector2 targetGround, float targetHeight, float targetRadius)
	{
		var r = CoverQuery.Evaluate(_geometry, new CoverRequest(
			new Vec2(attackerGround.X, attackerGround.Y), attackerHeight,
			new Vec2(targetGround.X, targetGround.Y), targetHeight, targetRadius));
		return new Godot.Collections.Dictionary
		{
			["status"] = StatusName(r.Status),
			["revision"] = (long)r.Revision,
			["exposure"] = r.Exposure,
			["cover_class"] = r.Class.ToString().ToLowerInvariant(),
			["samples"] = r.SampleCount,
			["blocked_samples"] = r.BlockedSamples,
			["first_blocking_cell"] = new Vector2I(r.FirstBlockingCellX, r.FirstBlockingCellY),
		};
	}

	/// <summary>Keys: status, revision, elevation, slope_degrees, occludes, tag (0 when none).</summary>
	public Godot.Collections.Dictionary get_terrain_facts(Vector2 ground)
	{
		var f = CoverQuery.GetTerrainFacts(_geometry, new Vec2(ground.X, ground.Y));
		return new Godot.Collections.Dictionary
		{
			["status"] = StatusName(f.Status),
			["revision"] = (long)f.Revision,
			["elevation"] = f.Elevation,
			["slope_degrees"] = f.SlopeDegrees,
			["occludes"] = f.Occludes,
			["tag"] = (int)f.Tag,
		};
	}

	/// <summary>
	/// Searches the cells the unit can reach for positions in cover; best first. Request keys (all but
	/// <c>position</c> and <c>radius</c> optional): <c>entity</c> (int; cells claimed by others are skipped),
	/// <c>position</c> (Vector2 ground), <c>radius</c> (walking distance), <c>threats</c> (PackedVector2Array ground),
	/// <c>threat_heights</c> (PackedFloat32Array, absolute; missing entries are 0), <c>cover_height</c> (above the
	/// ground, 0), <c>fire_height</c> (above the ground, default <c>cover_height</c>), <c>unit_radius</c> (0),
	/// <c>target</c> (Vector2 ground), <c>target_height</c> (0), <c>weapon_range</c> (no limit),
	/// <c>max_candidates</c> (8), <c>exposure_weight</c> (1), <c>walk_weight</c> (0), <c>target_weight</c> (0),
	/// <c>domain</c> (<c>ground</c>), <c>claim</c> (false: true claims the best candidate for <c>entity</c>).
	/// Returns <c>status</c> ("ok", "invalid_input", "out_of_bounds", "unknown_domain"), <c>revision</c>,
	/// <c>claimed</c> and <c>candidates</c>: Dictionaries with <c>cell</c>, <c>position</c>, <c>elevation</c>,
	/// <c>exposure</c>, <c>walk_distance</c>, <c>target_distance</c>, <c>score</c>.
	/// </summary>
	public Godot.Collections.Dictionary find_positions(Godot.Collections.Dictionary request)
	{
		var revision = (long)_geometry.Revision;
		var candidates = new Godot.Collections.Array();
		var result = new Godot.Collections.Dictionary
		{
			["status"] = "ok", ["revision"] = revision, ["claimed"] = false, ["candidates"] = candidates,
		};
		if (!TryReadRequest(request, out var r, out var walk, out var failure))
		{
			result["status"] = failure;
			return result;
		}
		var threats = ReadThreats(request);
		if (_candidates.Length < r.MaxCandidates) _candidates = new CoverCandidate[r.MaxCandidates];
		var status = _finder.Find(_geometry, walk, _reservations, r, threats, _candidates, out var count);
		result["status"] = StatusName(status);
		for (var i = 0; i < count; i++) candidates.Add(CandidateToDictionary(_candidates[i]));
		if (count > 0 && request.TryGetValue("claim", out var claim) && claim.AsBool())
		{
			result["claimed"] = _reservations.TryClaim(r.Unit, new CoverClaim(_candidates[0].CellX, _candidates[0].CellY, r.CoverHeight, r.UnitRadius));
		}
		return result;
	}

	/// <summary>Claims a cell for an entity, releasing its earlier claim. False for an invalid entity, a cell outside the grid, or a cell another entity holds.</summary>
	public bool claim(long entity, Vector2I cell, float coverHeight, float unitRadius)
	{
		if (!_world.InBounds(new CellCoord(cell.X, cell.Y)) || !float.IsFinite(coverHeight) || !float.IsFinite(unitRadius) || unitRadius < 0f)
			return false;
		return _reservations.TryClaim(EntityId.FromGodot(entity), new CoverClaim(cell.X, cell.Y, coverHeight, unitRadius));
	}

	/// <summary>Frees the entity's claim and drops its queued search. False when it had neither.</summary>
	public bool release(long entity)
	{
		var id = EntityId.FromGodot(entity);
		var cancelled = _scheduler.Cancel(id);
		return _reservations.Release(id) | cancelled;
	}

	/// <summary>The entity's claim: <c>cell</c>, <c>position</c>, <c>cover_height</c>, <c>unit_radius</c>; empty when it holds none.</summary>
	public Godot.Collections.Dictionary get_claim(long entity)
	{
		if (!_reservations.TryGetClaim(EntityId.FromGodot(entity), out var c)) return new Godot.Collections.Dictionary();
		var (x, y) = _world.CellToWorld(new CellCoord(c.CellX, c.CellY));
		return new Godot.Collections.Dictionary
		{
			["cell"] = new Vector2I(c.CellX, c.CellY), ["position"] = new Vector2(x, y),
			["cover_height"] = c.CoverHeight, ["unit_radius"] = c.UnitRadius,
		};
	}

	/// <summary>The entity holding a cell, or 0.</summary>
	public long get_claimant(Vector2I cell)
	{
		var e = _reservations.ClaimantOf(cell.X, cell.Y);
		return e.IsValid ? e.ToGodot() : 0;
	}

	public int get_claim_count() => _reservations.Count;

	/// <summary>
	/// Re-tests the entity's claim against the present threats. Returns <c>status</c> ("ok", "invalid_input",
	/// "out_of_bounds", "no_claim"), <c>exposure</c> (the worst over the threats) and <c>protects</c>
	/// (exposure at most <paramref name="maxExposure"/>). A unit whose claim no longer protects has to move.
	/// </summary>
	public Godot.Collections.Dictionary check_claim(long entity, Vector2[] threats, float[] threatHeights, float maxExposure)
	{
		if (!_reservations.TryGetClaim(EntityId.FromGodot(entity), out var c))
			return new Godot.Collections.Dictionary { ["status"] = "no_claim", ["exposure"] = 0f, ["protects"] = false };
		var r = CoverPositionFinder.CheckClaim(_geometry, _world, c, Threats(threats, threatHeights), maxExposure);
		return new Godot.Collections.Dictionary { ["status"] = StatusName(r.Status), ["exposure"] = r.Exposure, ["protects"] = r.Protects };
	}

	/// <summary>
	/// Queues a search for <c>process</c>: the same request keys as <c>find_positions</c> except <c>threats</c>,
	/// <c>threat_heights</c>, <c>max_candidates</c> and <c>claim</c> (the scheduler always claims the best). <c>entity</c>
	/// is required; a second request of the same entity replaces the first. False for an invalid request.
	/// </summary>
	public bool submit(Godot.Collections.Dictionary request)
	{
		if (!TryReadRequest(request, out var r, out var walk, out _) || !r.Unit.IsValid) return false;
		return _scheduler.Enqueue(r, walk);
	}

	public int get_pending_count() => _scheduler.Pending;

	/// <summary>
	/// Runs at most <paramref name="budget"/> queued searches against one threat list, in queue order; each claims its
	/// best cell before the next one runs. The rest stay queued. Returns one Dictionary per search: <c>entity</c>,
	/// <c>status</c>, <c>claimed</c> and, when claimed, the <c>candidate</c> (as in <c>find_positions</c>).
	/// </summary>
	public Godot.Collections.Array process(Vector2[] threats, float[] threatHeights, int budget)
	{
		var output = new Godot.Collections.Array();
		_assignments.Clear();
		_scheduler.Process(_geometry, _reservations, Threats(threats, threatHeights), budget, _assignments);
		foreach (var a in _assignments)
		{
			var item = new Godot.Collections.Dictionary
			{
				["entity"] = a.Unit.ToGodot(), ["status"] = StatusName(a.Status), ["claimed"] = a.Claimed,
			};
			if (a.Claimed) item["candidate"] = CandidateToDictionary(a.Best);
			output.Add(item);
		}
		return output;
	}

	/// <summary>
	/// Releases claims and drops queued searches from events: <c>entity_destroyed</c>, <c>entity_despawned</c> and
	/// <c>order_issued</c> name the entity in <c>subject</c>. Bind the entity, combat and order channels; each bind adds
	/// one. False when the channel is null or refuses the subscription.
	/// </summary>
	public bool bind_events(GodotObject channel)
	{
		if (channel == null || _channels.Contains(channel) || !(bool)channel.Call("subscribe", _listener)) return false;
		_channels.Add(channel);
		return true;
	}

	public void unbind_events()
	{
		foreach (var channel in _channels)
		{
			if (GodotObject.IsInstanceValid(channel)) channel.Call("unsubscribe", _listener);
		}
		_channels.Clear();
	}

	private void OnEvent(GodotObject gameEvent)
	{
		var name = (StringName)gameEvent.Get("name");
		if (name == "entity_destroyed" || name == "entity_despawned" || name == "order_issued")
		{
			release((long)gameEvent.Get("subject"));
		}
	}

	private string DomainOf(Godot.Collections.Dictionary request) =>
		request.TryGetValue("domain", out var d) ? d.AsString() : GroundDomain;

	private bool TryWalkGrid(string domain, out NavigationWorld walk)
	{
		if (domain == GroundDomain)
		{
			walk = _world;
			return true;
		}
		return _domains.TryGetValue(domain, out walk!);
	}

	private bool TryReadRequest(Godot.Collections.Dictionary d, out CoverPositionRequest request, out NavigationWorld walk, out string failure)
	{
		request = default;
		failure = "invalid_input";
		if (!TryWalkGrid(DomainOf(d), out walk))
		{
			failure = "unknown_domain";
			return false;
		}
		if (!d.TryGetValue("position", out var position) || position.VariantType != Variant.Type.Vector2
			|| !d.TryGetValue("radius", out var radius))
			return false;
		var ground = position.AsVector2();
		var coverHeight = Float(d, "cover_height", 0f);
		var hasTarget = d.TryGetValue("target", out var target) && target.VariantType == Variant.Type.Vector2;
		var targetGround = hasTarget ? target.AsVector2() : Vector2.Zero;
		var max = d.TryGetValue("max_candidates", out var m) ? m.AsInt32() : 8;
		if (max < 0 || max > 1024) return false;
		request = new CoverPositionRequest(
			d.TryGetValue("entity", out var e) ? EntityId.FromGodot(e.AsInt64()) : EntityId.Invalid,
			new Vec2(ground.X, ground.Y),
			radius.AsSingle(),
			coverHeight,
			Float(d, "fire_height", coverHeight),
			Float(d, "unit_radius", 0f),
			hasTarget,
			new Vec2(targetGround.X, targetGround.Y),
			Float(d, "target_height", 0f),
			Float(d, "weapon_range", float.PositiveInfinity),
			max,
			new CoverPositionWeights(Float(d, "exposure_weight", 1f), Float(d, "walk_weight", 0f), Float(d, "target_weight", 0f)));
		return true;
	}

	private static float Float(Godot.Collections.Dictionary d, string key, float fallback) =>
		d.TryGetValue(key, out var v) ? v.AsSingle() : fallback;

	private static CoverThreat[] ReadThreats(Godot.Collections.Dictionary d)
	{
		var grounds = d.TryGetValue("threats", out var t) ? t.AsVector2Array() : Array.Empty<Vector2>();
		var heights = d.TryGetValue("threat_heights", out var h) ? h.AsFloat32Array() : Array.Empty<float>();
		return Threats(grounds, heights);
	}

	private static CoverThreat[] Threats(Vector2[] grounds, float[] heights)
	{
		var threats = new CoverThreat[grounds.Length];
		for (var i = 0; i < grounds.Length; i++)
		{
			threats[i] = new CoverThreat(new Vec2(grounds[i].X, grounds[i].Y), i < heights.Length ? heights[i] : 0f);
		}
		return threats;
	}

	private static Godot.Collections.Dictionary CandidateToDictionary(in CoverCandidate c) => new()
	{
		["cell"] = new Vector2I(c.CellX, c.CellY),
		["position"] = new Vector2(c.Ground.X, c.Ground.Y),
		["elevation"] = c.Elevation,
		["exposure"] = c.Exposure,
		["walk_distance"] = c.WalkDistance,
		["target_distance"] = c.TargetDistance,
		["score"] = c.Score,
	};

	private static string StatusName(EnvironmentQueryStatus s) => s switch
	{
		EnvironmentQueryStatus.Ok => "ok",
		EnvironmentQueryStatus.InvalidInput => "invalid_input",
		_ => "out_of_bounds",
	};
}
