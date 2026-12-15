#include <catch2/catch_test_macros.hpp>

#include <array>
#include <cstdint>
#include <limits>
#include <vector>

#include "rts_core/version.hpp"

TEST_CASE("version is the project version", "[core]") {
    CHECK(rts_core::version() == "0.1.0");
}

TEST_CASE("checksum of an empty batch is zero", "[core]") {
    CHECK(rts_core::checksum({}) == 0);
}

TEST_CASE("checksum matches the per-element probe formula", "[core]") {
    // FrameworkInteropProbe.ComputeChecksum(0) = 7, (5) = 162, (-1) = -24.
    const std::array<std::int32_t, 3> values{0, 5, -1};
    CHECK(rts_core::checksum(values) == 7 + 162 - 24);
}

TEST_CASE("checksum is deterministic and wraps instead of overflowing", "[core]") {
    const std::vector<std::int32_t> values(1000, std::numeric_limits<std::int32_t>::max());
    CHECK(rts_core::checksum(values) == rts_core::checksum(values));
    CHECK(rts_core::checksum(values) == 1000 * (static_cast<std::int64_t>(std::numeric_limits<std::int32_t>::max()) * 31 + 7));
}
