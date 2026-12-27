namespace Cohors.Core;

using Godot;

/// <summary>
/// The rule for a <see cref="Callable"/> a GDScript-facing bridge keeps and calls later (#492): it must be a bound
/// method on a live object (<c>damage_system.apply_damage</c>). A GDScript lambda reaches C# without its object, so
/// every later call fails (<c>Attempt to call callable 'null::null' on a null instance</c>) and its work is lost;
/// the setter refuses it instead, with <c>push_error</c>, and keeps what it had.
/// </summary>
internal static class BoundCallable
{
	/// <summary>
	/// True when <paramref name="callable"/> can be kept. Otherwise pushes an error naming <paramref name="setter"/>,
	/// the <paramref name="role"/> of the callable and an <paramref name="example"/> of a bound method, and returns false.
	/// </summary>
	public static bool Check(Callable callable, string setter, string role, string example)
	{
		if (callable.Target is GodotObject target && GodotObject.IsInstanceValid(target) && !callable.Method.IsEmpty)
		{
			return true;
		}
		GD.PushError($"{setter}: the {role} must be a bound method on a live object, such as {example}; a GDScript " +
			"lambda or a callable without a valid object cannot be called later, so it is refused");
		return false;
	}
}
