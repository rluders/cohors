namespace Cohors.Logistics;

using System;
using System.Collections.Generic;
using Cohors.Core;
using Cohors.Unlocks;

/// <summary>Stable node identity. Issued from a counter starting at 1 and never reused, so a removed node's ID stays stale. 0 is invalid.</summary>
public readonly record struct NodeId(ulong Value)
{
	public static readonly NodeId Invalid = new(0);

	public bool IsValid => Value != 0;

	public override string ToString() => IsValid ? $"node:{Value}" : "node:invalid";
}

/// <summary>Stable edge identity. Same rules as <see cref="NodeId"/>.</summary>
public readonly record struct EdgeId(ulong Value)
{
	public static readonly EdgeId Invalid = new(0);

	public bool IsValid => Value != 0;

	public override string ToString() => IsValid ? $"edge:{Value}" : "edge:invalid";
}

public enum AccessMode
{
	/// <summary>Any requester may use it.</summary>
	Public,
	/// <summary>Only the owner. A neutral (null) owner means nobody.</summary>
	OwnerOnly,
	/// <summary>The owner plus the listed identities (allies, a shared-supply pact...).</summary>
	AllowList,
}

/// <summary>
/// Who may route through a node or edge. Immutable. The graph never decides what an owner or an ally is:
/// the owner is the team id of the ownership service (M9-03; null is its NEUTRAL owner) and the host lists who else is allowed.
/// </summary>
public sealed class AccessPolicy
{
	private readonly HashSet<TeamId> _allowed;

	public static readonly AccessPolicy Public = new(AccessMode.Public, Array.Empty<TeamId>());
	public static readonly AccessPolicy OwnerOnly = new(AccessMode.OwnerOnly, Array.Empty<TeamId>());

	private AccessPolicy(AccessMode mode, IEnumerable<TeamId> allowed)
	{
		Mode = mode;
		_allowed = new HashSet<TeamId>(allowed);
	}

	public AccessMode Mode { get; }

	/// <summary>Owner plus these identities may pass when <see cref="Mode"/> is <see cref="AccessMode.AllowList"/>.</summary>
	public static AccessPolicy AllowList(IEnumerable<TeamId> allowed)
	{
		ArgumentNullException.ThrowIfNull(allowed);
		return new AccessPolicy(AccessMode.AllowList, allowed);
	}

	public bool Permits(TeamId? owner, TeamId? requester) => Mode switch
	{
		AccessMode.Public => true,
		AccessMode.OwnerOnly => requester is not null && requester == owner,
		AccessMode.AllowList => requester is { } r && (requester == owner || _allowed.Contains(r)),
		_ => false,
	};
}

/// <summary>What a host gives <see cref="LogisticsGraph.AddNode"/>. <see cref="Anchor"/> is the world entity or control point the node stands for; the graph only stores it.</summary>
public readonly record struct NodeSpec(EntityId Anchor = default, TeamId? Owner = null, AccessPolicy? Access = null, bool Enabled = true);

/// <summary>What a host gives <see cref="LogisticsGraph.AddEdge"/>. Directed From to To; add a second edge for the reverse direction. A null <see cref="Capacity"/> is unlimited.</summary>
public readonly record struct EdgeSpec(
	NodeId From, NodeId To, TeamId? Owner = null, AccessPolicy? Access = null, bool Enabled = true,
	long? Capacity = null, long Cost = 1);

/// <summary>A read-only node as of one revision.</summary>
public sealed record NodeInfo(NodeId Id, EntityId Anchor, TeamId? Owner, AccessPolicy Access, bool Enabled);

/// <summary>A read-only edge as of one revision.</summary>
public sealed record EdgeInfo(
	EdgeId Id, NodeId From, NodeId To, TeamId? Owner, AccessPolicy Access, bool Enabled, long? Capacity, long Cost);

