# The Godot extension (M2-08): converts Godot types and calls rts_core. Output goes into the Godot
# project (ignored by git) so the editor and headless runs discover it.
set(COHORS_EXTENSION_DIR "${COHORS_GODOT_PROJECT}/addons/cohors/native")

add_library(cohors_native SHARED src/register_types.cpp src/cohors_native.cpp src/cohors_grid_pathfinder.cpp src/cohors_flow_field.cpp)
target_link_libraries(cohors_native PRIVATE godot-cpp cohors::rts_core)
get_target_property(GODOTCPP_SUFFIX godot-cpp GODOTCPP_SUFFIX)

# gersemi: off
set_target_properties(
    cohors_native
    PROPERTIES
        CXX_VISIBILITY_PRESET hidden
        POSITION_INDEPENDENT_CODE ON
        LIBRARY_OUTPUT_DIRECTORY "$<1:${COHORS_EXTENSION_DIR}/bin>"
        RUNTIME_OUTPUT_DIRECTORY "$<1:${COHORS_EXTENSION_DIR}/bin>"
        PREFIX "lib"
        OUTPUT_NAME "cohors_native${GODOTCPP_SUFFIX}"
)
# gersemi: on

add_custom_command(
    TARGET cohors_native
    POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different
        "${CMAKE_CURRENT_SOURCE_DIR}/cohors_native.gdextension"
        "${COHORS_EXTENSION_DIR}/cohors_native.gdextension"
    VERBATIM
)
