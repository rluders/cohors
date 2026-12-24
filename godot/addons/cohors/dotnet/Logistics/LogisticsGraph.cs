namespace Cohors.Logistics;

using System;
using System.Collections.Generic;
using System.Linq;
using Cohors.Core;
using Cohors.Unlocks;

/// <summary>
/// The explicit directed logistics graph (M11-05). Plain C#: no Node, no SceneTree scan, no navigation, no
/// resource balances. The host adds nodes (anchored to its entities or control points) and edges; the graph
/// answers connectivity and capacity feasibility, nothing else.
/// <para>
/// Every mutation is <b>staged</b> and applied by <see cref="Commit"/>, which the host calls once at a tick
/// boundary. Until then readers see the previous <see cref="Current"/> snapshot, so topology never changes
/// under a query. A commit that changed anything publishes a new snapshot and advances <see cref="Revision"/>
/// by one. IDs are issued when staging (so the host can wire edges to nodes added in the same tick) and are
/// never reused. Not thread-safe. Nothing is allocated or scheduled until a graph is created: a game that
/// does not use logistics pays nothing.
/// </para>
/// </summary>
public sealed class LogisticsGraph
{
	/// <summary>Upper bound for one edge's transport cost, so route sums cannot overflow.</summary>
	public const long MaxCost = 1_000_000_000_000;

	private readonly record struct Mutation(
		MutationKind Kind, ulong NodeId = 0, ulong EdgeId = 0, NodeSpec Node = default, EdgeSpec Edge = default,
		TeamId? Owner = null, AccessPolicy? Access = null, bool Flag = false, long? Capacity = null, long Cost = 0);

	private readonly SortedDictionary<ulong, NodeInfo> _nodes = new();
	private readonly SortedDictionary<ulong, EdgeInfo> _edges = new();
	private readonly List<Mutation> _staged = new();
	private ulong _nextNode = 1;
	private ulong _nextEdge = 1;

	public LogisticsGraph()
	{
		Current = new LogisticsSnapshot(0, 0, Array.Empty<NodeInfo>(), Array.Empty<EdgeInfo>());
	}

	/// <summary>The published snapshot. Readers keep using it while mutations wait for the next commit.</summary>
	public LogisticsSnapshot Current { get; private set; }

	public long Revision => Current.Revision;

	/// <summary>Mutations staged and not yet committed.</summary>
	public int PendingCount => _staged.Count;

	/// <summary>True when a result or snapshot taken at <paramref name="revision"/> still describes the current graph.</summary>
	public bool IsCurrent(long revision) => revision == Current.Revision;

	public NodeId AddNode(in NodeSpec spec)
	{
		var id = new NodeId(_nextNode++);
		_staged.Add(new Mutation(MutationKind.AddNode, NodeId: id.Value, Node: spec));
		return id;
	}

	public void RemoveNode(NodeId id) => _staged.Add(new Mutation(MutationKind.RemoveNode, NodeId: id.Value));

	public void SetNodeEnabled(NodeId id, bool enabled) =>
		_staged.Add(new Mutation(MutationKind.SetNodeEnabled, NodeId: id.Value, Flag: enabled));

	/// <summary>Changes who owns the node and who may route through it.</summary>
	public void SetNodeOwner(NodeId id, TeamId? owner, AccessPolicy? access = null) =>
		_staged.Add(new Mutation(MutationKind.SetNodeOwner, NodeId: id.Value, Owner: owner, Access: access));

	public EdgeId AddEdge(in EdgeSpec spec)
	{
		var id = new EdgeId(_nextEdge++);
		_staged.Add(new Mutation(MutationKind.AddEdge, EdgeId: id.Value, Edge: spec));
		return id;
	}

	public void RemoveEdge(EdgeId id) => _staged.Add(new Mutation(MutationKind.RemoveEdge, EdgeId: id.Value));

	public void SetEdgeEnabled(EdgeId id, bool enabled) =>
		_staged.Add(new Mutation(MutationKind.SetEdgeEnabled, EdgeId: id.Value, Flag: enabled));

	public void SetEdgeOwner(EdgeId id, TeamId? owner, AccessPolicy? access = null) =>
		_staged.Add(new Mutation(MutationKind.SetEdgeOwner, EdgeId: id.Value, Owner: owner, Access: access));

	/// <summary>A null capacity is unlimited.</summary>
	public void SetEdgeCapacity(EdgeId id, long? capacity) =>
		_staged.Add(new Mutation(MutationKind.SetEdgeCapacity, EdgeId: id.Value, Capacity: capacity));

	public void SetEdgeCost(EdgeId id, long cost) =>
		_staged.Add(new Mutation(MutationKind.SetEdgeCost, EdgeId: id.Value, Cost: cost));