public enum MutationKind
{
	AddNode,
	RemoveNode,
	SetNodeEnabled,
	SetNodeOwner,
	AddEdge,
	RemoveEdge,
	SetEdgeEnabled,
	SetEdgeOwner,
	SetEdgeCapacity,
	SetEdgeCost,
}

public enum MutationStatus
{
	Applied,
	/// <summary>The node or edge ID is not live (never existed, removed, or its add was rejected).</summary>
	StaleId,
	/// <summary>An edge endpoint is not a live node.</summary>
	UnknownEndpoint,
	/// <summary>Negative capacity or cost, or a cost beyond <see cref="LogisticsGraph.MaxCost"/>.</summary>
	InvalidValue,
}

/// <summary>One staged mutation's outcome, in staging order. Rejected mutations change nothing.</summary>
public readonly record struct MutationOutcome(MutationKind Kind, MutationStatus Status, ulong NodeId, ulong EdgeId)
{
	public bool Ok => Status == MutationStatus.Applied;
}

/// <summary>
/// The result of <see cref="LogisticsGraph.Commit"/>. <see cref="Revision"/> advances by one when at least one
/// mutation changed the topology, an owner/access policy, an enabled flag, a capacity or a cost; it is unchanged
/// otherwise. The changed ID lists are sorted ascending.
/// </summary>
public sealed record CommitReport(
	ulong Tick, long Revision, bool Changed, IReadOnlyList<MutationOutcome> Outcomes,
	IReadOnlyList<NodeId> ChangedNodes, IReadOnlyList<EdgeId> ChangedEdges);

public enum ConnectivityStatus
{
	Connected,
	Unreachable,
	/// <summary>The source or target ID is not a live node of the snapshot.</summary>
	UnknownNode,
}

public enum UnreachableReason
{
	None,
	/// <summary>The source node is disabled or denies the requester.</summary>
	SourceBlocked,
	/// <summary>The target node is disabled or denies the requester.</summary>
	TargetBlocked,
	/// <summary>Both nodes are usable but no directed route of usable edges and nodes joins them.</summary>
	NoRoute,
}

/// <summary>Is <see cref="Target"/> reachable from <see cref="Source"/> for <see cref="Requester"/>, following edge direction.</summary>
public readonly record struct ConnectivityQuery(NodeId Source, NodeId Target, TeamId? Requester = null);

/// <summary><see cref="Cost"/> is the lowest total transport cost and <see cref="Hops"/> the edge count of the chosen route (ties: fewer hops, then lowest IDs).</summary>
public readonly record struct ConnectivityResult(
	ConnectivityStatus Status, UnreachableReason Reason, long Revision, long Cost, int Hops)
{
	public bool Connected => Status == ConnectivityStatus.Connected;
}

/// <summary>Can <see cref="Demand"/> units per tick move from <see cref="Source"/> to <see cref="Target"/>, summed over every usable route.</summary>
public readonly record struct FlowQuery(NodeId Source, NodeId Target, long Demand, TeamId? Requester = null);

public enum FlowStatus
{
	Feasible,
	/// <summary>A route exists but its capacity is below the demand; see <see cref="FlowResult.Bottleneck"/>.</summary>
	InsufficientCapacity,
	/// <summary>No usable route at all; <see cref="FlowResult.Reason"/> says why.</summary>
	Unreachable,
	UnknownNode,
	/// <summary>Demand is not positive.</summary>
	InvalidDemand,
}

/// <summary>
/// <see cref="MaxFlow"/> is the most the network can carry up to the demand (equal to the demand when feasible).
/// <see cref="Bottleneck"/> is the minimum cut when capacity is short: the saturated edges whose removal from
/// the network would separate source from target, sorted by ID. It is empty otherwise.
/// </summary>
public sealed record FlowResult(
	FlowStatus Status, UnreachableReason Reason, long Revision, long Demand, long MaxFlow, IReadOnlyList<EdgeId> Bottleneck)
{
	public bool Feasible => Status == FlowStatus.Feasible;
}
