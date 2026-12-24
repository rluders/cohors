namespace Cohors.Combat;

using System;

/// <summary>
/// The target layers a weapon or ability may engage (#338): one bit per <see cref="TargetLayer"/> id.
/// Bits 0-3 are the framework layers, bits 4-7 are reserved for the framework, and bits 8-31
/// (<see cref="TargetLayer.FirstGameLayer"/> onwards) belong to the game. <see cref="All"/> accepts every
/// layer and is the default, so content without a mask is unaffected.
/// </summary>
[Flags]
public enum TargetLayerMask : uint
{
	None = 0,
	Ground = 1u << 0,
	Water = 1u << 1,
	Air = 1u << 2,
	Structure = 1u << 3,
	All = uint.MaxValue,
}

/// <summary>
/// The layer a target is on (#338), a stable id in 0-31: <see cref="Ground"/> (0), <see cref="Water"/> (1),
/// <see cref="Air"/> (2), <see cref="Structure"/> (3); ids from <see cref="FirstGameLayer"/> (8) to 31 are
/// game layers. Saved data and masks refer to the id: never renumber one. The default value is
/// <see cref="Ground"/>, so a target source that does not set a layer reports ground. An id of 32 or more
/// has no bit and is never accepted. Node entities report theirs through <c>TargetLayers.of</c>
/// (GDScript): a unit's layer comes from its <c>NavigationProfile.domain</c>, a building is a structure.
/// </summary>
public readonly record struct TargetLayer(byte Id)
{
	/// <summary>Number of layer bits in a <see cref="TargetLayerMask"/>.</summary>
	public const int Count = 32;

	/// <summary>The first id a game may give its own layers; 4-7 are reserved for the framework.</summary>
	public const int FirstGameLayer = 8;

	public static readonly TargetLayer Ground = new(0);
	public static readonly TargetLayer Water = new(1);
	public static readonly TargetLayer Air = new(2);
	public static readonly TargetLayer Structure = new(3);

	/// <summary>This layer's bit; <see cref="TargetLayerMask.None"/> for an id of 32 or more.</summary>
	public TargetLayerMask Mask => Id < Count ? (TargetLayerMask)(1u << Id) : TargetLayerMask.None;

	/// <summary>True when <paramref name="mask"/> has this layer's bit.</summary>
	public bool IsIn(TargetLayerMask mask) => (mask & Mask) != 0;

	/// <summary>
	/// A Godot-side mask (an <c>int</c> from <c>@export_flags</c> or a definition dictionary) as a
	/// <see cref="TargetLayerMask"/>: only the low 32 bits count, and -1 means every layer.
	/// </summary>
	public static TargetLayerMask MaskFromGodot(long bits) => (TargetLayerMask)(uint)(bits & 0xFFFFFFFFL);

	/// <summary>A Godot-side layer id as a <see cref="TargetLayer"/>; a negative or too large id has no bit (never accepted).</summary>
	public static TargetLayer FromGodot(long id) => new(id is >= 0 and < Count ? (byte)id : byte.MaxValue);
}
