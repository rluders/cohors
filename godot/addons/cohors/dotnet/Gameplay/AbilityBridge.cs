#pragma warning disable IDE1006 // Method and signal names are snake_case so GDScript can use them.
namespace Cohors.Gameplay;

using System.Collections.Generic;
using Godot;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Movement;

/// <summary>
/// GDScript-facing handle on one <see cref="Ability"/> bound to a caster slot (C-19, issue #211). The
/// cooldown, check order and events are the C# <see cref="Ability"/>'s; this class resolves the effect from
/// an <see cref="AbilityLibraryBridge"/>, reads the target from a Dictionary and emits
/// <c>ability_used</c> / <c>ability_failed</c>.
/// </summary>
[GlobalClass]
public partial class AbilityBridge : RefCounted
{
	[Signal] public delegate void ability_usedEventHandler(long caster, long target, string ability);
	[Signal] public delegate void ability_failedEventHandler(long caster, long target, string ability, string reason);

	private Ability? _ability;

	private sealed class SingleTarget : ITargetSource
	{
		private readonly EntityId _id;
		private readonly TargetState _state;
		private readonly bool _exists;

		public SingleTarget(EntityId id, Godot.Collections.Dictionary? d)
		{
			_id = id;
			_exists = d != null && d.Count > 0;
			if (!_exists)
			{
				return;
			}
			var ground = d!.TryGetValue("ground", out var g) ? g.AsVector2() : Vector2.Zero;
			var height = d.TryGetValue("height", out var h) ? h.AsSingle() : 0f;
			var team = d.TryGetValue("team", out var t) ? t.AsInt32() : -1;
			var alive = !d.TryGetValue("alive", out var a) || a.AsBool();
			var layer = d.TryGetValue("layer", out var l) ? TargetLayer.FromGodot(l.AsInt64()) : TargetLayer.Ground;
			_state = new TargetState(new Vec2(ground.X, ground.Y), height, team, alive, Layer: layer);
		}

		public bool TryGetTarget(EntityId id, out TargetState state)
		{
			state = _state;
			return _exists && id == _id;
		}
	}

	/// <summary>Binds <paramref name="definition"/> to the library's effect. False when the effect id is not registered.</summary>
	public bool configure(AbilityDefinition definition, AbilityLibraryBridge library)
	{
		if (definition == null || library == null || !library.Library.TryGet(definition.EffectId, out var effect))
		{
			_ability = null;
			return false;
		}
		_ability = new Ability(definition, effect);
		return true;
	}

	public bool is_configured() => _ability != null;
	public float get_cooldown_remaining() => _ability?.CooldownRemaining ?? 0f;
	public void tick(float delta) => _ability?.Tick(delta);

	/// <summary>
	/// Tries to use the ability. <paramref name="targetState"/> describes the target as a Dictionary
	/// <c>{ground: Vector2, team: int, alive: bool, height: float (optional), layer: int (optional, a
	/// <see cref="TargetLayer"/> id; ground by default)}</c>; an empty one means it does not exist. Returns "" on
	/// success, otherwise the E-03 reason: <c>on_cooldown</c>, <c>target_missing</c>, <c>target_dead</c>,
	/// <c>invalid_target</c>, <c>target_layer</c>, <c>out_of_range</c> or <c>not_configured</c>.
	/// </summary>
	public string try_use(long caster, Vector2 casterGround, int casterTeam, long target, Godot.Collections.Dictionary targetState)
	{
		if (_ability == null)
		{
			return "not_configured";
		}
		var casterId = EntityId.FromGodot(caster);
		var targetId = EntityId.FromGodot(target);
		var state = new AttackerState(new Vec2(casterGround.X, casterGround.Y), 0f, casterTeam);
		var failure = _ability.TryUse(casterId, state, targetId, new SingleTarget(targetId, targetState), new DamageSystem());
		var used = new List<AbilityUsed>(_ability.UsedEvents);
		var failed = new List<AbilityFailed>(_ability.FailedEvents);
		_ability.ClearEvents();
		foreach (var e in used)
		{
			EmitSignal(SignalName.ability_used, e.Caster.ToGodot(), e.Target.ToGodot(), e.Ability);
		}
		foreach (var e in failed)
		{
			EmitSignal(SignalName.ability_failed, e.Caster.ToGodot(), e.Target.ToGodot(), e.Ability, e.Reason);
		}
		return failure == AbilityFailure.None ? "" : Ability.Reason(failure);
	}
}
