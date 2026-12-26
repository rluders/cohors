#pragma warning disable IDE1006 // Method names are snake_case so GDScript can call them.
using System.Collections.Generic;
using Godot;
using Godot.Collections;

namespace Cohors.Requirements;

/// <summary>
/// The Godot face of the requirement evaluator (M8-05). GDScript creates one by name
/// (<c>RequirementModule.new()</c>; it is a global class), authors definitions as plain Dictionaries
/// (data-driven, no node or resource dependency), registers them under an id and checks them against a
/// context Dictionary. Custom predicates are registered from C# through <see cref="Registry"/> before the
/// first <c>define</c>.
///
/// Definition: <c>{"type": "all"|"any", "children": [...]}</c>, <c>{"type": "not", "child": {...}}</c> or a
/// predicate <c>{"type": "flag_set", "key": "...", "value": 0}</c>.
/// Context: <c>{"revision": 0, "flags": [...], "values": {key: int}, "unlocked": [...]}</c>.
/// Result: <c>{"passed": bool, "status": "passed|failed|invalid_definition|missing_context|unsupported_predicate",
/// "revision": int, "failures": [{"path", "code", "status", "key"}]}</c>.
/// </summary>
[GlobalClass]
public partial class RequirementModule : RefCounted
{
	private RequirementCatalog? _catalog;

	/// <summary>Register custom evaluators here before the first <c>define</c>; the catalog snapshots it then.</summary>
	public RequirementRegistry Registry { get; } = RequirementRegistry.CreateDefault();

	/// <summary>Parses and stores a definition. False, and nothing stored, when the id is empty or the data is malformed.</summary>
	public bool define(string id, Dictionary definition)
	{
		_catalog ??= new RequirementCatalog(new RequirementEvaluator(Registry));
		var node = Parse(definition, 1);
		return node != null && _catalog.Define(id, node);
	}

	public bool has(string id) => _catalog?.Has(id) ?? false;

	/// <summary>
	/// A gate over this module's catalog, for other C# faces that check by id (the upgrade module). It looks the
	/// catalog up at each check, so taking it does not snapshot <see cref="Registry"/> before the first <c>define</c>.
	/// </summary>
	internal IRequirementGate Gate => _gate ??= new DeferredGate(this);

	private DeferredGate? _gate;

	private sealed class DeferredGate : IRequirementGate
	{
		private readonly RequirementModule _module;

		public DeferredGate(RequirementModule module) => _module = module;

		public RequirementResult Check(string requirementId, RequirementContext? context) =>
			(_module._catalog ??= new RequirementCatalog(new RequirementEvaluator(_module.Registry))).Check(requirementId, context);
	}

	/// <summary>A context Dictionary as <see cref="check"/> reads it; null (missing context) for a null one.</summary>
	internal static RequirementContext? ContextFrom(Dictionary? data) => ParseContext(data);

	/// <summary>Evaluates with short-circuiting: the first failing branch is reported.</summary>
	public Dictionary check(string id, Dictionary context) => Run(id, context, false);

	/// <summary>Evaluates every branch against the same context so the result lists all reasons.</summary>
	public Dictionary explain(string id, Dictionary context) => Run(id, context, true);

	private Dictionary Run(string id, Dictionary context, bool diagnostic)
	{
		_catalog ??= new RequirementCatalog(new RequirementEvaluator(Registry));
		return ToDictionary(_catalog.Check(id, ParseContext(context), diagnostic));
	}

	private static RequirementNode? Parse(Dictionary? data, int depth)
	{
		if (data == null || depth > RequirementEvaluator.MaxDepth || !data.TryGetValue("type", out var typeVariant))
		{
			return null;
		}
		var type = typeVariant.AsString();
		switch (type)
		{
			case "all":
			case "any":
				var children = new List<RequirementNode>();
				if (data.TryGetValue("children", out var raw) && raw.VariantType == Variant.Type.Array)
				{
					foreach (var child in raw.AsGodotArray())
					{
						var parsed = child.VariantType == Variant.Type.Dictionary ? Parse(child.AsGodotDictionary(), depth + 1) : null;
						if (parsed == null)
						{
							return null;
						}
						children.Add(parsed);
					}
				}
				else if (data.ContainsKey("children"))
				{
					return null;
				}
				return type == "all" ? new RequirementAll(children) : new RequirementAny(children);
			case "not":
				if (!data.TryGetValue("child", out var inner) || inner.VariantType != Variant.Type.Dictionary)
				{
					return null;
				}
				var child1 = Parse(inner.AsGodotDictionary(), depth + 1);
				return child1 == null ? null : new RequirementNot(child1);
			default:
				if (type.Length == 0)
				{
					return null;
				}
				var key = data.TryGetValue("key", out var k) ? k.AsString() : "";
				var value = data.TryGetValue("value", out var v) ? v.AsInt64() : 0;
				return new RequirementPredicate(type, key, value);
		}
	}

	/// <summary>A null or malformed context becomes null, which evaluation reports as MissingContext.</summary>
	private static RequirementContext? ParseContext(Dictionary? data)
	{
		if (data == null)
		{
			return null;
		}
		var flags = new List<string>();
		var unlocked = new List<string>();
		var values = new System.Collections.Generic.Dictionary<string, long>();
		if (data.TryGetValue("flags", out var f) && f.VariantType == Variant.Type.Array)
		{
			foreach (var item in f.AsGodotArray()) { flags.Add(item.AsString()); }
		}
		if (data.TryGetValue("unlocked", out var u) && u.VariantType == Variant.Type.Array)
		{
			foreach (var item in u.AsGodotArray()) { unlocked.Add(item.AsString()); }
		}
		if (data.TryGetValue("values", out var vs) && vs.VariantType == Variant.Type.Dictionary)
		{
			foreach (var pair in vs.AsGodotDictionary()) { values[pair.Key.AsString()] = pair.Value.AsInt64(); }
		}
		var revision = data.TryGetValue("revision", out var r) ? r.AsInt64() : 0;
		return new RequirementContext(revision, flags, values, unlocked);
	}

	private static string StatusName(RequirementStatus status) => status switch
	{
		RequirementStatus.Passed => "passed",
		RequirementStatus.Failed => "failed",
		RequirementStatus.InvalidDefinition => "invalid_definition",
		RequirementStatus.MissingContext => "missing_context",
		_ => "unsupported_predicate",
	};

	private static Dictionary ToDictionary(RequirementResult result)
	{
		var failures = new Godot.Collections.Array();
		foreach (var f in result.Failures)
		{
			failures.Add(new Dictionary { ["path"] = f.Path, ["code"] = f.Code, ["status"] = StatusName(f.Status), ["key"] = f.Key });
		}
		return new Dictionary
		{
			["passed"] = result.Passed,
			["status"] = StatusName(result.Status),
			["revision"] = result.Revision,
			["failures"] = failures,
		};
	}
}
