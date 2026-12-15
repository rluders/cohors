#include "cohors_flow_field.hpp"

#include <cmath>
#include <utility>

#include <godot_cpp/core/class_db.hpp>

namespace cohors {

void CohorsFlowField::init(rts_core::FlowField field, float cell_size, float origin_x, float origin_y) {
    field_ = std::move(field);
    cell_size_ = cell_size;
    origin_x_ = origin_x;
    origin_y_ = origin_y;
}

rts_core::Cell CohorsFlowField::cell_of(float x, float y) const {
    return {static_cast<int32_t>(std::floor((x - origin_x_) / cell_size_)),
            static_cast<int32_t>(std::floor((y - origin_y_) / cell_size_))};
}

godot::PackedVector2Array CohorsFlowField::sample_2d(const godot::PackedVector2Array &positions) const {
    godot::PackedVector2Array out;
    out.resize(positions.size());
    const godot::Vector2 *in = positions.ptr();
    godot::Vector2 *write = out.ptrw();
    for (int64_t i = 0; i < positions.size(); ++i) {
        const rts_core::Cell step = field_.step_at(cell_of(in[i].x, in[i].y));
        write[i] = godot::Vector2(static_cast<float>(step.x), static_cast<float>(step.y)).normalized();
    }
    return out;
}

godot::PackedVector3Array CohorsFlowField::sample_3d(const godot::PackedVector3Array &positions) const {
    godot::PackedVector3Array out;
    out.resize(positions.size());
    const godot::Vector3 *in = positions.ptr();
    godot::Vector3 *write = out.ptrw();
    for (int64_t i = 0; i < positions.size(); ++i) {
        const rts_core::Cell step = field_.step_at(cell_of(in[i].x, in[i].z));
        write[i] = godot::Vector3(static_cast<float>(step.x), 0.0f, static_cast<float>(step.y)).normalized();
    }
    return out;
}

godot::PackedInt32Array CohorsFlowField::get_dependencies() const {
    godot::PackedInt32Array out;
    out.resize(static_cast<int64_t>(field_.dependencies.size()));
    for (size_t i = 0; i < field_.dependencies.size(); ++i) {
        out.set(static_cast<int64_t>(i), field_.dependencies[i]);
    }
    return out;
}

godot::PackedByteArray CohorsFlowField::get_direction_codes() const {
    godot::PackedByteArray out;
    out.resize(static_cast<int64_t>(field_.direction.size()));
    uint8_t *write = out.ptrw();
    for (size_t i = 0; i < field_.direction.size(); ++i) {
        write[i] = static_cast<uint8_t>(field_.direction[i]);
    }
    return out;
}

godot::PackedInt64Array CohorsFlowField::get_costs() const {
    godot::PackedInt64Array out;
    out.resize(static_cast<int64_t>(field_.cost.size()));
    int64_t *write = out.ptrw();
    for (size_t i = 0; i < field_.cost.size(); ++i) {
        write[i] = field_.cost[i];
    }
    return out;
}

void CohorsFlowField::_bind_methods() {
    godot::ClassDB::bind_method(godot::D_METHOD("sample_2d", "positions"), &CohorsFlowField::sample_2d);
    godot::ClassDB::bind_method(godot::D_METHOD("sample_3d", "positions"), &CohorsFlowField::sample_3d);
    godot::ClassDB::bind_method(godot::D_METHOD("get_dependencies"), &CohorsFlowField::get_dependencies);
    godot::ClassDB::bind_method(godot::D_METHOD("get_expanded"), &CohorsFlowField::get_expanded);
    godot::ClassDB::bind_method(godot::D_METHOD("get_bytes"), &CohorsFlowField::get_bytes);
    godot::ClassDB::bind_method(godot::D_METHOD("get_direction_codes"), &CohorsFlowField::get_direction_codes);
    godot::ClassDB::bind_method(godot::D_METHOD("get_costs"), &CohorsFlowField::get_costs);
}

}  // namespace cohors
