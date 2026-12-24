namespace Cohors.Tests;

using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Logistics;
using Cohors.Unlocks;
using static GdUnit4.Assertions;

/// <summary>M11-05: revisioned graph mutations, directed connectivity, capacity feasibility, access and invalidation.</summary>
[TestSuite]
public class LogisticsGraphTest
{
	private static readonly TeamId Red = new(1);
	private static readonly TeamId Blue = new(2);
	private static readonly TeamId Green = new(3);

	private static NodeId N(LogisticsGraph g, TeamId? owner = null, AccessPolicy? access = null) =>
		g.AddNode(new NodeSpec(Owner: owner, Access: access));

	private static EdgeId E(LogisticsGraph g, NodeId a, NodeId b, long? cap = null, long cost = 1, TeamId? owner = null, AccessPolicy? access = null) =>
		g.AddEdge(new EdgeSpec(a, b, owner, access, true, cap, cost));

	[TestCase]
	public void MutationsAreInvisibleUntilCommitThenRevisioned()
	{
		var g = new LogisticsGraph();
		var a = N(g); var b = N(g); E(g, a, b);
		AssertThat(g.Revision).IsEqual(0L);
		AssertThat(g.Current.NodeCount).IsEqual(0);
		AssertThat(g.PendingCount).IsEqual(3);
		var held = g.Current;
		var report = g.Commit(5);
		AssertThat(report.Changed).IsTrue();
		AssertThat(report.Revision).IsEqual(1L);
		AssertThat(g.Current.NodeCount).IsEqual(2);
		AssertThat(g.Current.Tick).IsEqual(5UL);
		AssertThat(held.NodeCount).IsEqual(0); // the old snapshot never changes
		AssertThat(g.IsCurrent(held.Revision)).IsFalse();
		AssertThat(g.Commit(6).Changed).IsFalse(); // nothing staged: same revision
		AssertThat(g.Revision).IsEqual(1L);
	}

	[TestCase]
	public void NoOpMutationDoesNotAdvanceRevision()
	{
		var g = new LogisticsGraph();
		var a = N(g); var b = N(g); var e = E(g, a, b, 5, 2);
		g.Commit(1);
		g.SetNodeEnabled(a, true);
		g.SetEdgeCapacity(e, 5);
		g.SetEdgeCost(e, 2);
		var report = g.Commit(2);
		AssertThat(report.Changed).IsFalse();
		AssertThat(report.Outcomes.All(o => o.Ok)).IsTrue();
		AssertThat(g.Revision).IsEqual(1L);
	}

	[TestCase]
	public void StaleAndInvalidMutationsAreRejectedAndChangeNothing()
	{
		var g = new LogisticsGraph();
		var a = N(g); var b = N(g); var e = E(g, a, b);
		g.Commit(1);
		g.RemoveNode(b);
		g.Commit(2);
		AssertThat(g.Current.EdgeCount).IsEqual(0); // removing a node removes its edges
		g.SetNodeEnabled(b, false);
		g.RemoveEdge(e);
		g.AddEdge(new EdgeSpec(a, b)); // endpoint b is gone
		g.AddEdge(new EdgeSpec(a, a, Capacity: -1));
		g.AddEdge(new EdgeSpec(a, a, Cost: -1));
		var report = g.Commit(3);
		AssertThat(report.Changed).IsFalse();
		AssertThat(report.Outcomes[0].Status).IsEqual(MutationStatus.StaleId);
		AssertThat(report.Outcomes[1].Status).IsEqual(MutationStatus.StaleId);
		AssertThat(report.Outcomes[2].Status).IsEqual(MutationStatus.UnknownEndpoint);
		AssertThat(report.Outcomes[3].Status).IsEqual(MutationStatus.InvalidValue);
		AssertThat(report.Outcomes[4].Status).IsEqual(MutationStatus.InvalidValue);
		AssertThat(g.Revision).IsEqual(2L);
	}

	[TestCase]
	public void StaleIdsAreNeverReused()
	{
		var g = new LogisticsGraph();
		var a = N(g);
		g.Commit(1);
		g.RemoveNode(a);
		g.Commit(2);
		var again = N(g);
		g.Commit(3);
		AssertThat(again).IsNotEqual(a);
		var r = g.Current.Connectivity(new ConnectivityQuery(a, again));
		AssertThat(r.Status).IsEqual(ConnectivityStatus.UnknownNode);
		AssertThat(g.Current.Flow(new FlowQuery(again, a, 1)).Status).IsEqual(FlowStatus.UnknownNode);
	}