	/// <summary>
	/// Applies every staged mutation in staging order and publishes the result. A rejected mutation changes
	/// nothing and is reported in <see cref="CommitReport.Outcomes"/>. Removing a node removes its edges.
	/// A mutation that sets the value a node or edge already has is applied but is not a change: if nothing
	/// changed, the revision and snapshot stay as they are.
	/// </summary>
	public CommitReport Commit(ulong tick)
	{
		var outcomes = new List<MutationOutcome>(_staged.Count);
		var changedNodes = new SortedSet<ulong>();
		var changedEdges = new SortedSet<ulong>();
		foreach (var m in _staged) { outcomes.Add(Apply(m, changedNodes, changedEdges)); }
		_staged.Clear();

		var changed = changedNodes.Count > 0 || changedEdges.Count > 0;
		if (changed)
		{
			Current = new LogisticsSnapshot(Current.Revision + 1, tick, _nodes.Values.ToArray(), _edges.Values.ToArray());
		}
		return new CommitReport(tick, Current.Revision, changed, outcomes,
			changedNodes.Select(v => new NodeId(v)).ToArray(), changedEdges.Select(v => new EdgeId(v)).ToArray());
	}

	private static bool ValidEdgeValues(long? capacity, long cost) => (capacity is null or >= 0) && cost is >= 0 and <= MaxCost;

	private MutationOutcome Apply(Mutation m, SortedSet<ulong> changedNodes, SortedSet<ulong> changedEdges)
	{
		MutationOutcome Out(MutationStatus s) => new(m.Kind, s, m.NodeId, m.EdgeId);

		switch (m.Kind)
		{
			case MutationKind.AddNode:
				_nodes[m.NodeId] = new NodeInfo(new NodeId(m.NodeId), m.Node.Anchor, m.Node.Owner, m.Node.Access ?? AccessPolicy.Public, m.Node.Enabled);
				changedNodes.Add(m.NodeId);
				return Out(MutationStatus.Applied);

			case MutationKind.RemoveNode:
				if (!_nodes.Remove(m.NodeId)) { return Out(MutationStatus.StaleId); }
				changedNodes.Add(m.NodeId);
				foreach (var e in _edges.Values.Where(e => e.From.Value == m.NodeId || e.To.Value == m.NodeId).ToList())
				{
					_edges.Remove(e.Id.Value);
					changedEdges.Add(e.Id.Value);
				}
				return Out(MutationStatus.Applied);

			case MutationKind.SetNodeEnabled:
			case MutationKind.SetNodeOwner:
				if (!_nodes.TryGetValue(m.NodeId, out var node)) { return Out(MutationStatus.StaleId); }
				var updatedNode = m.Kind == MutationKind.SetNodeEnabled
					? node with { Enabled = m.Flag }
					: node with { Owner = m.Owner, Access = m.Access ?? node.Access };
				if (!SameNode(node, updatedNode)) { _nodes[m.NodeId] = updatedNode; changedNodes.Add(m.NodeId); }
				return Out(MutationStatus.Applied);

			case MutationKind.AddEdge:
				if (!_nodes.ContainsKey(m.Edge.From.Value) || !_nodes.ContainsKey(m.Edge.To.Value)) { return Out(MutationStatus.UnknownEndpoint); }
				if (!ValidEdgeValues(m.Edge.Capacity, m.Edge.Cost)) { return Out(MutationStatus.InvalidValue); }
				_edges[m.EdgeId] = new EdgeInfo(new EdgeId(m.EdgeId), m.Edge.From, m.Edge.To, m.Edge.Owner,
					m.Edge.Access ?? AccessPolicy.Public, m.Edge.Enabled, m.Edge.Capacity, m.Edge.Cost);
				changedEdges.Add(m.EdgeId);
				return Out(MutationStatus.Applied);

			case MutationKind.RemoveEdge:
				if (!_edges.Remove(m.EdgeId)) { return Out(MutationStatus.StaleId); }
				changedEdges.Add(m.EdgeId);
				return Out(MutationStatus.Applied);

			default:
				if (!_edges.TryGetValue(m.EdgeId, out var edge)) { return Out(MutationStatus.StaleId); }
				if (m.Kind == MutationKind.SetEdgeCapacity && m.Capacity is < 0) { return Out(MutationStatus.InvalidValue); }
				if (m.Kind == MutationKind.SetEdgeCost && m.Cost is < 0 or > MaxCost) { return Out(MutationStatus.InvalidValue); }
				var updated = m.Kind switch
				{
					MutationKind.SetEdgeEnabled => edge with { Enabled = m.Flag },
					MutationKind.SetEdgeOwner => edge with { Owner = m.Owner, Access = m.Access ?? edge.Access },
					MutationKind.SetEdgeCapacity => edge with { Capacity = m.Capacity },
					_ => edge with { Cost = m.Cost },
				};
				if (!SameEdge(edge, updated)) { _edges[m.EdgeId] = updated; changedEdges.Add(m.EdgeId); }
				return Out(MutationStatus.Applied);
		}
	}

	private static bool SameNode(NodeInfo a, NodeInfo b) =>
		a.Enabled == b.Enabled && a.Owner == b.Owner && ReferenceEquals(a.Access, b.Access);

	private static bool SameEdge(EdgeInfo a, EdgeInfo b) =>
		a.Enabled == b.Enabled && a.Owner == b.Owner && ReferenceEquals(a.Access, b.Access) && a.Capacity == b.Capacity && a.Cost == b.Cost;
}
