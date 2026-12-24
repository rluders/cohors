namespace Cohors.Unlocks;

using System;
using System.Collections.Generic;
using System.Text;

/// <summary>
/// Owner-scoped unlock state (M10-06): which <see cref="UnlockId"/>s each <see cref="TeamId"/> has unlocked.
/// It stores state only. Definitions are an immutable set of IDs the game supplies; prerequisites, costs, tech
/// trees and ability execution live elsewhere. Plain C#: no Node, no scene, no clock, no RNG.
/// <para>
/// Requests are staged by <see cref="Submit"/> and applied together, in submission order, by
/// <see cref="Step"/> (the simulation tick boundary); queries see only committed state. Each request is
/// atomic and independent: a failing request changes nothing and does not stop the ones after it. Events fire
/// after the step committed. Not thread-safe.
/// </para>
/// </summary>
public sealed class UnlockState
{
	private struct Entry
	{
		public bool Unlocked;
		public ulong Revision;
	}

	private readonly HashSet<UnlockId> _definitions;
	private readonly Dictionary<(TeamId Team, UnlockId Unlock), Entry> _entries = new();
	private readonly List<UnlockRequest> _staged = new();
	private readonly UnlockEventSink? _sink;
	private ulong _eventSeq;

	/// <param name="definitions">The unlockable IDs. Copied: later changes to the caller's collection have no effect.</param>
	public UnlockState(IEnumerable<UnlockId> definitions, UnlockEventSink? sink = null)
	{
		ArgumentNullException.ThrowIfNull(definitions);
		_definitions = new HashSet<UnlockId>();
		foreach (var id in definitions)
		{
			if (!id.IsValid) { throw new ArgumentException("An unlock definition needs a non-empty ID.", nameof(definitions)); }
			_definitions.Add(id);
		}
		_sink = sink;
	}

	/// <summary>Number of requests waiting for the next <see cref="Step"/>.</summary>
	public int StagedCount => _staged.Count;

	public bool IsDefined(UnlockId unlock) => _definitions.Contains(unlock);

	/// <summary>Stages a request for the next <see cref="Step"/>.</summary>
	public void Submit(in UnlockRequest request) => _staged.Add(request);

	/// <summary>Stages every request in order.</summary>
	public void SubmitBatch(IEnumerable<UnlockRequest> requests)
	{
		ArgumentNullException.ThrowIfNull(requests);
		foreach (var request in requests) { _staged.Add(request); }
	}

	/// <summary>
	/// Applies the staged requests in order and returns one result per request, same order. Events for the
	/// committed transitions are then delivered in the same order. Does nothing when nothing is staged.
	/// </summary>
	public IReadOnlyList<UnlockResult> Step(ulong tick)
	{
		if (_staged.Count == 0) { return Array.Empty<UnlockResult>(); }
		var requests = _staged.ToArray();
		_staged.Clear();
		var results = new UnlockResult[requests.Length];
		var events = new List<UnlockEvent>();
		for (var i = 0; i < requests.Length; i++)
		{
			results[i] = Apply(i, requests[i]);
			if (results[i].Changed)
			{
				events.Add(new UnlockEvent(++_eventSeq, tick, requests[i].Team, requests[i].Unlock,
					results[i].Status == UnlockStatus.Unlocked, results[i].Revision));
			}
		}
		if (_sink != null)
		{
			foreach (var e in events) { _sink(e); }
		}
		return results;
	}

	private UnlockResult Apply(int index, in UnlockRequest request)
	{
		if (!_definitions.Contains(request.Unlock))
		{
			return new UnlockResult(index, request, UnlockStatus.UnknownUnlock, 0);
		}
		var key = (request.Team, request.Unlock);
		_entries.TryGetValue(key, out var entry);
		if (request.ExpectedRevision.HasValue && request.ExpectedRevision.Value != entry.Revision)
		{
			return new UnlockResult(index, request, UnlockStatus.StaleRevision, entry.Revision);
		}
		var wantUnlocked = request.Kind == UnlockRequestKind.Unlock;
		if (entry.Unlocked == wantUnlocked)
		{
			return new UnlockResult(index, request,
				wantUnlocked ? UnlockStatus.AlreadyUnlocked : UnlockStatus.AlreadyLocked, entry.Revision);
		}
		entry.Unlocked = wantUnlocked;
		entry.Revision++;
		_entries[key] = entry;
		return new UnlockResult(index, request,
			wantUnlocked ? UnlockStatus.Unlocked : UnlockStatus.Revoked, entry.Revision);
	}

	/// <summary>Committed state: false for unknown IDs and untouched pairs.</summary>
	public bool IsUnlocked(TeamId team, UnlockId unlock) =>
		_entries.TryGetValue((team, unlock), out var e) && e.Unlocked;

	/// <summary>Committed revision of the pair: 0 until its first transition, then +1 per committed transition.</summary>
	public ulong GetRevision(TeamId team, UnlockId unlock) =>
		_entries.TryGetValue((team, unlock), out var e) ? e.Revision : 0;

	/// <summary>The team's unlocked IDs, ordinal order, so the result is the same on every run.</summary>
	public IReadOnlyList<UnlockId> GetUnlocked(TeamId team)
	{
		var list = new List<UnlockId>();
		foreach (var (key, e) in _entries)
		{
			if (e.Unlocked && key.Team == team) { list.Add(key.Unlock); }
		}
		list.Sort(static (a, b) => string.CompareOrdinal(a.Value, b.Value));
		return list;
	}

	/// <summary>
	/// FNV-1a hash of every committed (team, unlock, state, revision), in sorted order. Equal hashes after the same
	/// requests and ticks are the replay check; staged requests are not included.
	/// </summary>
	public ulong StateHash()
	{
		var keys = new List<(TeamId Team, UnlockId Unlock)>(_entries.Keys);
		keys.Sort(static (a, b) =>
		{
			var c = a.Team.Value.CompareTo(b.Team.Value);
			return c != 0 ? c : string.CompareOrdinal(a.Unlock.Value, b.Unlock.Value);
		});
		var hash = 14695981039346656037UL;
		foreach (var key in keys)
		{
			var e = _entries[key];
			Mix(ref hash, (ulong)(uint)key.Team.Value);
			foreach (var b in Encoding.UTF8.GetBytes(key.Unlock.Value)) { Mix(ref hash, b); }
			Mix(ref hash, 0xFF);
			Mix(ref hash, e.Unlocked ? 1UL : 0UL);
			Mix(ref hash, e.Revision);
		}
		return hash;
	}

	private static void Mix(ref ulong hash, ulong value)
	{
		for (var i = 0; i < 8; i++)
		{
			hash ^= (value >> (i * 8)) & 0xFF;
			hash *= 1099511628211UL;
		}
	}
}
