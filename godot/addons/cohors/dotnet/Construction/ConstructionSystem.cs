namespace RTSFramework.Construction;

using System;
using System.Collections.Generic;
using RTSFramework.Core;

/// <summary>
/// Building placement and construction-site lifecycle. Plain C#: no Godot types, no scenes, no clock.
/// Placement is a transaction: <see cref="Preview"/> is read-only, <see cref="Commit"/> revalidates
/// against the current world and reserves the footprint atomically, and the accepted placement becomes a
/// construction site that builders (through <see cref="Contribute"/>) or the simulation tick
/// (through <see cref="Step"/>) advance with integer work.
///
/// Who builds, how fast and which scene appears are the game's: this class holds no builder policy and
/// never instantiates anything. On completion the event hands the host the reservation token; on cancel or
/// failure the reservation is released exactly once. Final sites are forgotten, so the host keeps the
/// completion event's <see cref="ConstructionSiteInfo"/>.
/// </summary>
public sealed class ConstructionSystem
{
	private sealed class Site
	{
		public ConstructionSiteId Id;
		public long RequestId;
		public EntityId Owner;
		public string DefinitionKey = "";
		public PlacementPoint Position;
		public double RotationRadians;
		public ReservationToken Reservation;
		public long Required;
		public long Done;
		public long PassivePerTick;
		public ConstructionState State;
		public long Revision;
		public object? Payload;
		public ulong LastContributionTick;
		public bool HasContribution;
		public readonly HashSet<EntityId> BuildersThisTick = new();

		public ConstructionSiteInfo Info() =>
			new(Id, Owner, DefinitionKey, Position, RotationRadians, Reservation, Required, Done, State, Revision, Payload);
	}

	private readonly PlacementValidator _validator;
	private readonly ConstructionEventSink? _sink;
	private readonly Dictionary<ConstructionSiteId, Site> _sites = new();
	private readonly List<Site> _order = new();
	private readonly HashSet<long> _liveRequests = new();
	private long _nextSite = 1;

	public ConstructionSystem(PlacementValidator validator, ConstructionEventSink? sink = null)
	{
		_validator = validator ?? throw new ArgumentNullException(nameof(validator));
		_sink = sink;
	}

	/// <summary>The simulation tick: counts <see cref="Step"/> calls and stamps events.</summary>
	public ulong Tick { get; private set; }

	/// <summary>Sites that are not final.</summary>
	public int ActiveSiteCount => _order.Count;

	public PlacementValidator Validator => _validator;

	/// <summary>Validates without changing the world or any site.</summary>
	public PlacementResult Preview(PlacementRequest request) => _validator.Preview(request);

	/// <summary>
	/// Revalidates and reserves. A request ID that already has a live site is rejected as a duplicate, and
	/// a commit pinned to an older <see cref="PlacementRequest.ExpectedRevision"/> is rejected as stale.
	/// If the adapter refuses the reservation (a race) nothing is created.
	/// </summary>
	public PlacementResult Commit(PlacementRequest request)
	{
		ArgumentNullException.ThrowIfNull(request);
		if (_liveRequests.Contains(request.RequestId))
		{
			return PlacementResult.Reject(_validator.World?.Revision ?? 0,
				new PlacementViolation(PlacementReason.DuplicateRequest, "", $"request {request.RequestId} already has a live site"));
		}
		var verdict = _validator.ValidateForCommit(request, out var shape);
		if (!verdict.Accepted)
		{
			return verdict;
		}
		var world = _validator.World!;
		if (!world.TryReserve(shape!, out var token) || !token.IsValid)
		{
			return PlacementResult.Reject(world.Revision,
				new PlacementViolation(PlacementReason.ReservationFailed, "", "the world refused the reservation"));
		}
		var site = new Site
		{
			Id = new ConstructionSiteId(_nextSite++),
			RequestId = request.RequestId,
			Owner = request.Owner,
			DefinitionKey = request.DefinitionKey,
			Position = request.Position,
			RotationRadians = request.RotationRadians,
			Reservation = token,
			Required = request.RequiredWork,
			PassivePerTick = request.PassiveWorkPerTick,
			State = ConstructionState.Reserved,
			Revision = 1,
			Payload = request.Payload,
		};
		_sites.Add(site.Id, site);
		_order.Add(site);
		_liveRequests.Add(site.RequestId);
		Emit(ConstructionEventKind.Placed, site, "", false);
		return PlacementResult.Ok(world.Revision, site.Id);
	}

