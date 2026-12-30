cmake_minimum_required(VERSION 3.21)
project(smew LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

find_package(Qt6 REQUIRED COMPONENTS Core Gui Network Qml Quick QuickControls2 DBus Test)

# Everything but main.cpp, shared by the app and the tests, so each source
# compiles once and a new file in src/ needs no line here.
file(GLOB smew_sources CONFIGURE_DEPENDS src/*.cpp src/*.h)
list(REMOVE_ITEM smew_sources ${CMAKE_SOURCE_DIR}/src/main.cpp)
add_library(smew_core STATIC ${smew_sources})
target_include_directories(smew_core PUBLIC src)
target_link_libraries(smew_core PUBLIC
  Qt6::Core Qt6::Gui Qt6::Network Qt6::Qml Qt6::Quick Qt6::QuickControls2 Qt6::DBus)
target_compile_options(smew_core PUBLIC -Wall -Wextra)

add_executable(smew src/main.cpp src/resources.qrc)
target_link_libraries(smew PRIVATE smew_core)

# The tests load the real Main.qml, so they carry the resources too.
enable_testing()
add_executable(smew_tests tests/smew_tests.cpp src/resources.qrc)
target_link_libraries(smew_tests PRIVATE smew_core Qt6::Test)
add_test(NAME smew_tests COMMAND smew_tests)
set_tests_properties(smew_tests PROPERTIES ENVIRONMENT QT_QPA_PLATFORM=offscreen)

# `cmake --install build --prefix ~/.local` puts the app in the launcher
# before it is packaged; a package installs the same files under /usr.
include(GNUInstallDirs)
# The mail helper is written in Blood and built by itself: see README.md.
# It reads its instructions for Claude from beside itself.
install(PROGRAMS link/smew-link DESTINATION lib/smew)
# A computer that gets its page from a Mac has no use for the helper but its agents.
install(PROGRAMS helper/smewmail DESTINATION lib/smew OPTIONAL)
install(FILES helper/sorter.txt helper/sorter.json helper/writer.txt helper/writer.json helper/starter.txt helper/starter.json DESTINATION lib/smew)
install(TARGETS smew RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(FILES share/smew.desktop DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)
install(FILES share/smew.svg DESTINATION ${CMAKE_INSTALL_DATADIR}/icons/hicolor/scalable/apps)
install(FILES LICENSE DESTINATION ${CMAKE_INSTALL_DATADIR}/licenses/smew)
