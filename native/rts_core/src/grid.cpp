#include "rts_core/grid.hpp"

namespace rts_core {

GridMap::GridMap(int32_t width, int32_t height)
        : width_(width > 0 ? width : 0),
          height_(height > 0 ? height : 0),
          cost_(static_cast<size_t>(width_) * static_cast<size_t>(height_), kNormalCost),
          blocked_(static_cast<size_t>(width_) * static_cast<size_t>(height_), 0) {}

bool GridMap::assign(int32_t width, int32_t height, std::span<const uint16_t> cost, std::span<const uint8_t> blocked) {
    if (width < 1 || height < 1) {
        return false;
    }
    const auto cells = static_cast<size_t>(width) * static_cast<size_t>(height);
    if (cost.size() != cells || blocked.size() != cells) {
        return false;
    }
    width_ = width;
    height_ = height;
    cost_.assign(cost.begin(), cost.end());
    blocked_.resize(cells);
    for (size_t i = 0; i < cells; ++i) {
        blocked_[i] = blocked[i] != 0 ? 1 : 0;
    }
    return true;
}

void GridMap::set_blocked(Cell c, bool value) {
    if (in_bounds(c)) {
        blocked_[static_cast<size_t>(index(c))] = value ? 1 : 0;
    }
}

void GridMap::set_cost(Cell c, uint16_t value) {
    if (in_bounds(c)) {
        cost_[static_cast<size_t>(index(c))] = value;
    }
}

}  // namespace rts_core
