#include <catch2/catch_test_macros.hpp>

#include <cstdlib>
#include <random>
#include <string>
#include <vector>

#include "rts_core/pathfinding.hpp"

using namespace rts_core;

namespace {

// Rows top to bottom (y = 0 first): '.' normal, '#' blocked, '1'..'9' cost x100, 'h' cost 50.
GridMap grid(const std::vector<std::string> &rows) {
    GridMap map(static_cast<int32_t>(rows[0].size()), static_cast<int32_t>(rows.size()));
    for (int32_t y = 0; y < map.height(); ++y) {
        for (int32_t x = 0; x < map.width(); ++x) {
            const char c = rows[static_cast<size_t>(y)][static_cast<size_t>(x)];
            if (c == '#') map.set_blocked({x, y}, true);
            else if (c == 'h') map.set_cost({x, y}, 50);
            else if (c >= '1' && c <= '9') map.set_cost({x, y}, static_cast<uint16_t>((c - '0') * 100));
        }
    }
    return map;
}

PathResult find(const GridMap &map, Cell from, Cell to, Algorithm algorithm = Algorithm::AStar,
        DiagonalPolicy diagonals = DiagonalPolicy::NoCornerCutting, int32_t budget = 100000) {
    Pathfinder pathfinder;
    return pathfinder.find(map, from, to, algorithm, diagonals, budget);
}

bool adjacent(Cell a, Cell b) {
    return std::max(std::abs(a.x - b.x), std::abs(a.y - b.y)) == 1;
}

}  // namespace

TEST_CASE("straight line", "[pathfinding]") {
    const auto result = find(grid({"........"}), {0, 0}, {7, 0});
    REQUIRE(result.status == PathStatus::Found);
    CHECK(result.cells.size() == 8);
    CHECK(result.cost == 7 * 100 * kCardinalStep);
    CHECK(result.expanded == 7);
}

TEST_CASE("detour around an obstacle", "[pathfinding]") {
    const auto map = grid({".......", "...#...", "...#...", "...#...", "......."});
    const auto result = find(map, {1, 2}, {5, 2});
    REQUIRE(result.status == PathStatus::Found);
    CHECK(result.cells.front() == Cell{1, 2});
    CHECK(result.cells.back() == Cell{5, 2});
    for (size_t i = 0; i < result.cells.size(); ++i) {
        CHECK_FALSE(map.blocked(result.cells[i]));
        if (i > 0) CHECK(adjacent(result.cells[i - 1], result.cells[i]));
    }
}

TEST_CASE("cheaper terrain is preferred", "[pathfinding]") {
    const auto result = find(grid({".......", ".99999."}), {0, 1}, {6, 1}, Algorithm::AStar, DiagonalPolicy::Never);
    REQUIRE(result.status == PathStatus::Found);
    int on_top = 0;
    for (const auto &c : result.cells) on_top += c.y == 0 ? 1 : 0;
    CHECK(on_top == 7);
    CHECK(result.cost == 8 * 100 * kCardinalStep);
}

TEST_CASE("unreachable targets fail within the budget", "[pathfinding]") {
    const auto result = find(grid({"......", "....##", "....#."}), {0, 0}, {5, 2}, Algorithm::AStar,
            DiagonalPolicy::NoCornerCutting, 1000);
    CHECK(result.status == PathStatus::Unreachable);
    CHECK(result.cells.empty());
    CHECK(result.expanded == 14);
    const auto budget = find(grid({std::string(50, '.')}), {0, 0}, {49, 0}, Algorithm::AStar,
            DiagonalPolicy::NoCornerCutting, 10);
    CHECK(budget.status == PathStatus::BudgetExceeded);
    CHECK(budget.expanded == 10);
}

TEST_CASE("invalid endpoints", "[pathfinding]") {
    const auto map = grid({"..#"});
    CHECK(find(map, {0, 0}, {2, 0}).status == PathStatus::InvalidEndpoint);
    CHECK(find(map, {-1, 0}, {1, 0}).status == PathStatus::InvalidEndpoint);
    CHECK(find(map, {0, 0}, {5, 0}).status == PathStatus::InvalidEndpoint);
    CHECK(find(grid({"#.."}), {0, 0}, {2, 0}).status == PathStatus::Found);
}

