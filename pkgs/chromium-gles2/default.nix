# Raspberry Pi OS's prebuilt arm64 Chromium, repackaged for Nix.
#
# Upstream Chromium (M146+) drops to software rendering when it can't get an
# OpenGL ES 3.0 context. The Pi 3's vc4 driver only offers ES 2.0. Raspberry
# Pi's build carries a patch that restores the ES 2.0 fallback
# (debian/patches/rpi/0019-gl-Disable-FallbackToSWIfGLES3NotSupported.patch).
# Patching nixpkgs' Chromium means a multi-hour source build, so this reuses
# their binary instead.
#
# To update, pick a newer version from the pool and update both hashes.
# https://archive.raspberrypi.com/debian/pool/main/c/chromium/

{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  makeWrapper,
  alsa-lib,
  at-spi2-core,
  cairo,
  cups,
  dav1d,
  dbus,
  double-conversion,
  expat,
  flac,
  fontconfig,
  freetype,
  glib,
  harfbuzz,
  lcms2,
  libglvnd,
  libgbm,
  libjpeg,
  libopus,
  libpulseaudio,
  libx11,
  libxcb,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxkbcommon,
  libxrandr,
  linuxPackages,
  minizip,
  nspr,
  nss,
  openh264,
  openjpeg,
  pango,
  systemd,
  zlib,
  zstd,
}:

let
  version = "156.0.8078.114";
  debVersion = "${version}-1~deb13u1+rpt1";
  fetchDeb =
    name: hash:
    fetchurl {
      url = "https://archive.raspberrypi.com/debian/pool/main/c/chromium/${name}_${debVersion}_arm64.deb";
      inherit hash;
    };
in
stdenv.mkDerivation {
  pname = "chromium-gles2";
  inherit version;

  srcs = [
    (fetchDeb "chromium" "sha256-KJhHw2tQ0fusHx9rdJrJzCfn6iJcSUA5zoxvcYVlRC8=")
    (fetchDeb "chromium-common" "sha256-ycy7CkKuW4MZOlYK6OhLxB5Tw+LgIl5o4wwEsrwW0To=")
  ];

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    alsa-lib
    at-spi2-core
    cairo
    cups
    dav1d
    dbus
    double-conversion
    expat
    flac
    fontconfig
    freetype
    glib
    harfbuzz
    lcms2
    libgbm
    libjpeg
    libopus
    libpulseaudio
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxkbcommon
    libxrandr
    # Only the small NV-CONTROL client library, not the NVIDIA driver
    linuxPackages.nvidia_x11.settings.libXNVCtrl
    minizip
    nspr
    nss
    openh264
    openjpeg
    pango
    systemd
    zlib
    zstd
    stdenv.cc.cc.lib
  ];

  # ANGLE dlopens libEGL.so.1, so it isn't in any NEEDED list. autoPatchelf
  # adds these to every binary's RUNPATH anyway.
  runtimeDependencies = [ libglvnd ];

  unpackPhase = ''
    runHook preUnpack
    for src in $srcs; do
      dpkg-deb -x "$src" .
    done
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out/libexec
    cp -a usr/lib/chromium $out/libexec/

    # Debian names OpenH264 2.6 .so.8, nixpkgs names it .so.7. It's only
    # used for WebRTC H.264 encoding.
    patchelf --replace-needed libopenh264.so.8 libopenh264.so.7 $out/libexec/chromium/chromium

    # --use-angle=gles matches Raspberry Pi OS's launcher.
    makeWrapper $out/libexec/chromium/chromium $out/bin/chromium \
      --add-flags --use-angle=gles
    runHook postInstall
  '';

  meta = {
    description = "Raspberry Pi OS's Chromium build, which keeps the OpenGL ES 2.0 fallback";
    homepage = "https://archive.raspberrypi.com/debian/pool/main/c/chromium/";
    license = lib.licenses.bsd3;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "aarch64-linux" ];
    mainProgram = "chromium";
  };
}
