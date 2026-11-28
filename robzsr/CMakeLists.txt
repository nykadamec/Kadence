# Robz Play super resolution module: AI upscaling with ncnn / Vulkan.
# The pipeline mirrors robzfg: CPU NV12/P010 in, CPU NV12/P010 out.

cmake_minimum_required(VERSION 3.16)

if(NOT DEFINED PROJECT_NAME)
	project(robzsr LANGUAGES C CXX)
endif()

option(ROBZSR_BUILD_LAB "Build the robzsr-lab measurement tool" OFF)

set(ROBZSR_NCNN_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../_deps/ncnn-install" CACHE PATH "ncnn install prefix (built with NCNN_VULKAN=ON)")
find_package(ncnn REQUIRED PATHS "${ROBZSR_NCNN_ROOT}/lib/cmake/ncnn" NO_DEFAULT_PATH)

add_library(robzsr STATIC src/super_resolution.cpp)
target_compile_features(robzsr PUBLIC cxx_std_17)
target_include_directories(robzsr PUBLIC include "${CMAKE_CURRENT_SOURCE_DIR}/../robzfg/include" "${ROBZSR_NCNN_ROOT}/include")
target_link_libraries(robzsr PUBLIC ncnn)
