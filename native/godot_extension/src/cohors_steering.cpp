#include "cohors_steering.hpp"

#include <span>
#include <string>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

namespace cohors {

namespace {

constexpr int64_t kFirstGeneration = int64_t{1} << 32;

template <typename T>
std::span<const T> view(const T *data, int64_t size) {
    return size > 0 ? std::span<const T>(data, static_cast<size_t>(size)) : std::span<const T>();
}

template <typename PackedVector, typename Read>
void load(std::vector<rts_core::Vec2> &into, const PackedVector &from, Read read) {
    into.resize(static_cast<size_t>(from.size()));
    const auto *data = from.ptr();
    for (size_t i = 0; i < into.size(); ++i) {
        into[i] = read(data[i]);
    }
}

void store(godot::PackedVector2Array &into, const std::vector<rts_core::Vec2> &from) {
    into.resize(static_cast<int64_t>(from.size()));
    godot::Vector2 *write = into.ptrw();
    for (size_t i = 0; i < from.size(); ++i) {
        write[i] = godot::Vector2(from[i].x, from[i].y);
    }
}

rts_core::Vec2 xy(const godot::Vector2 &v) {
    return {static_cast<float>(v.x), static_cast<float>(v.y)};
}

rts_core::Vec2 xz(const godot::Vector3 &v) {
    return {static_cast<float>(v.x), static_cast<float>(v.z)};
}

}  // namespace

bool CohorsSteering::configure(float max_speed, float arrival_radius, float arrival_tolerance, float agent_radius,
        float separation_radius, float separation_weight, float avoidance_lookahead, float avoidance_weight) {
    const rts_core::SteeringConfig config{max_speed, arrival_radius, arrival_tolerance, agent_radius, separation_radius,
            separation_weight, avoidance_lookahead, avoidance_weight};
    configured_ = config.validate().empty();
    if (configured_) {
        config_ = config;
    }
    return configured_;
}

bool CohorsSteering::run(const godot::PackedByteArray &modes, std::span<const int32_t> neighbor_offsets,
        std::span<const int32_t> neighbor_indices, const godot::PackedFloat32Array &obstacles) {
    if (!configured_) {
        return false;
    }
    const rts_core::SteeringBatch batch{positions_, velocities_, targets_, view(modes.ptr(), modes.size()),
            neighbor_offsets, neighbor_indices,
            view(obstacles.ptr(), obstacles.size())};
    const std::string error = batch.validate();
    if (!error.empty()) {
        godot::UtilityFunctions::push_error(godot::String("CohorsSteering: ") + godot::String(error.c_str()));
        return false;
    }
    out_.resize(positions_.size());
    rts_core::compute_desired_velocities(batch, config_, out_);
    return true;
}

godot::PackedVector2Array CohorsSteering::compute_desired_velocities_2d(const godot::PackedVector2Array &positions,
        const godot::PackedVector2Array &velocities, const godot::PackedVector2Array &targets,
        const godot::PackedByteArray &modes, const godot::PackedInt32Array &neighbor_offsets,
        const godot::PackedInt32Array &neighbor_indices, const godot::PackedFloat32Array &obstacles) {
    load(positions_, positions, xy);
    load(velocities_, velocities, xy);
    load(targets_, targets, xy);
    godot::PackedVector2Array result;
    if (!run(modes, view(neighbor_offsets.ptr(), neighbor_offsets.size()),
                view(neighbor_indices.ptr(), neighbor_indices.size()), obstacles)) {
        return result;
    }
    store(result, out_);
    return result;
}

bool CohorsSteering::find_crowd_neighbors() {
    crowd_offsets_.clear();
    crowd_indices_.clear();
    const size_t count = positions_.size();
    const float radius = config_.separation_radius;
    if (count < 2 || !(radius > 0.0f) || !(config_.separation_weight > 0.0f)) {
        return true;
    }
    // Every agent is a candidate, so a row never truncates. The ID is the batch index as a
    // first-generation EntityId (C-01), the only form the hash takes; it keeps the index order of ties.
    if (crowd_hash_.cell_size() != radius) {
        crowd_hash_.clear();
        crowd_hash_.set_cell_size(radius);
    }
    crowd_hash_.set_max_results(static_cast<int32_t>(count));
    if (crowd_ids_.size() != count) {
        crowd_hash_.clear();
        crowd_ids_.resize(count);
        for (size_t i = 0; i < count; ++i) {
            crowd_ids_[i] = kFirstGeneration | static_cast<int64_t>(i);
        }
    }
    // A position the hash refuses (not finite) must not keep the agent's previous one: start over.
    for (int pass = 0; pass < 2; ++pass) {
        bool accepted = true;
        for (size_t i = 0; i < count; ++i) {
            accepted = crowd_hash_.set(crowd_ids_[i], positions_[i].x, positions_[i].y) && accepted;
        }
        if (accepted || pass == 1) {
            break;
        }
        crowd_hash_.clear();
    }
    if (!crowd_hash_.query_neighbors(crowd_ids_, radius, crowd_rows_)) {
        godot::UtilityFunctions::push_error("CohorsSteering: the crowd has more neighbours than int32 offsets can index");
        return false;
    }
    crowd_offsets_.assign(crowd_rows_.offsets.begin(), crowd_rows_.offsets.end());
    crowd_indices_.resize(crowd_rows_.ids.size());
    for (size_t k = 0; k < crowd_indices_.size(); ++k) {
        crowd_indices_[k] = static_cast<int32_t>(crowd_rows_.ids[k] ^ kFirstGeneration);
    }
    return true;
}

godot::PackedVector2Array CohorsSteering::compute_crowd_velocities_2d(const godot::PackedVector2Array &positions,
        const godot::PackedVector2Array &velocities, const godot::PackedVector2Array &targets,
        const godot::PackedByteArray &modes, const godot::PackedFloat32Array &obstacles) {
    load(positions_, positions, xy);
    load(velocities_, velocities, xy);
    load(targets_, targets, xy);
    godot::PackedVector2Array result;
    if (!configured_ || !find_crowd_neighbors() || !run(modes, crowd_offsets_, crowd_indices_, obstacles)) {
        return result;
    }
    store(result, out_);
    return result;
}

int32_t CohorsSteering::get_crowd_neighbor_count(int32_t index) const {
    if (index < 0 || static_cast<size_t>(index) + 1 >= crowd_offsets_.size()) {
        return 0;
    }
    return crowd_offsets_[static_cast<size_t>(index) + 1] - crowd_offsets_[static_cast<size_t>(index)];
}

godot::PackedVector3Array CohorsSteering::compute_desired_velocities_3d(const godot::PackedVector3Array &positions,
        const godot::PackedVector3Array &velocities, const godot::PackedVector3Array &targets,
        const godot::PackedByteArray &modes, const godot::PackedInt32Array &neighbor_offsets,
        const godot::PackedInt32Array &neighbor_indices, const godot::PackedFloat32Array &obstacles) {
    load(positions_, positions, xz);
    load(velocities_, velocities, xz);
    load(targets_, targets, xz);
    godot::PackedVector3Array result;
    if (!run(modes, view(neighbor_offsets.ptr(), neighbor_offsets.size()),
                view(neighbor_indices.ptr(), neighbor_indices.size()), obstacles)) {
        return result;
    }
    result.resize(static_cast<int64_t>(out_.size()));
    godot::Vector3 *write = result.ptrw();
    for (size_t i = 0; i < out_.size(); ++i) {
        write[i] = godot::Vector3(out_[i].x, 0.0f, out_[i].y);
    }
    return result;
}

void CohorsSteering::_bind_methods() {
    godot::ClassDB::bind_method(godot::D_METHOD("configure", "max_speed", "arrival_radius", "arrival_tolerance",
                                        "agent_radius", "separation_radius", "separation_weight", "avoidance_lookahead",
                                        "avoidance_weight"),
            &CohorsSteering::configure);
    godot::ClassDB::bind_method(godot::D_METHOD("is_configured"), &CohorsSteering::is_configured);
    godot::ClassDB::bind_method(godot::D_METHOD("compute_desired_velocities_2d", "positions", "velocities", "targets",
                                        "modes", "neighbor_offsets", "neighbor_indices", "obstacles"),
            &CohorsSteering::compute_desired_velocities_2d);
    godot::ClassDB::bind_method(godot::D_METHOD("compute_desired_velocities_3d", "positions", "velocities", "targets",
                                        "modes", "neighbor_offsets", "neighbor_indices", "obstacles"),
            &CohorsSteering::compute_desired_velocities_3d);
    godot::ClassDB::bind_method(godot::D_METHOD("compute_crowd_velocities_2d", "positions", "velocities", "targets", "modes",
                                        "obstacles"),
            &CohorsSteering::compute_crowd_velocities_2d);
    godot::ClassDB::bind_method(godot::D_METHOD("get_crowd_neighbor_count", "index"), &CohorsSteering::get_crowd_neighbor_count);
}

}  // namespace cohors