	[TestCase]
	public void ConnectivityFollowsEdgeDirection()
	{
		var g = new LogisticsGraph();
		var a = N(g); var b = N(g); var c = N(g);
		E(g, a, b); E(g, b, c);
		g.Commit(1);
		var s = g.Current;
		var fwd = s.Connectivity(new ConnectivityQuery(a, c));
		AssertThat(fwd.Connected).IsTrue();
		AssertThat(fwd.Cost).IsEqual(2L);
		AssertThat(fwd.Hops).IsEqual(2);
		var back = s.Connectivity(new ConnectivityQuery(c, a));
		AssertThat(back.Status).IsEqual(ConnectivityStatus.Unreachable);
		AssertThat(back.Reason).IsEqual(UnreachableReason.NoRoute);
	}

	[TestCase]
	public void CyclesTerminateAndSelfConnects()
	{
		var g = new LogisticsGraph();
		var a = N(g); var b = N(g); var c = N(g); var d = N(g);
		E(g, a, b); E(g, b, c); E(g, c, a); // a cycle; d is isolated
		g.Commit(1);
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(c, b)).Cost).IsEqual(2L);
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(a, a)).Cost).IsEqual(0L);
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(a, d)).Reason).IsEqual(UnreachableReason.NoRoute);
		AssertThat(g.Current.Flow(new FlowQuery(a, c, 1)).Feasible).IsTrue();
	}

	[TestCase]
	public void ParallelEdgesPickCheapestRouteAndSumCapacity()
	{
		var g = new LogisticsGraph();
		var a = N(g); var b = N(g);
		var slow = E(g, a, b, 3, 9);
		var fast = E(g, a, b, 4, 2);
		g.Commit(1);
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(a, b)).Cost).IsEqual(2L);
		AssertThat(g.Current.Flow(new FlowQuery(a, b, 7)).Feasible).IsTrue();
		var over = g.Current.Flow(new FlowQuery(a, b, 8));
		AssertThat(over.Status).IsEqual(FlowStatus.InsufficientCapacity);
		AssertThat(over.MaxFlow).IsEqual(7L);
		AssertThat(over.Bottleneck.SequenceEqual(new[] { slow, fast })).IsTrue();
		g.SetEdgeEnabled(fast, false);
		g.Commit(2);
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(a, b)).Cost).IsEqual(9L);
		AssertThat(g.Current.Flow(new FlowQuery(a, b, 4)).Status).IsEqual(FlowStatus.InsufficientCapacity);
	}

	[TestCase]
	public void TieBreaksAreDeterministic()
	{
		var g = new LogisticsGraph();
		var a = N(g); var b = N(g); var c = N(g); var d = N(g);
		E(g, a, b, cost: 1); E(g, b, d, cost: 1);
		E(g, a, c, cost: 1); E(g, c, d, cost: 1);
		E(g, a, d, cost: 2); // same cost, fewer hops wins
		g.Commit(1);
		var r = g.Current.Connectivity(new ConnectivityQuery(a, d));
		AssertThat(r.Cost).IsEqual(2L);
		AssertThat(r.Hops).IsEqual(1);
	}

	[TestCase]
	public void DisabledNodesAndEdgesBlockWithDistinctReasons()
	{
		var g = new LogisticsGraph();
		var a = N(g); var b = N(g); var c = N(g);
		E(g, a, b); var bc = E(g, b, c);
		g.Commit(1);
		g.SetEdgeEnabled(bc, false);
		g.Commit(2);
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(a, c)).Reason).IsEqual(UnreachableReason.NoRoute);
		g.SetEdgeEnabled(bc, true);
		g.SetNodeEnabled(b, false); // a transit node
		g.Commit(3);
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(a, c)).Reason).IsEqual(UnreachableReason.NoRoute);
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(a, b)).Reason).IsEqual(UnreachableReason.TargetBlocked);
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(b, c)).Reason).IsEqual(UnreachableReason.SourceBlocked);
		AssertThat(g.Current.Flow(new FlowQuery(a, c, 1)).Status).IsEqual(FlowStatus.Unreachable);
	}

	[TestCase]
	public void OwnershipAndAccessDecideWhoCanRoute()
	{
		var g = new LogisticsGraph();
		var a = N(g); var b = N(g, Red, AccessPolicy.OwnerOnly); var c = N(g);
		E(g, a, b); E(g, b, c);
		g.Commit(1);
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(a, c, Red)).Connected).IsTrue();
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(a, c, Blue)).Connected).IsFalse();
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(a, c)).Connected).IsFalse(); // neutral requester

		g.SetNodeOwner(b, Red, AccessPolicy.AllowList(new[] { Blue }));
		g.Commit(2);
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(a, c, Blue)).Connected).IsTrue();
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(a, c, Green)).Connected).IsFalse();

		g.SetNodeOwner(b, Green); // ownership change keeps the access policy: allow list is owner plus Blue
		g.Commit(3);
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(a, c, Red)).Connected).IsFalse();
		AssertThat(g.Current.Connectivity(new ConnectivityQuery(a, c, Green)).Connected).IsTrue();
	}

	[TestCase]
	public void EdgeAccessAppliesToFlowToo()
	{
		var g = new LogisticsGraph();
		var a = N(g); var b = N(g);
		E(g, a, b, 5, owner: Red, access: AccessPolicy.OwnerOnly);
		var open = E(g, a, b, 2);
		g.Commit(1);
		AssertThat(g.Current.Flow(new FlowQuery(a, b, 7, Red)).Feasible).IsTrue();
		var blue = g.Current.Flow(new FlowQuery(a, b, 7, Blue));
		AssertThat(blue.Status).IsEqual(FlowStatus.InsufficientCapacity);
		AssertThat(blue.MaxFlow).IsEqual(2L);
		AssertThat(blue.Bottleneck.SequenceEqual(new[] { open })).IsTrue();
	}

	[TestCase]
	public void CapacityBottleneckIsReportedDistinctFromDisconnection()
	{
		var g = new LogisticsGraph();
		var a = N(g); var b = N(g); var c = N(g); var d = N(g); var island = N(g);
		E(g, a, b, 10);
		var narrow = E(g, b, c, 3);
		E(g, c, d, 10);
		g.Commit(1);
		var ok = g.Current.Flow(new FlowQuery(a, d, 3));
		AssertThat(ok.Status).IsEqual(FlowStatus.Feasible);
		var short1 = g.Current.Flow(new FlowQuery(a, d, 5));
		AssertThat(short1.Status).IsEqual(FlowStatus.InsufficientCapacity);
		AssertThat(short1.MaxFlow).IsEqual(3L);
		AssertThat(short1.Bottleneck.SequenceEqual(new[] { narrow })).IsTrue();
		var cut = g.Current.Flow(new FlowQuery(a, island, 1));
		AssertThat(cut.Status).IsEqual(FlowStatus.Unreachable);
		AssertThat(cut.Reason).IsEqual(UnreachableReason.NoRoute);
		AssertThat(g.Current.Flow(new FlowQuery(a, d, 0)).Status).IsEqual(FlowStatus.InvalidDemand);
	}

	[TestCase]
	public void FlowUsesMultipleRoutesAndZeroCapacityIsInsufficientNotUnreachable()
	{
		var g = new LogisticsGraph();
		var s = N(g); var x = N(g); var y = N(g); var t = N(g);
		E(g, s, x, 4); E(g, x, t, 4); E(g, s, y, 3); E(g, y, t, 3);
		var cross = E(g, x, y, 100);
		g.Commit(1);
		AssertThat(g.Current.Flow(new FlowQuery(s, t, 7)).Feasible).IsTrue();
		AssertThat(g.Current.Flow(new FlowQuery(s, t, 8)).MaxFlow).IsEqual(7L);
		g.SetEdgeCapacity(cross, 0);
		var z = N(g); var zEdge = E(g, t, z, 0);
		g.Commit(2);
		var zero = g.Current.Flow(new FlowQuery(t, z, 1));
		AssertThat(zero.Status).IsEqual(FlowStatus.InsufficientCapacity);
		AssertThat(zero.Bottleneck.SequenceEqual(new[] { zEdge })).IsTrue();
	}

	[TestCase]
	public void BatchesMatchSingleQueriesInInputOrder()
	{
		var g = new LogisticsGraph();
		var nodes = Enumerable.Range(0, 6).Select(_ => N(g)).ToArray();
		for (var i = 0; i < 5; i++) { E(g, nodes[i], nodes[i + 1], 2, i + 1); }
		g.Commit(1);
		var queries = new List<ConnectivityQuery>
		{
			new(nodes[0], nodes[5]), new(nodes[5], nodes[0]), new(nodes[0], nodes[2]), new(nodes[1], nodes[4]), new(new NodeId(999), nodes[0]),
		};
		var batch = g.Current.ConnectivityBatch(queries);
		AssertThat(batch.Count).IsEqual(queries.Count);
		for (var i = 0; i < queries.Count; i++) { AssertThat(batch[i]).IsEqual(g.Current.Connectivity(queries[i])); }
		AssertThat(batch[0].Cost).IsEqual(15L);
		AssertThat(batch[4].Status).IsEqual(ConnectivityStatus.UnknownNode);
		var flows = new List<FlowQuery> { new(nodes[0], nodes[5], 2), new(nodes[0], nodes[5], 3) };
		var fb = g.Current.FlowBatch(flows);
		AssertThat(fb[0].Feasible).IsTrue();
		AssertThat(fb[1].Status).IsEqual(FlowStatus.InsufficientCapacity);
	}

	[TestCase]
	public void QueriesAreDeterministicAcrossIdenticalGraphs()
	{
		LogisticsSnapshot Build()
		{
			var g = new LogisticsGraph();
			var ns = Enumerable.Range(0, 20).Select(_ => N(g)).ToArray();
			for (var i = 0; i < 20; i++) { E(g, ns[i], ns[(i * 7 + 3) % 20], 1 + i % 4, 1 + i % 3); E(g, ns[i], ns[(i + 1) % 20], 2, 2); }
			g.Commit(1);
			return g.Current;
		}
		var a = Build(); var b = Build();
		for (ulong i = 1; i <= 20; i++)
		{
			var q = new FlowQuery(new NodeId(1), new NodeId(i), 5);
			var ra = a.Flow(q); var rb = b.Flow(q);
			AssertThat(ra.Status).IsEqual(rb.Status);
			AssertThat(ra.MaxFlow).IsEqual(rb.MaxFlow);
			AssertThat(ra.Bottleneck.SequenceEqual(rb.Bottleneck)).IsTrue();
			AssertThat(a.Connectivity(new ConnectivityQuery(q.Source, q.Target))).IsEqual(b.Connectivity(new ConnectivityQuery(q.Source, q.Target)));
		}
	}

	[TestCase]
	public void RevisionInvalidatesCachedQueriesOnOwnershipAccessAndTopology()
	{
		var g = new LogisticsGraph();
		var a = N(g); var b = N(g, Red, AccessPolicy.OwnerOnly); var c = N(g);
		E(g, a, b); E(g, b, c);
		g.Commit(1);
		var cache = new LogisticsQueryCache(g);
		var q = new ConnectivityQuery(a, c, Blue);
		var first = cache.Connectivity(q);
		AssertThat(first.Connected).IsFalse();
		cache.Connectivity(q);
		AssertThat(cache.Hits).IsEqual(1);
		g.SetNodeOwner(b, Blue);
		AssertThat(cache.Connectivity(q).Connected).IsFalse(); // staged only: not yet visible
		g.Commit(2);
		var second = cache.Connectivity(q);
		AssertThat(second.Connected).IsTrue();
		AssertThat(second.Revision).IsEqual(2L);
		AssertThat(g.IsCurrent(first.Revision)).IsFalse();
		g.SetNodeOwner(b, Blue, AccessPolicy.Public);
		AssertThat(g.Commit(3).Changed).IsTrue(); // access change alone bumps the revision
		AssertThat(cache.Connectivity(q).Revision).IsEqual(3L);
		var f = cache.Flow(new FlowQuery(a, c, 1, Blue));
		g.SetNodeEnabled(c, false);
		g.Commit(4);
		AssertThat(cache.Flow(new FlowQuery(a, c, 1, Blue)).Status).IsNotEqual(f.Status);
	}

	[TestCase]
	public void AnchorsMapHostEntitiesToNodes()
	{
		var g = new LogisticsGraph();
		var depot = new EntityId(10, 1);
		var n1 = g.AddNode(new NodeSpec(Anchor: depot));
		g.AddNode(new NodeSpec(Anchor: new EntityId(11, 1)));
		var n3 = g.AddNode(new NodeSpec(Anchor: depot));
		g.Commit(1);
		AssertThat(g.Current.NodesForAnchor(depot).SequenceEqual(new[] { n1, n3 })).IsTrue();
		AssertThat(g.Current.TryGetNode(n1, out var info)).IsTrue();
		AssertThat(info.Anchor).IsEqual(depot);
	}
}
