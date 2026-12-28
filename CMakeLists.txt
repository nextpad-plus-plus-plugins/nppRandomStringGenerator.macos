cmake_minimum_required(VERSION 3.20)
project(nppRandomStringGenerator VERSION 1.0.0 LANGUAGES CXX OBJCXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_OBJCXX_STANDARD 17)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_OSX_DEPLOYMENT_TARGET "11.0")
set(CMAKE_OSX_ARCHITECTURES "arm64;x86_64")

set(NPP_MACOS_DIR "${CMAKE_SOURCE_DIR}/../../notepad-plus-plus-macos")
set(SCINTILLA_INCLUDE "${NPP_MACOS_DIR}/scintilla/include")
set(NPP_PLUGIN_INCLUDE "${NPP_MACOS_DIR}/src")

add_library(nppRandomStringGenerator SHARED
    src/PluginEntry.mm
    src/RsgDialogs.mm
    src/RsgGenerator.cpp
    src/RsgSettings.cpp
)
target_include_directories(nppRandomStringGenerator PRIVATE
    ${NPP_PLUGIN_INCLUDE}
    ${SCINTILLA_INCLUDE}
    src)
target_link_libraries(nppRandomStringGenerator PRIVATE "-framework Cocoa")
target_compile_options(nppRandomStringGenerator PRIVATE $<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>)
set_target_properties(nppRandomStringGenerator PROPERTIES PREFIX "" SUFFIX ".dylib")
# Stamp version into the dylib Mach-O current_version (Plugins Admin reads it).
target_link_options(nppRandomStringGenerator PRIVATE "-Wl,-current_version,${PROJECT_VERSION}")
set(PLUGIN_INSTALL_DIR "$ENV{HOME}/Library/Application Support/Nextpad++/plugins/nppRandomStringGenerator")
install(TARGETS nppRandomStringGenerator DESTINATION "${PLUGIN_INSTALL_DIR}")

# Engine unit tests (host-arch only, not part of the plugin)
add_executable(rsg_test EXCLUDE_FROM_ALL
    test/rsg_test.cpp
    src/RsgGenerator.cpp
    src/RsgSettings.cpp)
target_include_directories(rsg_test PRIVATE src)
