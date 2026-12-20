namespace RTSFramework.Requirements;

using System;
using System.Collections.Generic;

/// <summary>
/// One node of a requirement definition (M8-05). Definitions are immutable data: composites
/// (<see cref="RequirementAll"/>, <see cref="RequirementAny"/>, <see cref="RequirementNot"/>) and leaves
/// (<see cref="RequirementPredicate"/>) whose meaning comes from an evaluator the game registered.
/// </summary>
public abstract record RequirementNode;

/// <summary>Passes when every child passes. An empty All passes.</summary>
public sealed record RequirementAll : RequirementNode
{
	public RequirementAll(IEnumerable<RequirementNode> children) => Children = Copy(children);

	public IReadOnlyList<RequirementNode> Children { get; }

	internal static RequirementNode[] Copy(IEnumerable<RequirementNode>? children) =>
		children == null ? Array.Empty<RequirementNode>() : new List<RequirementNode>(children).ToArray();
}

/// <summary>Passes when at least one child passes. An empty Any fails.</summary>
public sealed record RequirementAny : RequirementNode
{
	public RequirementAny(IEnumerable<RequirementNode> children) => Children = RequirementAll.Copy(children);

	public IReadOnlyList<RequirementNode> Children { get; }
}

/// <summary>Passes when its child fails. A child that is invalid, unsupported or missing context is not inverted.</summary>
public sealed record RequirementNot(RequirementNode? Child) : RequirementNode;

/// <summary>
/// An atomic requirement: <see cref="TypeId"/> names the registered evaluator, <see cref="Key"/> and
/// <see cref="Value"/> are its opaque inputs (a flag name, a resource key and a threshold...).
/// </summary>
public sealed record RequirementPredicate(string TypeId, string Key = "", long Value = 0) : RequirementNode;

public enum RequirementStatus : byte
{
	Passed = 0,
	Failed,
	InvalidDefinition,
	MissingContext,
	UnsupportedPredicate,
}

/// <summary>One reason a requirement did not pass: where in the tree, a stable code (never localized text), and the kind.</summary>
public readonly record struct RequirementFailure(string Path, string Code, RequirementStatus Status, string Key = "");

/// <summary>Stable outcome of one evaluation. <see cref="Failures"/> is empty when passed, in tree order.</summary>
public sealed record RequirementResult(RequirementStatus Status, IReadOnlyList<RequirementFailure> Failures, long Revision)
{
	public bool Passed => Status == RequirementStatus.Passed;

	internal static RequirementResult Pass(long revision) => new(RequirementStatus.Passed, Array.Empty<RequirementFailure>(), revision);
}

/// <summary>What one predicate evaluator reports.</summary>
public readonly record struct PredicateOutcome(RequirementStatus Status, string Code)
{
	public static readonly PredicateOutcome Pass = new(RequirementStatus.Passed, "");

	public static PredicateOutcome Fail(string code) => new(RequirementStatus.Failed, code);

	/// <summary>The context lacks data the predicate needs; distinct from a plain failure.</summary>
	public static PredicateOutcome Missing(string code) => new(RequirementStatus.MissingContext, code);
}

/// <summary>
/// The extension point: a game implements this for its own predicate type and registers it with
/// <see cref="RequirementRegistry"/>. Evaluators must be pure: read the context, never change anything.
/// </summary>
public interface IRequirementEvaluator
{
	string TypeId { get; }

	PredicateOutcome Evaluate(RequirementPredicate predicate, RequirementContext context);
}

/// <summary>
/// The integration point for production, placement, abilities and unlocks: they ask a gate by requirement
/// id and never learn how requirements are defined or what supplies the context.
/// </summary>
public interface IRequirementGate
{
	RequirementResult Check(string requirementId, RequirementContext? context);
}
