namespace RTSFramework.Requirements;

using System;
using System.Collections.Generic;

/// <summary>Built-in generic predicate type ids. Their meaning lives in the context the host publishes, not in the framework.</summary>
public static class RequirementTypes
{
	/// <summary>Passes when the context has flag <c>Key</c>.</summary>
	public const string FlagSet = "flag_set";
	/// <summary>Passes when the context integer <c>Key</c> is at least <c>Value</c> (resource amount, building count, owner id...).</summary>
	public const string IntegerAtLeast = "integer_at_least";
	/// <summary>Passes when the context lists <c>Key</c> as unlocked.</summary>
	public const string Unlocked = "unlocked";
}

/// <summary>Predicate evaluators by type id. Duplicates are rejected; a built evaluator copies the table.</summary>
public sealed class RequirementRegistry
{
	private readonly Dictionary<string, IRequirementEvaluator> _evaluators = new(StringComparer.Ordinal);

	/// <summary>A registry holding the generic built-ins.</summary>
	public static RequirementRegistry CreateDefault()
	{
		var registry = new RequirementRegistry();
		registry.Register(new DelegateEvaluator(RequirementTypes.FlagSet, (p, c) =>
			c.HasFlag(p.Key) ? PredicateOutcome.Pass : PredicateOutcome.Fail("flag_not_set")));
		registry.Register(new DelegateEvaluator(RequirementTypes.IntegerAtLeast, (p, c) =>
			!c.TryGetValue(p.Key, out var value) ? PredicateOutcome.Missing("value_missing")
			: value >= p.Value ? PredicateOutcome.Pass : PredicateOutcome.Fail("value_below_threshold")));
		registry.Register(new DelegateEvaluator(RequirementTypes.Unlocked, (p, c) =>
			c.IsUnlocked(p.Key) ? PredicateOutcome.Pass : PredicateOutcome.Fail("not_unlocked")));
		return registry;
	}

	public int Count => _evaluators.Count;

	/// <summary>False (and nothing changes) when the id is empty, the evaluator null, or the id already taken.</summary>
	public bool Register(IRequirementEvaluator evaluator)
	{
		if (evaluator == null || string.IsNullOrEmpty(evaluator.TypeId))
		{
			return false;
		}
		return _evaluators.TryAdd(evaluator.TypeId, evaluator);
	}

	public bool Has(string typeId) => _evaluators.ContainsKey(typeId);

	internal Dictionary<string, IRequirementEvaluator> Snapshot() => new(_evaluators, StringComparer.Ordinal);

	private sealed class DelegateEvaluator : IRequirementEvaluator
	{
		private readonly Func<RequirementPredicate, RequirementContext, PredicateOutcome> _evaluate;

		public DelegateEvaluator(string typeId, Func<RequirementPredicate, RequirementContext, PredicateOutcome> evaluate)
		{
			TypeId = typeId;
			_evaluate = evaluate;
		}

		public string TypeId { get; }

		public PredicateOutcome Evaluate(RequirementPredicate predicate, RequirementContext context) => _evaluate(predicate, context);
	}
}
