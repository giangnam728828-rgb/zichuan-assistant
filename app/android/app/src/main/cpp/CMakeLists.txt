cmake_minimum_required(VERSION 3.22.1)

project(za_atomic_publish LANGUAGES CXX)

add_library(za_atomic_publish SHARED atomic_no_replace.cpp)

target_compile_features(za_atomic_publish PRIVATE cxx_std_17)
target_compile_options(za_atomic_publish PRIVATE -Wall -Wextra -Werror -fvisibility=hidden)

# Explicitly link only the default C/C++ runtime (no OpenSSL, no Bionic renameat2 wrapper).
