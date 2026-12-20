namespace RTSFramework.Requirements;

using System;
using System.Collections.Generic;

/// <summary>
/// Evaluates requirement trees (M8-05). Pure: it reads a <see cref="RequirementContext"/> and writes nothing
/// else, so the same definition, registry and context always give the same result and the same ordered
/// reasons. The registry is copied at construction, so later registrations never change a running evaluator.
///
/// All and Any visit children in order and short-circuit unless <c>diagnostic</c> is set, in which case every
/// child is evaluated against the same context so the result lists all reasons. Paths look like
/// <c>/0/2</c> (child indexes from the root).
/// </summary>
public sealed class RequirementEvaluator
{
	public const int MaxDepth = 32;
	public const int MaxNodes = 1024;

	private readonly Dictionary<string, IRequirementEvaluator> _evaluators;

	public RequirementEvaluator(RequirementRegistry? registry = null)
	{
		_evaluators = (registry ?? RequirementRegistry.CreateDefault()).Snapshot();
	}

	public RequirementResult Evaluate(RequirementNode? definition, RequirementContext? context, bool diagnostic = false)
	{
		var revision = context?.Revision ?? 0;
		if (context == null)
		{
			return Fail(RequirementStatus.MissingContext, "", "context_missing", revision);
		}
		if (definition == null)
		{
			return Fail(RequirementStatus.InvalidDefinition, "", "definition_missing", revision);
		}
		var problem = Validate(definition);
		if (problem != null)
		{
			return new RequirementResult(RequirementStatus.InvalidDefinition, new[] { problem.Value }, revision);
		}
		var failures = new List<RequirementFailure>();
		var status = Visit(definition, "", context, diagnostic, failures);
		return status == RequirementStatus.Passed
			? RequirementResult.Pass(revision)
			: new RequirementResult(status, failures.ToArray(), revision);
	}

	/// <summary>Evaluates each definition against the one pinned context; results keep input order.</summary>
	public RequirementResult[] EvaluateAll(IReadOnlyList<RequirementNode?> definitions, RequirementContext? context, bool diagnostic = false)
	{
		var results = new RequirementResult[definitions.Count];
		for (var i = 0; i < results.Length; i++)
		{
			results[i] = Evaluate(definitions[i], context, diagnostic);
		}
		return results;
	}

	/// <summary>Null when the tree is well formed and within the depth and node limits.</summary>
	private static RequirementFailure? Validate(RequirementNode root)
	{
		var nodes = 0;
		return Check(root, "", 1, ref nodes);
	}

	private static RequirementFailure? Check(RequirementNode? node, string path, int depth, ref int nodes)
	{
		if (node == null)
		{
			return Invalid(path, "node_null");
		}
		if (depth > MaxDepth)
		{
			return Invalid(path, "max_depth_exceeded");
		}
		if (++nodes > MaxNodes)
		{
			return Invalid(path, "max_nodes_exceeded");
		}
		switch (node)
		{
			case RequirementNot not:
				return Check(not.Child, path + "/0", depth + 1, ref nodes);
			case RequirementAll all:
				return CheckChildren(all.Children, path, depth, ref nodes);
			case RequirementAny any:
				return CheckChildren(any.Children, path, depth, ref nodes);
			case RequirementPredicate predicate:
				return string.IsNullOrEmpty(predicate.TypeId) || predicate.Key == null ? Invalid(path, "predicate_malformed") : null;
			default:
				return Invalid(path, "node_unknown");
		}
	}

	private static RequirementFailure? CheckChildren(IReadOnlyList<RequirementNode> children, string path, int depth, ref int nodes)
	{
		for (var i = 0; i < children.Count; i++)
		{
			var problem = Check(children[i], path + "/" + i, depth + 1, ref nodes);
			if (problem != null)
			{
				return problem;
			}
		}
		return null;
	}

	private static RequirementFailure Invalid(string path, string code) => new(path, code, RequirementStatus.InvalidDefinition);

	private static RequirementResult Fail(RequirementStatus status, string path, string code, long revision) =>
		new(status, new[] { new RequirementFailure(path, code, status) }, revision);

	/// <summary>Worst status wins when several children disagree: invalid, then unsupported, then missing, then failed.</summary>
	private static RequirementStatus Worse(RequirementStatus a, RequirementStatus b) =>
		Rank(b) > Rank(a) ? b : a;

	private static int Rank(RequirementStatus status) => status switch
	{
		RequirementStatus.Passed => 0,
		RequirementStatus.Failed => 1,
		RequirementStatus.MissingContext => 2,
		RequirementStatus.UnsupportedPredicate => 3,
		_ => 4,
	};

