namespace RTSFramework.Tests;

using System;
using System.Collections.Generic;
using GdUnit4;
using RTSFramework.Core;
using RTSFramework.Economy;
using RTSFramework.Production;
using RTSFramework.Requirements;
using static GdUnit4.Assertions;

/// <summary>M8-05: composable, pure requirement evaluation.</summary>
[TestSuite]
public class RequirementEvaluatorTest
{
	private static RequirementPredicate Flag(string key) => new(RequirementTypes.FlagSet, key);
	private static RequirementPredicate AtLeast(string key, long value) => new(RequirementTypes.IntegerAtLeast, key, value);
	private static RequirementPredicate Unlocked(string id) => new(RequirementTypes.Unlocked, id);

	private static RequirementContext Ctx(long revision = 1, string[]? flags = null, string[]? unlocked = null, params (string, long)[] values)
	{
		var map = new Dictionary<string, long>();
		foreach (var (k, v) in values) { map[k] = v; }
		return new RequirementContext(revision, flags, map, unlocked);
	}

	private static string Codes(RequirementResult result)
	{
		var parts = new List<string>();
		foreach (var f in result.Failures) { parts.Add(f.Path + ":" + f.Code); }
		return string.Join(",", parts);
	}

	[TestCase]
	public void AllAnyNotCompose()
	{
		var evaluator = new RequirementEvaluator();
		var tree = new RequirementAll(new RequirementNode[]
		{
			Flag("a"),
			new RequirementAny(new RequirementNode[] { Flag("x"), Unlocked("tier2") }),
			new RequirementNot(Flag("banned")),
		});
		AssertThat(evaluator.Evaluate(tree, Ctx(flags: new[] { "a" }, unlocked: new[] { "tier2" })).Passed).IsTrue();
		var failed = evaluator.Evaluate(tree, Ctx(flags: new[] { "a", "banned" }, unlocked: new[] { "tier2" }));
		AssertThat(failed.Status).IsEqual(RequirementStatus.Failed);
		AssertThat(Codes(failed)).IsEqual("/2:not_satisfied");
		var none = evaluator.Evaluate(tree, Ctx(flags: new[] { "a" }));
		AssertThat(Codes(none)).IsEqual("/1/0:flag_not_set,/1/1:not_unlocked");
	}

	[TestCase]
	public void EmptyGroupsFollowContract()
	{
		var evaluator = new RequirementEvaluator();
		AssertThat(evaluator.Evaluate(new RequirementAll(new RequirementNode[0]), Ctx()).Passed).IsTrue();
		var any = evaluator.Evaluate(new RequirementAny(new RequirementNode[0]), Ctx());
		AssertThat(any.Status).IsEqual(RequirementStatus.Failed);
		AssertThat(Codes(any)).IsEqual(":any_empty");
	}

	[TestCase]
	public void NestedNotInvertsOnlyFailure()
	{
		var evaluator = new RequirementEvaluator();
		var doubleNot = new RequirementNot(new RequirementNot(Flag("a")));
		AssertThat(evaluator.Evaluate(doubleNot, Ctx(flags: new[] { "a" })).Passed).IsTrue();
		AssertThat(evaluator.Evaluate(doubleNot, Ctx()).Passed).IsFalse();
		// A missing value is not "false": Not must not turn it into a pass.
		var notMissing = evaluator.Evaluate(new RequirementNot(AtLeast("gold", 5)), Ctx());
		AssertThat(notMissing.Status).IsEqual(RequirementStatus.MissingContext);
		var notUnknown = evaluator.Evaluate(new RequirementNot(new RequirementPredicate("nope")), Ctx());
		AssertThat(notUnknown.Status).IsEqual(RequirementStatus.UnsupportedPredicate);
	}

	[TestCase]
	public void IntegerThresholdDistinguishesBelowFromMissing()
	{
		var evaluator = new RequirementEvaluator();
		AssertThat(evaluator.Evaluate(AtLeast("gold", 5), Ctx(values: ("gold", 5))).Passed).IsTrue();
		var below = evaluator.Evaluate(AtLeast("gold", 5), Ctx(values: ("gold", 4)));
		AssertThat(below.Status).IsEqual(RequirementStatus.Failed);
		AssertThat(Codes(below)).IsEqual(":value_below_threshold");
		AssertThat(below.Failures[0].Key).IsEqual("gold");
		AssertThat(evaluator.Evaluate(AtLeast("gold", 5), Ctx()).Status).IsEqual(RequirementStatus.MissingContext);
	}

