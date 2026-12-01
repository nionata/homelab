# Chromium that falls back to OpenGL ES 2.0 when ES 3.0 isn't available, like
# Raspberry Pi OS's build. Without it, GLES2-only GPUs (the Pi 3's vc4) get
# software rendering. See gles2-fallback.patch.
#
# The wrapper builds the browser through its own callPackage scope, so the
# patch goes in by swapping mkChromiumDerivation in that scope. The wrapper
# and its sandbox output then both point at the patched browser.
#
# This is a full Chromium source build, not a cache hit.

{ chromium, newScope }:

chromium.override {
  newScope =
    scope:
    newScope (
      scope
      // {
        mkChromiumDerivation =
          buildFun:
          (scope.mkChromiumDerivation buildFun).overrideAttrs (old: {
            patches = old.patches ++ [ ./gles2-fallback.patch ];
          });
      }
    );
}