	private RequirementStatus Visit(RequirementNode node, string path, RequirementContext context, bool diagnostic, List<RequirementFailure> failures)
	{
		switch (node)
		{
			case RequirementAll all:
				return VisitAll(all.Children, path, context, diagnostic, failures);
			case RequirementAny any:
				return VisitAny(any.Children, path, context, diagnostic, failures);
			case RequirementNot not:
				return VisitNot(not, path, context, diagnostic, failures);
			case RequirementPredicate predicate:
				return VisitPredicate(predicate, path, context, failures);
			default:
				failures.Add(Invalid(path, "node_unknown"));
				return RequirementStatus.InvalidDefinition;
		}
	}

	private RequirementStatus VisitAll(IReadOnlyList<RequirementNode> children, string path, RequirementContext context, bool diagnostic, List<RequirementFailure> failures)
	{
		var status = RequirementStatus.Passed;
		for (var i = 0; i < children.Count; i++)
		{
			status = Worse(status, Visit(children[i], path + "/" + i, context, diagnostic, failures));
			if (status != RequirementStatus.Passed && !diagnostic)
			{
				break;
			}
		}
		return status;
	}

	private RequirementStatus VisitAny(IReadOnlyList<RequirementNode> children, string path, RequirementContext context, bool diagnostic, List<RequirementFailure> failures)
	{
		if (children.Count == 0)
		{
			failures.Add(new RequirementFailure(path, "any_empty", RequirementStatus.Failed));
			return RequirementStatus.Failed;
		}
		var mark = failures.Count;
		var worst = RequirementStatus.Failed;
		for (var i = 0; i < children.Count; i++)
		{
			var status = Visit(children[i], path + "/" + i, context, diagnostic, failures);
			if (status == RequirementStatus.Passed)
			{
				failures.RemoveRange(mark, failures.Count - mark);
				return RequirementStatus.Passed;
			}
			worst = Worse(worst, status);
		}
		return worst;
	}

	private RequirementStatus VisitNot(RequirementNot not, string path, RequirementContext context, bool diagnostic, List<RequirementFailure> failures)
	{
		var inner = new List<RequirementFailure>();
		var status = Visit(not.Child!, path + "/0", context, diagnostic, inner);
		switch (status)
		{
			case RequirementStatus.Failed:
				return RequirementStatus.Passed;
			case RequirementStatus.Passed:
				failures.Add(new RequirementFailure(path, "not_satisfied", RequirementStatus.Failed));
				return RequirementStatus.Failed;
			default:
				failures.AddRange(inner);
				return status;
		}
	}

	private RequirementStatus VisitPredicate(RequirementPredicate predicate, string path, RequirementContext context, List<RequirementFailure> failures)
	{
		if (!_evaluators.TryGetValue(predicate.TypeId, out var evaluator))
		{
			failures.Add(new RequirementFailure(path, "predicate_unsupported", RequirementStatus.UnsupportedPredicate, predicate.TypeId));
			return RequirementStatus.UnsupportedPredicate;
		}
		PredicateOutcome outcome;
		try
		{
			outcome = evaluator.Evaluate(predicate, context);
		}
		catch (Exception e)
		{
			// A throwing game predicate is a reported failure, not a crash of the production gate; the code is the exception type.
			failures.Add(new RequirementFailure(path, "predicate_threw:" + e.GetType().Name, RequirementStatus.InvalidDefinition, predicate.Key));
			return RequirementStatus.InvalidDefinition;
		}
		if (outcome.Status != RequirementStatus.Passed)
		{
			failures.Add(new RequirementFailure(path, outcome.Code, outcome.Status, predicate.Key));
		}
		return outcome.Status;
	}
}

/// <summary>Named definitions behind <see cref="IRequirementGate"/>: production, placement and abilities ask by id.</summary>
public sealed class RequirementCatalog : IRequirementGate
{
	private readonly Dictionary<string, RequirementNode> _definitions = new(StringComparer.Ordinal);
	private readonly RequirementEvaluator _evaluator;

	public RequirementCatalog(RequirementEvaluator? evaluator = null) => _evaluator = evaluator ?? new RequirementEvaluator();

	/// <summary>Adds or replaces the definition for <paramref name="id"/>. False for an empty id or null definition.</summary>
	public bool Define(string id, RequirementNode definition)
	{
		if (string.IsNullOrEmpty(id) || definition == null)
		{
			return false;
		}
		_definitions[id] = definition;
		return true;
	}

	public bool Has(string id) => _definitions.ContainsKey(id);

	/// <summary>An id with no definition is InvalidDefinition ("requirement_unknown"), never a silent pass.</summary>
	public RequirementResult Check(string requirementId, RequirementContext? context, bool diagnostic = false)
	{
		if (requirementId == null || !_definitions.TryGetValue(requirementId, out var definition))
		{
			return new RequirementResult(RequirementStatus.InvalidDefinition,
				new[] { new RequirementFailure("", "requirement_unknown", RequirementStatus.InvalidDefinition, requirementId ?? "") },
				context?.Revision ?? 0);
		}
		return _evaluator.Evaluate(definition, context, diagnostic);
	}

	RequirementResult IRequirementGate.Check(string requirementId, RequirementContext? context) => Check(requirementId, context);
}
