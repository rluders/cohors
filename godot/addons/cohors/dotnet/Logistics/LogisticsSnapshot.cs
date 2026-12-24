namespace Cohors.Logistics;

using System;
using System.Collections.Generic;
using Cohors.Core;
using Cohors.Unlocks;

/// <summary>
/// An immutable view of the graph at one revision, and the home of every query. Queries are pure: they read
/// only this snapshot and the arguments, change nothing, and give the same answer for the same input. Nodes
/// and edges are ordered by ID, so results never depend on dictionary order. A snapshot a reader holds stays
/// valid (and unchanged) after later commits; compare <see cref="Revision"/> with
/// <see cref="LogisticsGraph.Revision"/> to know whether it is still current.
/// </summary>
public sealed class LogisticsSnapshot
{
	private readonly NodeInfo[] _nodes;
	private readonly EdgeInfo[] _edges;
	private readonly Dictionary<NodeId, int> _nodeIndex = new();
	private readonly Dictionary<EdgeId, int> _edgeIndex = new();
	private readonly int[][] _outEdges;

	internal LogisticsSnapshot(long revision, ulong tick, NodeInfo[] nodes, EdgeInfo[] edges)
	{
		Revision = revision;
		Tick = tick;
		_nodes = nodes;
		_edges = edges;
		var outs = new List<int>[nodes.Length];
		for (var i = 0; i < nodes.Length; i++) { _nodeIndex[nodes[i].Id] = i; outs[i] = new List<int>(); }
		for (var i = 0; i < edges.Length; i++)
		{
			_edgeIndex[edges[i].Id] = i;
			outs[_nodeIndex[edges[i].From]].Add(i); // edges are sorted by ID, so each list is too
		}
		_outEdges = new int[nodes.Length][];
		for (var i = 0; i < nodes.Length; i++) { _outEdges[i] = outs[i].ToArray(); }
	}

	public long Revision { get; }

	/// <summary>The tick of the commit that produced this snapshot.</summary>
	public ulong Tick { get; }

	public int NodeCount => _nodes.Length;

	public int EdgeCount => _edges.Length;

	/// <summary>Nodes ordered by ID.</summary>
	public IReadOnlyList<NodeInfo> Nodes => _nodes;

	/// <summary>Edges ordered by ID.</summary>
	public IReadOnlyList<EdgeInfo> Edges => _edges;

	public bool TryGetNode(NodeId id, out NodeInfo node)
	{
		if (_nodeIndex.TryGetValue(id, out var i)) { node = _nodes[i]; return true; }
		node = null!;
		return false;
	}

	public bool TryGetEdge(EdgeId id, out EdgeInfo edge)
	{
		if (_edgeIndex.TryGetValue(id, out var i)) { edge = _edges[i]; return true; }
		edge = null!;
		return false;
	}

	/// <summary>Live nodes whose host anchor is <paramref name="anchor"/>, by ID. The host's entity or control point to node mapping.</summary>
	public IReadOnlyList<NodeId> NodesForAnchor(EntityId anchor)
	{
		var found = new List<NodeId>();
		foreach (var n in _nodes) { if (n.Anchor == anchor) { found.Add(n.Id); } }
		return found;
	}

	private bool NodeUsable(int i, TeamId? requester) => _nodes[i].Enabled && _nodes[i].Access.Permits(_nodes[i].Owner, requester);

	private bool EdgeUsable(int e, TeamId? requester) => _edges[e].Enabled && _edges[e].Access.Permits(_edges[e].Owner, requester);

	/// <summary>One directed connectivity query.</summary>
	public ConnectivityResult Connectivity(in ConnectivityQuery query)
	{
		var batch = ConnectivityBatch(new[] { query });
		return batch[0];
	}

