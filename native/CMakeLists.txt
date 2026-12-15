# Cohors native code (M2-08): the C++20 core library, its Catch2 tests, and the Godot extension.
#
#   cmake -S native -B native/build -DCMAKE_BUILD_TYPE=Release
#   cmake --build native/build --parallel
#   ctest --test-dir native/build --output-on-failure
#
# The extension build writes the library and cohors_native.gdextension into
# godot/addons/cohors/native/ (ignored by git); Godot discovers the extension from there.
cmake_minimum_required(VERSION 3.24)
project(cohors_native VERSION 0.1.0 LANGUAGES CXX)

option(COHORS_BUILD_TESTS "Build the rts_core Catch2 tests" ON)
option(COHORS_BUILD_EXTENSION "Build the Godot GDExtension" ON)
set(COHORS_GODOT_PROJECT "${CMAKE_CURRENT_SOURCE_DIR}/../godot" CACHE PATH "Godot project the extension is installed into")

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

include(FetchContent)
# Pinned dependencies (ADR-015): tarballs checked by SHA-256, no git, cached under build/_deps.
set(COHORS_GODOT_CPP_VERSION "10.0.1-stable")
set(COHORS_GODOT_CPP_SHA256 "c9add3f7bc69b3f893071a30179553e59b3f150c5c589a925830ee36c2daa239")
set(COHORS_GODOT_API_VERSION "4.8")
set(COHORS_CATCH2_VERSION "v3.16.1")
set(COHORS_CATCH2_SHA256 "d16bd1b8b2364918bd472cb216394acb93bde6784890df0d91bccfb3f28d777d")

add_subdirectory(rts_core)

if(COHORS_BUILD_TESTS)
    FetchContent_Declare(
        Catch2
        URL "https://github.com/catchorg/Catch2/archive/refs/tags/${COHORS_CATCH2_VERSION}.tar.gz"
        URL_HASH "SHA256=${COHORS_CATCH2_SHA256}"
        DOWNLOAD_EXTRACT_TIMESTAMP ON
    )
    FetchContent_MakeAvailable(Catch2)
    enable_testing()
    add_subdirectory(rts_core/tests)
endif()

if(COHORS_BUILD_EXTENSION)
    set(GODOTCPP_API_VERSION "${COHORS_GODOT_API_VERSION}" CACHE STRING "Godot API godot-cpp targets" FORCE)
    FetchContent_Declare(
        godot-cpp
        URL "https://github.com/godotengine/godot-cpp/archive/refs/tags/${COHORS_GODOT_CPP_VERSION}.tar.gz"
        URL_HASH "SHA256=${COHORS_GODOT_CPP_SHA256}"
        DOWNLOAD_EXTRACT_TIMESTAMP ON
    )
    FetchContent_MakeAvailable(godot-cpp)
    add_subdirectory(godot_extension)
endif()
