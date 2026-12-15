#include "cohors_native.hpp"

#include <span>

#include <godot_cpp/core/class_db.hpp>

#include "rts_core/version.hpp"

namespace cohors {

godot::String CohorsNative::core_version() {
    const std::string_view version = rts_core::version();
    return godot::String::utf8(version.data(), static_cast<int64_t>(version.size()));
}

int64_t CohorsNative::checksum(const godot::PackedInt32Array &values) {
    return rts_core::checksum(std::span<const int32_t>(values.ptr(), static_cast<size_t>(values.size())));
}

void CohorsNative::_bind_methods() {
    godot::ClassDB::bind_static_method("CohorsNative", godot::D_METHOD("core_version"), &CohorsNative::core_version);
    godot::ClassDB::bind_static_method("CohorsNative", godot::D_METHOD("checksum", "values"), &CohorsNative::checksum);
}

}  // namespace cohors
