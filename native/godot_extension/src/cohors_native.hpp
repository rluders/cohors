#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/string.hpp>

namespace cohors {

/// The GDScript-facing adapter (M2-08): static, batch-oriented calls into rts_core. It only converts
/// Godot types; the logic lives in the core.
class CohorsNative : public godot::RefCounted {
    GDCLASS(CohorsNative, godot::RefCounted)

public:
    /// rts_core::version() as a String.
    static godot::String core_version();

    /// rts_core::checksum() over a packed batch, without copying it.
    static int64_t checksum(const godot::PackedInt32Array &values);

protected:
    static void _bind_methods();
};

}  // namespace cohors
