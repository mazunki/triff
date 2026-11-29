{
  description = "triff: three-way review and merge of files and directory trees";

  inputs = {
    zig-toolchain.url = "github:mazunki/nix-zig-toolchain";
    zig-vex = { url = "github:mazunki/zig-vex"; flake = false; };
  };

  outputs = { self, zig-toolchain, zig-vex }:
  let
    inherit (zig-toolchain) forAllSystems;
    inherit (zig-toolchain.lib) pkgsFor mkZigPackage mkZigShell;
  in
  {
    packages = forAllSystems (system: rec {
      triff = mkZigPackage {
        pkgs = pkgsFor system;
        zig = zig-toolchain.packages.${system}.zig;
        pname = "triff";
        src = ./.;
        zigArgs = "-Dcpu=baseline -Daliases";
        deps = { vex = zig-vex; };
        meta = {
          mainProgram = "tri";
          license = (pkgsFor system).lib.licenses.agpl3Only;
        };
      };
      default = triff;
    });

    devShells = forAllSystems (system: {
      default = mkZigShell { pkgs = pkgsFor system; };
    });
  };
}
