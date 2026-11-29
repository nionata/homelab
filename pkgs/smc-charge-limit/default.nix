{ lib, rustPlatform }:

rustPlatform.buildRustPackage {
  pname = "smc-charge-limit";
  version = (lib.importTOML ./Cargo.toml).package.version;

  # Only the crate, so editing this file doesn't rebuild it.
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./Cargo.toml
      ./Cargo.lock
      ./src
    ];
  };

  cargoLock.lockFile = ./Cargo.lock;

  meta = {
    description = "Read or set the battery charge limit (BCLM) on Intel Mac SMCs";
    homepage = "https://github.com/nionata/homelab";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "smc-charge-limit";
  };
}
