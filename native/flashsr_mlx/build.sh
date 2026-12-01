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
swift build -c release --product FlashSRC
bin=$(swift build -c release --show-bin-path)
out=dist/flashsr-mlx
rm -rf $out && mkdir -p $out
cp "$bin/libFlashSRC.dylib" $out/
strip -x $out/libFlashSRC.dylib
codesign --force --sign - $out/libFlashSRC.dylib
cp "$bin/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib" $out/mlx.metallib
ls -l $out