	[TestCase]
	public void MissingContextAndDefinitionAreExplicit()
	{
		var evaluator = new RequirementEvaluator();
		AssertThat(evaluator.Evaluate(Flag("a"), null).Status).IsEqual(RequirementStatus.MissingContext);
		AssertThat(evaluator.Evaluate(null, Ctx()).Status).IsEqual(RequirementStatus.InvalidDefinition);
		AssertThat(evaluator.Evaluate(new RequirementPredicate(""), Ctx()).Status).IsEqual(RequirementStatus.InvalidDefinition);
		AssertThat(evaluator.Evaluate(new RequirementNot(null), Ctx()).Status).IsEqual(RequirementStatus.InvalidDefinition);
		AssertThat(evaluator.Evaluate(new RequirementPredicate("nope"), Ctx()).Status).IsEqual(RequirementStatus.UnsupportedPredicate);
	}

	[TestCase]
	public void DepthAndNodeLimitsFailSafely()
	{
		var evaluator = new RequirementEvaluator();
		RequirementNode deep = Flag("a");
		for (var i = 0; i < RequirementEvaluator.MaxDepth + 5; i++) { deep = new RequirementNot(deep); }
		var result = evaluator.Evaluate(deep, Ctx(flags: new[] { "a" }));
		AssertThat(result.Status).IsEqual(RequirementStatus.InvalidDefinition);
		AssertThat(result.Failures[0].Code).IsEqual("max_depth_exceeded");

		var wide = new List<RequirementNode>();
		for (var i = 0; i < RequirementEvaluator.MaxNodes + 1; i++) { wide.Add(Flag("a")); }
		AssertThat(evaluator.Evaluate(new RequirementAll(wide), Ctx()).Failures[0].Code).IsEqual("max_nodes_exceeded");
	}

	private sealed class OwnerIs : IRequirementEvaluator
	{
		public int Calls;
		public string TypeId => "owner_is";
		public PredicateOutcome Evaluate(RequirementPredicate predicate, RequirementContext context)
		{
			Calls++;
			return context.TryGetValue("owner", out var owner)
				? owner == predicate.Value ? PredicateOutcome.Pass : PredicateOutcome.Fail("wrong_owner")
				: PredicateOutcome.Missing("owner_unknown");
		}
	}

	[TestCase]
	public void CustomPredicatesRegisterAndDuplicatesAreRejected()
	{
		var registry = RequirementRegistry.CreateDefault();
		var custom = new OwnerIs();
		AssertThat(registry.Register(custom)).IsTrue();
		AssertThat(registry.Register(new OwnerIs())).IsFalse();
		AssertThat(registry.Register(new OwnerIs())).IsFalse();
		var evaluator = new RequirementEvaluator(registry);
		var node = new RequirementPredicate("owner_is", "", 2);
		AssertThat(evaluator.Evaluate(node, Ctx(values: ("owner", 2))).Passed).IsTrue();
		AssertThat(Codes(evaluator.Evaluate(node, Ctx(values: ("owner", 1))))).IsEqual(":wrong_owner");
		AssertThat(evaluator.Evaluate(node, Ctx()).Status).IsEqual(RequirementStatus.MissingContext);
		// A registration after construction does not change the built evaluator.
		var late = new RequirementPredicate("late");
		registry.Register(new LateEvaluator());
		AssertThat(evaluator.Evaluate(late, Ctx()).Status).IsEqual(RequirementStatus.UnsupportedPredicate);
	}

	private sealed class Thrower : IRequirementEvaluator
	{
		public string TypeId => "thrower";
		public PredicateOutcome Evaluate(RequirementPredicate predicate, RequirementContext context) => throw new InvalidOperationException("boom");
	}

	[TestCase]
	public void ThrowingPredicateBecomesAReportedFailure()
	{
		var registry = RequirementRegistry.CreateDefault();
		registry.Register(new Thrower());
		var evaluator = new RequirementEvaluator(registry);
		var tree = new RequirementAll(new RequirementNode[] { Flag("a"), new RequirementPredicate("thrower") });
		var result = evaluator.Evaluate(tree, Ctx(flags: new[] { "a" }));
		AssertThat(result.Status).IsEqual(RequirementStatus.InvalidDefinition);
		AssertThat(Codes(result)).IsEqual("/1:predicate_threw:InvalidOperationException");
		// Not does not invert it into a pass.
		AssertThat(evaluator.Evaluate(new RequirementNot(new RequirementPredicate("thrower")), Ctx()).Passed).IsFalse();
	}

