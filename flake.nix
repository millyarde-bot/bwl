{
  description = "bwl: pure-Blood Wayland protocol and compositor library";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    {
      self,
      nixpkgs,
      ...
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      bloodVersion = "0.0.28";
      bloodCommit = "c3b7430d145ebedb7248e0b92a86780d14c8c211";
      bloodArchives = {
        x86_64-linux = {
          target = "linux-x86_64";
          sha256 = "6722f48ec0407017595c0539682077132385607710f1657e3766884a6483365b";
        };
        aarch64-linux = {
          target = "linux-arm64";
          sha256 = "657610f36a2c0b04148a651f2f1308f58ef304e11f2991a4b7e0ad2207db1bce";
        };
      };
      mkBlood =
        pkgs: system:
        let
          archive = bloodArchives.${system};
          clang = pkgs.llvmPackages.clang.override { inherit (pkgs.llvmPackages) bintools; };
          wrapperFlags = [
            "--set-default"
            "BLOOD_CC"
            "${pkgs.lib.getExe clang}"
            "--prefix"
            "PATH"
            ":"
            "${pkgs.lib.makeBinPath [ clang clang.bintools ]}"
          ];
        in
        pkgs.stdenvNoCC.mkDerivation {
          pname = "blood";
          version = bloodVersion;
          src = pkgs.fetchurl {
            url = "https://github.com/anomalyco/blood/releases/download/v${bloodVersion}/blood-${bloodVersion}-${archive.target}.tar.gz";
            inherit (archive) sha256;
          };
          sourceRoot = ".";
          nativeBuildInputs = [
            pkgs.makeBinaryWrapper
            pkgs.patchelf
          ];
          dontConfigure = true;
          dontBuild = true;
          installPhase = ''
            runHook preInstall
            mkdir -p "$out/lib/blood" "$out/bin"
            cp -R blood std-store "$out/lib/blood/"
            for extra in blood-dev share LICENSE THIRD-PARTY-NOTICES.md UNICODE-LICENSE.txt README.md; do
              if [ -e "$extra" ]; then
                cp -R "$extra" "$out/lib/blood/"
              fi
            done
            chmod 755 "$out/lib/blood/blood"
            patchelf --set-interpreter "${clang.bintools.dynamicLinker}" "$out/lib/blood/blood"
            makeWrapper "$out/lib/blood/blood" "$out/bin/blood" ${pkgs.lib.escapeShellArgs wrapperFlags}
            if [ -e "$out/lib/blood/blood-dev" ]; then
              chmod 755 "$out/lib/blood/blood-dev"
              patchelf --set-interpreter "${clang.bintools.dynamicLinker}" "$out/lib/blood/blood-dev"
              makeWrapper "$out/lib/blood/blood-dev" "$out/bin/blood-dev" ${pkgs.lib.escapeShellArgs wrapperFlags}
            fi
            runHook postInstall
          '';
          dontFixup = true;
          doInstallCheck = true;
          nativeInstallCheckInputs = [ pkgs.versionCheckHook ];
          passthru = {
            commit = bloodCommit;
          };
          meta = {
            description = "Blood programming language compiler (pinned v${bloodVersion})";
            homepage = "https://blood-lang.org";
            license = pkgs.lib.licenses.mit;
            mainProgram = "blood";
          };
        };
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
          blood = mkBlood pkgs system;
        in
        {
          inherit blood;
          default = blood;
        }
      );

      devShells = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
          blood = mkBlood pkgs system;
        in
        {
          default = pkgs.mkShellNoCC {
            hardeningDisable = [ "fortify" ];
            packages = [
              blood
              pkgs.clang
              pkgs.pkg-config
              pkgs.wayland
              pkgs.wayland-scanner
              pkgs.wayland-protocols
              pkgs.wlr-protocols
              pkgs.wayland-utils
              pkgs.foot
              pkgs.grim
            ];

            BWL_BLOOD_VERSION = bloodVersion;
            BWL_BLOOD_COMMIT = bloodCommit;
            BWL_WAYLAND_XML = "${pkgs.wayland-scanner}/share/wayland/wayland.xml";
            BWL_WAYLAND_PROTOCOLS_DIR = "${pkgs.wayland-protocols}/share/wayland-protocols";
            BWL_WLR_PROTOCOLS_DIR = "${pkgs.wlr-protocols}/share/wlr-protocols";
            BWL_VIRTUAL_KEYBOARD_XML = "${pkgs.wlroots.src}/protocol/virtual-keyboard-unstable-v1.xml";
          };
        }
      );
    };
}
