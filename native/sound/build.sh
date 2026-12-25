#!/bin/bash
# Builds the sound decoders that some devices lack: Dolby Digital (AC-3, E-AC-3), TrueHD, DTS, MPEG layers I to III, ALAC.
# FFmpeg does the work, under the LGPL 2.1 (no GPL nor nonfree part is switched on). What this makes is in app/src/main/jniLibs.
# To use your own FFmpeg, point FFMPEG at its source, run this again and rebuild the app.
#   ANDROID_NDK=…/ndk/27.1.12297006 native/sound/build.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$HERE/../../app/src/main/jniLibs"
NDK="${ANDROID_NDK:-$HOME/Library/Android/sdk/ndk/27.1.12297006}"
TOOLS="$(echo "$NDK"/toolchains/llvm/prebuilt/*/bin)"
WORK="${WORK:-$HERE/build}"
COMMIT=573f2b81ebd97da81def2ba762e81b0328547004 # 6.0.2, the branch Media3 recommends
FFMPEG="${FFMPEG:-$WORK/ffmpeg}"
API=24
DECODERS="mp3 ac3 eac3 truehd mlp dca alac"
JOBS="$(getconf _NPROCESSORS_ONLN)"
mkdir -p "$WORK"
if [ ! -d "$FFMPEG" ]; then
    git init -q "$FFMPEG"
    git -C "$FFMPEG" fetch -q --depth 1 https://github.com/FFmpeg/FFmpeg.git "$COMMIT"
    git -C "$FFMPEG" checkout -q FETCH_HEAD
fi

make_one() { # ABI, FFmpeg's name for it, the compiler's prefix, what is its own
    local abi=$1 arch=$2 target=$3; shift 3
    local dir="$WORK/$abi"
    rm -rf "$dir"; mkdir -p "$dir" "$OUT/$abi"; cd "$dir"
    local flags=(); for d in $DECODERS; do flags+=("--enable-decoder=$d"); done
    # The release 6.0 warns a lot with a recent clang: nothing of it matters here.
    "$FFMPEG/configure" --target-os=android --arch="$arch" --enable-cross-compile --cc="$TOOLS/$target$API-clang" --cxx="$TOOLS/$target$API-clang++" \
        --nm="$TOOLS/llvm-nm" --ar="$TOOLS/llvm-ar" --ranlib="$TOOLS/llvm-ranlib" --strip="$TOOLS/llvm-strip" \
        --enable-static --disable-shared --enable-pic --disable-everything --disable-doc --disable-programs --disable-debug --disable-avdevice --disable-avformat \
        --disable-swscale --disable-postproc --disable-avfilter --disable-network --disable-symver --disable-v4l2-m2m --disable-vulkan --enable-swresample \
        --extra-cflags="-w -ffunction-sections -fdata-sections" "$@" "${flags[@]}" > configure.log
    grep -q '^#define CONFIG_GPL 0' config.h && grep -q '^#define CONFIG_NONFREE 0' config.h
    make -s -j"$JOBS" libavcodec/libavcodec.a libavutil/libavutil.a libswresample/libswresample.a > make.log
    # 16 KB pages: Android 15 and later ask for them. Only what Java calls is seen from outside.
    "$TOOLS/$target$API-clang++" -shared -fPIC -Os -std=c++17 -w -fvisibility=hidden -static-libstdc++ -I"$FFMPEG" -I. "$HERE/ffmpeg_jni.cc" \
        libswresample/libswresample.a libavcodec/libavcodec.a libavutil/libavutil.a -llog -landroid -lm \
        -Wl,--gc-sections -Wl,-Bsymbolic -Wl,--exclude-libs,ALL -Wl,-z,max-page-size=16384 -Wl,-soname,libffmpegJNI.so -o "$OUT/$abi/libffmpegJNI.so"
    "$TOOLS/llvm-strip" "$OUT/$abi/libffmpegJNI.so"
    ls -l "$OUT/$abi/libffmpegJNI.so"
}
make_one arm64-v8a aarch64 aarch64-linux-android --cpu=armv8-a
make_one armeabi-v7a arm armv7a-linux-androideabi --cpu=armv7-a --extra-ldflags=-Wl,--fix-cortex-a8
make_one x86_64 x86_64 x86_64-linux-android --disable-x86asm --disable-inline-asm
