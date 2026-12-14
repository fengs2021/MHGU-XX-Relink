cmake_minimum_required(VERSION 3.5.0)
project(mhgu)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

if(DEFINED PACKAGE_FIND_FILE)
  include(${PACKAGE_FIND_FILE})
endif()

include_directories(${CMAKE_CURRENT_SOURCE_DIR})

# 核心运行时由构建脚本投放（不进 git）。两个候选位置都认：
#   entry/libs/arm64-v8a/   （hvigor 会把它打进 HAP 的 libs/，推荐）
#   <hap>/libs/arm64-v8a/   （历史上脚本里的 4 级路径写法）
# 只在文件存在时声明 IMPORTED 目标，壳才能脱离核心单独编（先验证 ArkTS + NAPI 边界）。
set(MHGU_CORE "")
foreach(candidate
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../libs/arm64-v8a/libmhgucore.so"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../../libs/arm64-v8a/libmhgucore.so")
  if(EXISTS "${candidate}")
    set(MHGU_CORE "${candidate}")
    break()
  endif()
endforeach()

if(MHGU_CORE)
  add_library(mhgucore SHARED IMPORTED)
  set_target_properties(mhgucore PROPERTIES IMPORTED_LOCATION "${MHGU_CORE}")
  message(STATUS "mhgucore <= ${MHGU_CORE}")
else()
  message(WARNING "libmhgucore.so 未投放，本次只产出 NAPI 壳 libmhgu.so")
endif()

# NAPI 模块名 mhgu（见 napi_init.cpp 的 nm_modname），产物 libmhgu.so。
add_library(mhgu SHARED napi_init.cpp)
target_link_libraries(mhgu PUBLIC libace_napi.z.so libhilog_ndk.z.so libdl.so)
if(TARGET mhgucore)
  target_link_libraries(mhgu PUBLIC mhgucore)
endif()
