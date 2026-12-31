#!/bin/zsh
# Builds libFlashSRC.dylib and packages it with mlx.metallib into dist/flashsr-mlx/
# (the two files must sit in the same directory; MLX finds the metallib next to the dylib).
# Needs Xcode and the Metal toolchain (xcodebuild -downloadComponent MetalToolchain).
set -euo pipefail
cd "${0:A:h}"
# swift build calls Xcode's `metal`, a stub when the Metal toolchain is a separate
# download; select the downloaded toolchain explicitly.
toolchain=$(xcodebuild -showComponent MetalToolchain 2>/dev/null | sed -n 's/^Toolchain Identifier: //p')
if [[ -n $toolchain ]]; then
  export TOOLCHAINS=$toolchain
fi
# Only the Swift Build engine compiles MLX's Metal shaders; the older native
# build system (the default before Xcode 27) leaves out default.metallib.
swift --version
# Apple Silicon only: the app runs FlashSR with MLX on arm64 Macs.
build=(swift build -c release --build-system swiftbuild --triple arm64-apple-macosx14.0)
$build --product FlashSRC
bin=$($build --show-bin-path)
out=dist/flashsr-mlx
rm -rf $out && mkdir -p $out
cp "$bin/libFlashSRC.dylib" $out/
# Some Xcode versions still build a universal binary; keep the arm64 slice.
if [[ $(lipo -archs $out/libFlashSRC.dylib) != arm64 ]]; then
  lipo -thin arm64 $out/libFlashSRC.dylib -output $out/libFlashSRC.dylib
fi
strip -x $out/libFlashSRC.dylib
codesign --force --sign - $out/libFlashSRC.dylib
metallib="$bin/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
if [[ ! -f $metallib ]]; then
  echo "error: $metallib was not built (Metal toolchain missing?)" >&2
  exit 1
fi
cp $metallib $out/mlx.metallib
lipo -archs $out/libFlashSRC.dylib
ls -l $out
