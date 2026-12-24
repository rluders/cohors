namespace Cohors.Logistics;

using System.Collections.Generic;

/// <summary>
/// Optional memo for repeated queries against one <see cref="LogisticsGraph"/>. Entries are tied to a
/// revision: the first query after a commit that changed anything (topology, enabled state, ownership,
/// access, capacity or cost) drops every entry, so a cached answer is never served for a graph it did not
/// describe. Invalidation is by whole revision, not per affected query, which keeps it correct without
/// tracking what each route touched. The graph itself keeps no cache.
/// </summary>
public sealed class LogisticsQueryCache
{
	private readonly LogisticsGraph _graph;
	private readonly Dictionary<ConnectivityQuery, ConnectivityResult> _connectivity = new();
	private readonly Dictionary<FlowQuery, FlowResult> _flow = new();
	private long _revision;

	public LogisticsQueryCache(LogisticsGraph graph)
	{
		_graph = graph ?? throw new System.ArgumentNullException(nameof(graph));
		_revision = graph.Revision;
	}

	public int Hits { get; private set; }

	public int Misses { get; private set; }

	public int Count => _connectivity.Count + _flow.Count;

	private void Sync()
	{
		if (_revision == _graph.Revision) { return; }
		_connectivity.Clear();
		_flow.Clear();
		_revision = _graph.Revision;
	}

	public ConnectivityResult Connectivity(in ConnectivityQuery query)
	{
		Sync();
		if (_connectivity.TryGetValue(query, out var hit)) { Hits++; return hit; }
		Misses++;
		return _connectivity[query] = _graph.Current.Connectivity(query);
	}

	public FlowResult Flow(in FlowQuery query)
	{
		Sync();
		if (_flow.TryGetValue(query, out var hit)) { Hits++; return hit; }
		Misses++;
		return _flow[query] = _graph.Current.Flow(query);
	}
}