	/// <summary>
	/// Commits several requests in ascending <see cref="PlacementRequest.RequestId"/> order (ties keep
	/// input order), so overlapping requests resolve the same way on every run: the lowest ID wins.
	/// Results come back in that order too.
	/// </summary>
	public IReadOnlyList<PlacementResult> CommitBatch(IReadOnlyList<PlacementRequest> requests)
	{
		ArgumentNullException.ThrowIfNull(requests);
		var indexed = new (long Id, int Index)[requests.Count];
		for (var i = 0; i < indexed.Length; i++)
		{
			indexed[i] = (requests[i].RequestId, i);
		}
		Array.Sort(indexed, static (a, b) => a.Id != b.Id ? a.Id.CompareTo(b.Id) : a.Index.CompareTo(b.Index));
		var results = new List<PlacementResult>(indexed.Length);
		foreach (var entry in indexed)
		{
			results.Add(Commit(requests[entry.Index]));
		}
		return results;
	}

	/// <summary>
	/// A builder adds integer work. Zero or negative work, an invalid builder ID, a repeat of
	/// site+builder+tick and an older tick are rejected and change nothing; work beyond what is left is
	/// clamped. The first applied work starts the site; reaching the requirement completes it once.
	/// </summary>
	public ContributionResult Contribute(ConstructionSiteId siteId, EntityId builder, long amount, ulong tick)
	{
		if (!_sites.TryGetValue(siteId, out var site))
		{
			return new ContributionResult(ContributionStatus.UnknownSite, 0, default);
		}
		if (amount <= 0)
		{
			return new ContributionResult(ContributionStatus.InvalidAmount, 0, site.Info());
		}
		if (!builder.IsValid)
		{
			return new ContributionResult(ContributionStatus.InvalidBuilder, 0, site.Info());
		}
		if (site.HasContribution && tick < site.LastContributionTick)
		{
			return new ContributionResult(ContributionStatus.StaleTick, 0, site.Info());
		}
		if (!site.HasContribution || tick > site.LastContributionTick)
		{
			site.BuildersThisTick.Clear();
			site.LastContributionTick = tick;
			site.HasContribution = true;
		}
		if (!site.BuildersThisTick.Add(builder))
		{
			return new ContributionResult(ContributionStatus.Duplicate, 0, site.Info());
		}
		var applied = AddWork(site, amount);
		return new ContributionResult(ContributionStatus.Applied, applied, site.Info());
	}

	/// <summary>Cancels a non-final site and releases its reservation. False for an unknown or final site.</summary>
	public bool Cancel(ConstructionSiteId siteId, string detail = "") => Terminate(siteId, ConstructionState.Cancelled, detail);

	/// <summary>Marks a non-final site failed (destroyed, owner lost, ...) and releases its reservation.</summary>
	public bool Fail(ConstructionSiteId siteId, string detail = "") => Terminate(siteId, ConstructionState.Failed, detail);

	public bool TryGetSite(ConstructionSiteId siteId, out ConstructionSiteInfo info)
	{
		if (_sites.TryGetValue(siteId, out var site))
		{
			info = site.Info();
			return true;
		}
		info = default;
		return false;
	}

	/// <summary>
	/// One simulation tick: applies each site's passive work in site-ID order, then advances
	/// <see cref="Tick"/>. Returns the number of sites completed.
	/// </summary>
	public int Step()
	{
		var completed = 0;
		// Sinks run synchronously and may cancel or fail any site, so walk a snapshot and skip what left.
		var snapshot = _order.ToArray();
		foreach (var site in snapshot)
		{
			if (site.PassivePerTick > 0 && _sites.ContainsKey(site.Id))
			{
				AddWork(site, site.PassivePerTick);
				if (site.State == ConstructionState.Completed)
				{
					completed++;
				}
			}
		}
		Tick++;
		return completed;
	}

	private long AddWork(Site site, long amount)
	{
		var applied = Math.Min(amount, site.Required - site.Done);
		site.Done += applied;
		site.Revision++;
		if (site.State == ConstructionState.Reserved)
		{
			site.State = ConstructionState.UnderConstruction;
			Emit(ConstructionEventKind.Started, site, "", false);
			if (!_sites.ContainsKey(site.Id))
			{
				return applied; // the sink cancelled or failed the site: it must not also complete
			}
		}
		if (site.Done >= site.Required)
		{
			site.State = ConstructionState.Completed;
			Forget(site);
			Emit(ConstructionEventKind.Completed, site, "", false);
		}
		return applied;
	}

	private bool Terminate(ConstructionSiteId siteId, ConstructionState state, string detail)
	{
		if (!_sites.TryGetValue(siteId, out var site))
		{
			return false;
		}
		var released = _validator.World is { } world && world.Release(site.Reservation);
		site.State = state;
		site.Revision++;
		Forget(site);
		Emit(state == ConstructionState.Cancelled ? ConstructionEventKind.Cancelled : ConstructionEventKind.Failed, site, detail, released);
		return true;
	}

	private void Forget(Site site)
	{
		_sites.Remove(site.Id);
		_order.Remove(site);
		_liveRequests.Remove(site.RequestId);
	}

	private void Emit(ConstructionEventKind kind, Site site, string detail, bool released) =>
		_sink?.Invoke(new ConstructionEvent(kind, site.Info(), Tick, detail, released));
}
