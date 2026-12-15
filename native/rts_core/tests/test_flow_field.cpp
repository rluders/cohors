#include <catch2/catch_test_macros.hpp>

#include <optional>

#include "rts_core/flow_field.hpp"
#include "rts_core/pathfinding.hpp"

using namespace rts_core;

namespace {

// Follows the field; the number of steps to the goal, or nullopt if it stalls, loops, or hits a wall.
std::optional<int> walk(const GridMap &grid, const FlowField &field, Cell from) {
    Cell cell = from;
    for (int steps = 0; steps <= grid.width() * grid.height(); ++steps) {
        if (cell == field.goal) return steps;
        const Cell step = field.step_at(cell);
        if (step.x == 0 && step.y == 0) return std::nullopt;
        cell = {cell.x + step.x, cell.y + step.y};
        if (grid.blocked(cell)) return std::nullopt;
    }
    return std::nullopt;
}

}  // namespace

TEST_CASE("single goal leads every cell to the goal at the A* cost", "[flow]") {
    const GridMap grid(12, 9);
    const auto field = build_flow_field(grid, {8, 3}, DiagonalPolicy::NoCornerCutting, 4);
    REQUIRE(field.has_value());
    CHECK(field->expanded == 12 * 9);
    Pathfinder pathfinder;
    for (int32_t y = 0; y < 9; ++y) {
        for (int32_t x = 0; x < 12; ++x) {
            CHECK(walk(grid, *field, {x, y}).has_value());
            const auto astar = pathfinder.find(grid, {x, y}, {8, 3}, Algorithm::AStar, DiagonalPolicy::NoCornerCutting, 100000);
            CHECK(field->cost[static_cast<size_t>(y * 12 + x)] == astar.cost);
        }
    }
}

TEST_CASE("field routes around a wall and leaves unreachable cells without direction", "[flow]") {
    GridMap grid(10, 9);
    for (int32_t y = 0; y < 8; ++y) grid.set_blocked({5, y}, true);
    const auto field = build_flow_field(grid, {8, 1}, DiagonalPolicy::Always, 4);
    REQUIRE(field.has_value());
    const auto steps = walk(grid, *field, {1, 1});
    REQUIRE(steps.has_value());
    CHECK(*steps > 7);
    CHECK(field->direction[static_cast<size_t>(3 * 10 + 5)] == kFlowNoDirection);
    CHECK_FALSE(build_flow_field(grid, {5, 1}, DiagonalPolicy::Always, 4).has_value());
    CHECK_FALSE(build_flow_field(grid, {50, 1}, DiagonalPolicy::Always, 4).has_value());
}

TEST_CASE("dependencies list exactly the chunks the build read", "[flow]") {
    // 16x4, chunks of 4: chunk 1 (x 4..7) is solid, so only chunks 0 and 1 are read.
    GridMap grid(16, 4);
    for (int32_t x = 4; x < 8; ++x)
        for (int32_t y = 0; y < 4; ++y) grid.set_blocked({x, y}, true);
    const auto field = build_flow_field(grid, {1, 1}, DiagonalPolicy::Always, 4);
    REQUIRE(field.has_value());
    CHECK(field->dependencies == std::vector<int32_t>{0, 1});
    CHECK(field->bytes() == 16 * 4 * 9 + 2 * 12);
}