	/// <summary>
	/// Many connectivity queries in one call; the result list matches the input order. Queries that share a
	/// source and requester share one search.
	/// </summary>
	public IReadOnlyList<ConnectivityResult> ConnectivityBatch(IReadOnlyList<ConnectivityQuery> queries)
	{
		ArgumentNullException.ThrowIfNull(queries);
		var results = new ConnectivityResult[queries.Count];
		var searches = new Dictionary<(NodeId, TeamId?), (long[] Cost, int[] Hops)>();
		for (var q = 0; q < queries.Count; q++)
		{
			var query = queries[q];
			if (!_nodeIndex.TryGetValue(query.Source, out var s) || !_nodeIndex.TryGetValue(query.Target, out var t))
			{
				results[q] = new ConnectivityResult(ConnectivityStatus.UnknownNode, UnreachableReason.None, Revision, 0, 0);
				continue;
			}
			if (!NodeUsable(s, query.Requester))
			{
				results[q] = Blocked(UnreachableReason.SourceBlocked);
				continue;
			}
			if (!NodeUsable(t, query.Requester))
			{
				results[q] = Blocked(UnreachableReason.TargetBlocked);
				continue;
			}
			if (!searches.TryGetValue((query.Source, query.Requester), out var search))
			{
				search = Search(s, query.Requester);
				searches[(query.Source, query.Requester)] = search;
			}
			results[q] = search.Cost[t] < 0
				? Blocked(UnreachableReason.NoRoute)
				: new ConnectivityResult(ConnectivityStatus.Connected, UnreachableReason.None, Revision, search.Cost[t], search.Hops[t]);
		}
		return results;
	}

	private ConnectivityResult Blocked(UnreachableReason reason) =>
		new(ConnectivityStatus.Unreachable, reason, Revision, 0, 0);

	/// <summary>Lowest cost, then fewest hops, then lowest node ID from one source. -1 marks unreached.</summary>
	private (long[] Cost, int[] Hops) Search(int source, TeamId? requester)
	{
		var cost = new long[_nodes.Length];
		var hops = new int[_nodes.Length];
		Array.Fill(cost, -1);
		var queue = new PriorityQueue<int, (long, int, ulong)>();
		cost[source] = 0;
		queue.Enqueue(source, (0, 0, _nodes[source].Id.Value));
		var done = new bool[_nodes.Length];
		while (queue.Count > 0)
		{
			var n = queue.Dequeue();
			if (done[n]) { continue; }
			done[n] = true;
			foreach (var e in _outEdges[n])
			{
				if (!EdgeUsable(e, requester)) { continue; }
				var m = _nodeIndex[_edges[e].To];
				if (done[m] || !NodeUsable(m, requester)) { continue; }
				var c = cost[n] + _edges[e].Cost;
				var h = hops[n] + 1;
				if (cost[m] < 0 || c < cost[m] || (c == cost[m] && h < hops[m]))
				{
					cost[m] = c;
					hops[m] = h;
					queue.Enqueue(m, (c, h, _nodes[m].Id.Value));
				}
			}
		}
		return (cost, hops);
	}

	/// <summary>One capacity feasibility query.</summary>
	public FlowResult Flow(in FlowQuery query) => FlowBatch(new[] { query })[0];

	/// <summary>Many capacity queries in one call; the result list matches the input order.</summary>
	public IReadOnlyList<FlowResult> FlowBatch(IReadOnlyList<FlowQuery> queries)
	{
		ArgumentNullException.ThrowIfNull(queries);
		var results = new FlowResult[queries.Count];
		for (var q = 0; q < queries.Count; q++) { results[q] = RunFlow(queries[q]); }
		return results;
	}

