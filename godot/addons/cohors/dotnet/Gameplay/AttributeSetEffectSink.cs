namespace RTSFramework.Gameplay;

using System;
using System.Collections.Generic;
using RTSFramework.Attributes;
using RTSFramework.Core;

/// <summary>
/// The M10-01 adapter for <see cref="IEffectModifierSink"/>: effect modifiers become <see cref="ModifierSpec"/> entries in an
/// <see cref="AttributeSet"/>, tracked per effect instance so every one is removed again. <see cref="EffectModifier.Attribute"/>
/// is an <see cref="AttributeId"/> value and <see cref="EffectModifier.Op"/> a <see cref="ModifierOp"/> value.
/// Stacking is composition: N stacks add N copies of each modifier (Add sums, Multiply compounds).
/// </summary>
public sealed class AttributeSetEffectSink : IEffectModifierSink
{
	private readonly AttributeSet _attributes;
	private readonly Dictionary<ulong, ModifierId[]> _byInstance = new();

	public AttributeSetEffectSink(AttributeSet attributes)
	{
		_attributes = attributes ?? throw new ArgumentNullException(nameof(attributes));
	}

	/// <summary>Instances that currently own modifiers.</summary>
	public int InstanceCount => _byInstance.Count;

	/// <summary>
	/// Checks a definition's modifiers against the registry and the op range, so a bad definition fails when registered
	/// instead of when first applied. Returns <see cref="AttributeError.None"/> when every modifier is acceptable.
	/// </summary>
	public AttributeError Validate(EffectDefinition definition)
	{
		foreach (var modifier in definition.Modifiers)
		{
			if (!_attributes.Registry.Contains(new AttributeId(modifier.Attribute)))
			{
				return AttributeError.UnknownAttribute;
			}
			if (modifier.Op < 0 || modifier.Op > byte.MaxValue || !Enum.IsDefined(typeof(ModifierOp), (byte)modifier.Op))
			{
				return AttributeError.InvalidOp;
			}
		}
		return AttributeError.None;
	}

	/// <inheritdoc />
	/// <exception cref="InvalidOperationException">The attribute set rejected a modifier; nothing of this instance is left behind.</exception>
	public void Set(EffectInstanceId instance, EntityId target, EntityId source, IReadOnlyList<EffectModifier> modifiers, int stacks, long expiresAtTick)
	{
		Remove(instance);
		var count = Math.Max(stacks, 1);
		var specs = new ModifierSpec[modifiers.Count * count];
		var n = 0;
		var origin = source.IsValid ? ModifierSource.FromEntity(source) : ModifierSource.FromOwner(instance.Value);
		for (var s = 0; s < count; s++)
		{
			foreach (var m in modifiers)
			{
				if (m.Op < 0 || m.Op > byte.MaxValue)
				{
					throw new InvalidOperationException($"effect instance {instance.Value}: invalid modifier op {m.Op}");
				}
				specs[n++] = new ModifierSpec(target, new AttributeId(m.Attribute), (ModifierOp)m.Op, m.Value, origin, m.Priority, expiresAtTick);
			}
		}
		var ids = new ModifierId[specs.Length];
		var error = _attributes.AddModifiers(specs, ids, out var failed);
		if (error != AttributeError.None)
		{
			throw new InvalidOperationException($"effect instance {instance.Value}: attribute set rejected modifier {failed}: {error}");
		}
		if (ids.Length > 0)
		{
			_byInstance[instance.Value] = ids;
		}
	}

	/// <inheritdoc />
	public void Remove(EffectInstanceId instance)
	{
		if (_byInstance.Remove(instance.Value, out var ids))
		{
			_attributes.RemoveModifiers(ids);
		}
	}
}
