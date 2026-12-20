namespace RTSFramework.Requirements;

using System;
using System.Collections.Generic;

/// <summary>
/// Read-only facts one evaluation batch sees. The host copies what it wants to expose (flags, integers such
/// as resource amounts or building counts, unlocked ids) into a context; evaluators cannot reach back into
/// the economy, a queue or the simulation. <see cref="Revision"/> is the caller's stamp (e.g. the tick) and is
/// echoed in results so identical inputs are provably identical.
/// </summary>
public sealed class RequirementContext
{
	private readonly HashSet<string> _flags;
	private readonly HashSet<string> _unlocked;
	private readonly Dictionary<string, long> _values;
	private readonly Dictionary<Type, object> _services;

	public RequirementContext(
		long revision = 0,
		IEnumerable<string>? flags = null,
		IReadOnlyDictionary<string, long>? values = null,
		IEnumerable<string>? unlocked = null,
		IReadOnlyDictionary<Type, object>? services = null)
	{
		Revision = revision;
		_flags = flags == null ? new HashSet<string>(StringComparer.Ordinal) : new HashSet<string>(flags, StringComparer.Ordinal);
		_unlocked = unlocked == null ? new HashSet<string>(StringComparer.Ordinal) : new HashSet<string>(unlocked, StringComparer.Ordinal);
		_values = values == null ? new Dictionary<string, long>(StringComparer.Ordinal) : new Dictionary<string, long>(values, StringComparer.Ordinal);
		_services = services == null ? new Dictionary<Type, object>() : new Dictionary<Type, object>(services);
	}

	public long Revision { get; }

	public bool HasFlag(string key) => _flags.Contains(key);

	public bool IsUnlocked(string id) => _unlocked.Contains(id);

	/// <summary>False when the host published no integer under <paramref name="key"/>.</summary>
	public bool TryGetValue(string key, out long value) => _values.TryGetValue(key, out value);

	/// <summary>A read-only view the host attached for custom evaluators (an immutable snapshot, not a live system).</summary>
	public bool TryGetService<T>(out T service) where T : class
	{
		if (_services.TryGetValue(typeof(T), out var found) && found is T typed)
		{
			service = typed;
			return true;
		}
		service = null!;
		return false;
	}
}