	private FlowResult RunFlow(FlowQuery query)
	{
		FlowResult Fail(FlowStatus status, UnreachableReason reason = UnreachableReason.None) =>
			new(status, reason, Revision, query.Demand, 0, Array.Empty<EdgeId>());

		if (query.Demand <= 0) { return Fail(FlowStatus.InvalidDemand); }
		if (!_nodeIndex.TryGetValue(query.Source, out var s) || !_nodeIndex.TryGetValue(query.Target, out var t))
		{
			return Fail(FlowStatus.UnknownNode);
		}
		if (!NodeUsable(s, query.Requester)) { return Fail(FlowStatus.Unreachable, UnreachableReason.SourceBlocked); }
		if (!NodeUsable(t, query.Requester)) { return Fail(FlowStatus.Unreachable, UnreachableReason.TargetBlocked); }
		if (s == t)
		{
			return new FlowResult(FlowStatus.Feasible, UnreachableReason.None, Revision, query.Demand, query.Demand, Array.Empty<EdgeId>());
		}

		// Residual arcs: forward arc 2k, reverse arc 2k+1, k in usable-edge order (ascending edge ID).
		// An unlimited edge carries up to the demand, which is all the search can use.
		var head = new List<int>();
		var residual = new List<long>();
		var edgeOfArc = new List<int>();
		var adjacency = new List<int>[_nodes.Length];
		for (var e = 0; e < _edges.Length; e++)
		{
			if (!EdgeUsable(e, query.Requester)) { continue; }
			var from = _nodeIndex[_edges[e].From];
			var to = _nodeIndex[_edges[e].To];
			if (from == to || !NodeUsable(from, query.Requester) || !NodeUsable(to, query.Requester)) { continue; }
			var cap = Math.Min(_edges[e].Capacity ?? query.Demand, query.Demand);
			(adjacency[from] ??= new List<int>()).Add(head.Count);
			head.Add(to); residual.Add(cap); edgeOfArc.Add(e);
			(adjacency[to] ??= new List<int>()).Add(head.Count);
			head.Add(from); residual.Add(0); edgeOfArc.Add(e);
		}

		var flow = 0L;
		var prevArc = new int[_nodes.Length];
		var reachedAny = false;
		while (flow < query.Demand)
		{
			Array.Fill(prevArc, -1);
			var visited = new bool[_nodes.Length];
			var frontier = new Queue<int>();
			visited[s] = true;
			frontier.Enqueue(s);
			while (frontier.Count > 0 && !visited[t])
			{
				var n = frontier.Dequeue();
				if (adjacency[n] == null) { continue; }
				foreach (var arc in adjacency[n])
				{
					if (residual[arc] > 0 && !visited[head[arc]])
					{
						visited[head[arc]] = true;
						prevArc[head[arc]] = arc;
						frontier.Enqueue(head[arc]);
					}
				}
			}
			if (!visited[t]) { break; }
			reachedAny = true;
			var push = query.Demand - flow;
			for (var n = t; n != s; n = head[prevArc[n] ^ 1]) { push = Math.Min(push, residual[prevArc[n]]); }
			for (var n = t; n != s; n = head[prevArc[n] ^ 1]) { residual[prevArc[n]] -= push; residual[prevArc[n] ^ 1] += push; }
			flow += push;
		}

		if (flow >= query.Demand)
		{
			return new FlowResult(FlowStatus.Feasible, UnreachableReason.None, Revision, query.Demand, flow, Array.Empty<EdgeId>());
		}
		if (!reachedAny && !Reachable(s, t, adjacency, head, edgeOfArc))
		{
			return Fail(FlowStatus.Unreachable, UnreachableReason.NoRoute);
		}

		// Minimum cut: nodes still reachable in the residual graph against the rest; saturated edges across it.
		var side = new bool[_nodes.Length];
		var stack = new Stack<int>();
		side[s] = true;
		stack.Push(s);
		while (stack.Count > 0)
		{
			var n = stack.Pop();
			if (adjacency[n] == null) { continue; }
			foreach (var arc in adjacency[n])
			{
				if (residual[arc] > 0 && !side[head[arc]]) { side[head[arc]] = true; stack.Push(head[arc]); }
			}
		}
		var cut = new List<EdgeId>();
		for (var arc = 0; arc < head.Count; arc += 2)
		{
			if (side[head[arc ^ 1]] && !side[head[arc]]) { cut.Add(_edges[edgeOfArc[arc]].Id); }
		}
		return new FlowResult(FlowStatus.InsufficientCapacity, UnreachableReason.None, Revision, query.Demand, flow, cut);
	}

	/// <summary>Reachability over the arcs built for the flow search, ignoring capacity (zero-capacity edges still make a route).</summary>
	private bool Reachable(int s, int t, List<int>[] adjacency, List<int> head, List<int> edgeOfArc)
	{
		// Forward arcs only (even index), whatever their capacity.
		var seen = new bool[_nodes.Length];
		var stack = new Stack<int>();
		seen[s] = true;
		stack.Push(s);
		while (stack.Count > 0)
		{
			var n = stack.Pop();
			if (n == t) { return true; }
			if (adjacency[n] == null) { continue; }
			foreach (var arc in adjacency[n])
			{
				if ((arc & 1) == 0 && !seen[head[arc]]) { seen[head[arc]] = true; stack.Push(head[arc]); }
			}
		}
		return false;
	}
}
