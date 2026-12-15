add_executable(rts_core_tests test_version.cpp test_pathfinding.cpp)
target_link_libraries(rts_core_tests PRIVATE cohors::rts_core Catch2::Catch2WithMain)
include(Catch)
catch_discover_tests(rts_core_tests)
