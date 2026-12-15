#include "rts_core/version.hpp"

namespace rts_core {

std::string_view version() noexcept {
    return RTS_CORE_VERSION;
}

std::int64_t checksum(std::span<const std::int32_t> values) noexcept {
    std::uint64_t sum = 0;
    for (const std::int32_t value : values) {
        sum += static_cast<std::uint64_t>(static_cast<std::int64_t>(value) * 31 + 7);
    }
    return static_cast<std::int64_t>(sum);
}

}  // namespace rts_core
