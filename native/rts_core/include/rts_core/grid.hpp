#pragma once
// rts_core grid model (M2-09): the C++ counterpart of the C# NavigationWorld cells used by the
// searches. Flat row-major storage; no Godot types.

#include <cstdint>
#include <span>
#include <vector>

namespace rts_core {

struct Cell {
    int32_t x = 0;
    int32_t y = 0;
    friend bool operator==(const Cell &, const Cell &) = default;
};

/// Cell costs are 1/100 traversal multipliers (100 = normal), as in NavigationWorld.
inline constexpr uint16_t kNormalCost = 100;

class GridMap {
public:
    GridMap() = default;
    GridMap(int32_t width, int32_t height);

    /// Replaces every cell from row-major arrays (index = y * width + x). False, and no change, when
    /// the sizes do not match width * height or a dimension is below 1.
    bool assign(int32_t width, int32_t height, std::span<const uint16_t> cost, std::span<const uint8_t> blocked);

    int32_t width() const noexcept { return width_; }
    int32_t height() const noexcept { return height_; }
    bool in_bounds(Cell c) const noexcept { return c.x >= 0 && c.y >= 0 && c.x < width_ && c.y < height_; }
    int32_t index(Cell c) const noexcept { return c.y * width_ + c.x; }

    /// Out-of-bounds cells read as blocked.
    bool blocked(Cell c) const noexcept { return !in_bounds(c) || blocked_[static_cast<size_t>(index(c))] != 0; }
    uint16_t cost(Cell c) const noexcept { return in_bounds(c) ? cost_[static_cast<size_t>(index(c))] : UINT16_MAX; }

    void set_blocked(Cell c, bool value);
    void set_cost(Cell c, uint16_t value);

private:
    int32_t width_ = 0;
    int32_t height_ = 0;
    std::vector<uint16_t> cost_;
    std::vector<uint8_t> blocked_;
};

}  // namespace rts_core