	private sealed class LateEvaluator : IRequirementEvaluator
	{
		public string TypeId => "late";
		public PredicateOutcome Evaluate(RequirementPredicate predicate, RequirementContext context) => PredicateOutcome.Pass;
	}

	[TestCase]
	public void ShortCircuitSkipsLaterChildrenUnlessDiagnostic()
	{
		var registry = RequirementRegistry.CreateDefault();
		var counter = new OwnerIs();
		registry.Register(counter);
		var evaluator = new RequirementEvaluator(registry);
		var tree = new RequirementAll(new RequirementNode[] { Flag("missing"), new RequirementPredicate("owner_is", "", 1) });
		var quick = evaluator.Evaluate(tree, Ctx(values: ("owner", 1)));
		AssertThat(counter.Calls).IsEqual(0);
		AssertThat(quick.Failures.Count).IsEqual(1);
		var full = evaluator.Evaluate(tree, Ctx(values: ("owner", 2)), diagnostic: true);
		AssertThat(counter.Calls).IsEqual(1);
		AssertThat(Codes(full)).IsEqual("/0:flag_not_set,/1:wrong_owner");
	}

	[TestCase]
	public void EvaluationIsDeterministicAndBatchKeepsOrder()
	{
		var evaluator = new RequirementEvaluator();
		var tree = new RequirementAll(new RequirementNode[] { Flag("a"), AtLeast("gold", 10), Unlocked("t") });
		var context = Ctx(revision: 42, values: ("gold", 3));
		var first = evaluator.Evaluate(tree, context, diagnostic: true);
		var second = evaluator.Evaluate(tree, context, diagnostic: true);
		AssertThat(second.Revision).IsEqual(42L);
		AssertThat(Codes(second)).IsEqual(Codes(first));
		AssertThat(Codes(first)).IsEqual("/0:flag_not_set,/1:value_below_threshold,/2:not_unlocked");

		var batch = evaluator.EvaluateAll(new RequirementNode?[] { Flag("a"), null, AtLeast("gold", 1) }, context);
		AssertThat(batch[0].Status).IsEqual(RequirementStatus.Failed);
		AssertThat(batch[1].Status).IsEqual(RequirementStatus.InvalidDefinition);
		AssertThat(batch[2].Passed).IsTrue();
	}

	[TestCase]
	public void ContextIsACopyOfWhatTheHostPassed()
	{
		var flags = new List<string> { "a" };
		var context = new RequirementContext(1, flags);
		flags.Clear();
		AssertThat(new RequirementEvaluator().Evaluate(Flag("a"), context).Passed).IsTrue();
	}

	[TestCase]
	public void GateGuardsProductionWithoutSpendingOrMutating()
	{
		// A game wires the gate in front of its queue; the queue and the stock stay untouched by the check.
		var catalog = new RequirementCatalog();
		AssertThat(catalog.Define("barracks_unit", new RequirementAll(new RequirementNode[] { Unlocked("barracks"), AtLeast("wood", 50) }))).IsTrue();
		AssertThat(catalog.Define("", Flag("a"))).IsFalse();
		IRequirementGate gate = catalog;
		var stock = new ResourceStock(ResourceStock.Unlimited);
		stock.Deposit("wood", 60);
		var queue = new ProductionQueue(new EntityId(7, 1));
		var context = Ctx(unlocked: new[] { "barracks" }, values: ("wood", stock.Amount("wood")));

		AssertThat(gate.Check("barracks_unit", context).Passed).IsTrue();
		AssertThat(gate.Check("barracks_unit", context).Passed).IsTrue();
		AssertThat(stock.Amount("wood")).IsEqual(60);
		AssertThat(queue.Count).IsEqual(0);

		var denied = gate.Check("barracks_unit", Ctx(values: ("wood", 10)));
		AssertThat(denied.Status).IsEqual(RequirementStatus.Failed);
		AssertThat(gate.Check("unknown", context).Failures[0].Code).IsEqual("requirement_unknown");
		AssertThat(gate.Check("barracks_unit", null).Status).IsEqual(RequirementStatus.MissingContext);
	}
}
