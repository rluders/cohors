#pragma warning disable IDE1006 // Method and signal names are snake_case so GDScript can use them.
namespace Cohors.Gameplay;

using Godot;
using Cohors.Core;

/// <summary>
/// GDScript-facing effect registry (C-19, issue #211): <c>register_effect</c> reserves an
/// <see cref="AbilityDefinition.EffectId"/>, and a successful ability use emits <c>effect_requested</c> with
/// the effect id, ability id, caster, target (packed EntityIds), amount and damage type id
/// (<see cref="AbilityDefinition.DamageType"/>, 0 = untyped; <c>DamageTypeMatrixResource.get_damage_type_name</c>
/// turns it back into a name). The game connects one handler
/// and does the work through its own public contracts (for example a DamageableComponent). Signals are used
/// instead of stored Callables because GDScript lambdas do not survive being kept on the C# side.
/// C# <see cref="IAbilityEffect"/> classes such as <see cref="DamageBoltEffect"/> use the C# library.
/// </summary>
[GlobalClass]
public partial class AbilityLibraryBridge : RefCounted
{
	[Signal] public delegate void effect_requestedEventHandler(string effectId, string ability, long caster, long target, int amount, int damageType);

	private readonly AbilityLibrary _library = new();

	internal AbilityLibrary Library => _library;

	private sealed class SignalEffect : IAbilityEffect
	{
		private readonly AbilityLibraryBridge _owner;
		private readonly string _effectId;

		public SignalEffect(AbilityLibraryBridge owner, string effectId)
		{
			_owner = owner;
			_effectId = effectId;
		}

		public void Apply(in AbilityContext context) => _owner.EmitSignal(SignalName.effect_requested, _effectId,
			context.Definition.Id, context.Caster.ToGodot(), context.Target.ToGodot(), context.Definition.Amount,
			context.Definition.DamageType);
	}

	public void register_effect(string effectId) => _library.Register(effectId, new SignalEffect(this, effectId));
	public bool has_effect(string effectId) => _library.TryGet(effectId, out _);
}