TEST_CASE("diagonal corner cutting follows the policy", "[pathfinding]") {
    const auto map = grid({".#.", "#..", "..."});
    CHECK(find(map, {0, 0}, {1, 1}, Algorithm::AStar, DiagonalPolicy::NoCornerCutting).status == PathStatus::Unreachable);
    CHECK(find(map, {0, 0}, {1, 1}, Algorithm::AStar, DiagonalPolicy::Always).cells.size() == 2);
    const auto open = grid({"...", "...", "..."});
    CHECK(find(open, {0, 0}, {2, 2}, Algorithm::AStar, DiagonalPolicy::Never).cells.size() == 5);
    const auto always = find(open, {0, 0}, {2, 2}, Algorithm::AStar, DiagonalPolicy::Always);
    CHECK(always.cells.size() == 3);
    CHECK(always.cost == 2 * 100 * kDiagonalStep);
}

TEST_CASE("A* and Dijkstra agree on cost and A* expands no more", "[pathfinding]") {
    std::mt19937 random(1234);
    for (const auto diagonals : {DiagonalPolicy::Never, DiagonalPolicy::NoCornerCutting, DiagonalPolicy::Always}) {
        for (int trial = 0; trial < 40; ++trial) {
            GridMap map(24, 24);
            for (int32_t i = 0; i < 24 * 24; ++i) {
                const Cell c{i % 24, i / 24};
                const auto roll = random() % 10;
                if (roll < 2) map.set_blocked(c, true);
                else if (roll < 4) map.set_cost(c, random() % 2 == 0 ? 50 : static_cast<uint16_t>(150 + random() % 450));
            }
            const Cell from{static_cast<int32_t>(random() % 24), static_cast<int32_t>(random() % 24)};
            const Cell to{static_cast<int32_t>(random() % 24), static_cast<int32_t>(random() % 24)};
            map.set_blocked(to, false);
            Pathfinder pathfinder;
            const auto astar = pathfinder.find(map, from, to, Algorithm::AStar, diagonals, 100000);
            const auto dijkstra = pathfinder.find(map, from, to, Algorithm::Dijkstra, diagonals, 100000);
            CHECK(astar.status == dijkstra.status);
            CHECK(astar.cost == dijkstra.cost);
            CHECK(astar.expanded <= dijkstra.expanded);
        }
    }
}

TEST_CASE("repeated queries return identical paths", "[pathfinding]") {
    const GridMap map(30, 30);
    Pathfinder pathfinder;
    const auto first = pathfinder.find(map, {2, 3}, {27, 21}, Algorithm::AStar, DiagonalPolicy::Never, 100000);
    for (int i = 0; i < 5; ++i) {
        const auto again = pathfinder.find(map, {2, 3}, {27, 21}, Algorithm::AStar, DiagonalPolicy::Never, 100000);
        CHECK(again.cells == first.cells);
        CHECK(again.expanded == first.expanded);
    }
}

TEST_CASE("heuristic stays admissible below unit cost", "[pathfinding]") {
    const auto map = grid({"hhhhhhhh", "hhhhhhhh", "hhhhhhhh"});
    const auto astar = find(map, {0, 0}, {7, 2});
    const auto dijkstra = find(map, {0, 0}, {7, 2}, Algorithm::Dijkstra);
    CHECK(astar.cost == dijkstra.cost);
    CHECK(astar.cost == 50 * (2 * kDiagonalStep + 5 * kCardinalStep));
}

TEST_CASE("grid assign validates sizes", "[grid]") {
    GridMap map;
    const std::vector<uint16_t> cost(6, kNormalCost);
    const std::vector<uint8_t> blocked(6, 0);
    CHECK(map.assign(3, 2, cost, blocked));
    CHECK(map.width() == 3);
    CHECK_FALSE(map.assign(4, 2, cost, blocked));
    CHECK(map.width() == 3);
    CHECK(map.blocked({-1, 0}));
}
