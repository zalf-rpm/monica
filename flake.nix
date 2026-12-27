{
  description = "MONICA, the agro-ecosystem model";

  # Odin entwickelt sich schnell -> bei Bedarf auf "nixpkgs-unstable" umstellen
  inputs.nixpkgs.url = "nixpkgs";

  # The Cap'n Proto shim (src/support/capnp) and its schemas are git
  # submodules; without this a flake's source copy has them as empty dirs.
  inputs.self.submodules = true;

  outputs =
    { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      lib = pkgs.lib;

      # Shared with tools/odinw.py (the pixi build), so both pin the same
      # Odin compiler, zeromq and Cap'n Proto.
      versions = builtins.fromJSON (builtins.readFile ./versions.json);

      # The exact release odinw.py bootstraps (same asset, same SHA256), not
      # nixpkgs' odin, which is a different nightly. The Linux release binary
      # is statically linked, so it needs no patchelf.
      odin = pkgs.stdenvNoCC.mkDerivation {
        pname = "odin";
        version = versions.odin.tag;
        src = pkgs.fetchurl {
          url = "https://github.com/odin-lang/Odin/releases/download/${versions.odin.tag}/odin-linux-amd64-${versions.odin.tag}${versions.odin.asset_suffix or ""}.tar.gz";
          sha256 = versions.odin.sha256.linux;
        };
        nativeBuildInputs = [ pkgs.makeWrapper ];
        installPhase = ''
          mkdir -p $out/share $out/bin
          cp -r . $out/share/odin
          makeWrapper $out/share/odin/odin $out/bin/odin --set-default ODIN_ROOT $out/share/odin
        '';
      };

      # The version the vcpkg baseline (pixi build) resolves to. When nixpkgs
      # ships exactly that, use its package as is (prebuilt in the binary
      # cache); otherwise rebuild nixpkgs' recipe from the pinned source.
      capnproto =
        if pkgs.capnproto.version == versions.capnproto.version then
          pkgs.capnproto
        else
          pkgs.capnproto.overrideAttrs (old: {
            version = versions.capnproto.version;
            src = pkgs.fetchFromGitHub {
              owner = "capnproto";
              repo = "capnproto";
              rev = "v${versions.capnproto.version}";
              hash = versions.capnproto.nix_src_hash;
            };
            # nixpkgs' patches are for its own version and may not apply to
            # another; the one it has today only matters on musl.
            patches = [ ];
          });

      zeromq =
        assert lib.assertMsg (pkgs.zeromq.version == versions.zeromq)
          "nixpkgs zeromq is ${pkgs.zeromq.version}, versions.json pins ${versions.zeromq}";
        pkgs.zeromq;

      # Everything below builds with clang, like Cap'n Proto itself (see the
      # nixpkgs recipe: gcc miscompiles its coroutines) and like Odin links.
      capnp-shim = pkgs.clangStdenv.mkDerivation {
        pname = "mas-capnp-dynamic-shim";
        version = versions.capnproto.version;
        src = ./src/support/capnp/shim_dynamic;
        nativeBuildInputs = [
          pkgs.cmake
          pkgs.ninja
        ];
        buildInputs = [ capnproto ];
        # The CMake project has no install() rules.
        installPhase = ''
          install -Dm755 libmas_capnp_dynamic_shim.so -t $out/lib
        '';
      };

      # CORE-MATH, which every transcendental call in the port goes through
      # (docs/CONVENTIONS.md §1). mas_cpp_misc's own CMakeLists.txt, so the
      # flags (-ffp-contract=off, FMA) are exactly the C++ build's.
      cr-math = pkgs.clangStdenv.mkDerivation {
        pname = "cr-math";
        version = "mas_cpp_misc";
        src = ./vendor/mas_cpp_misc/cr_math;
        nativeBuildInputs = [
          pkgs.cmake
          pkgs.ninja
        ];
        cmakeFlags = [ (lib.cmakeBool "CMAKE_POSITION_INDEPENDENT_CODE" true) ];
        # The CMake project has no install() rules.
        installPhase = ''
          install -Dm644 libcr_math_lib.a -t $out/lib
        '';
      };

      monica = pkgs.clangStdenv.mkDerivation {
        pname = "monica";
        version = self.shortRev or self.dirtyShortRev or "dev";
        # only the Odin packages: changes to docs, tests or examples don't
        # rebuild it (cr_math comes from the cr-math package above)
        src = lib.fileset.toSource {
          root = ./.;
          fileset = ./src;
        };
        nativeBuildInputs = [
          odin
          pkgs.makeWrapper
        ];
        # Odin links via the cc-wrapped `clang`, which adds -L and an rpath for
        # each of these - no -extra-linker-flags needed, unlike odinw.py.
        buildInputs = [
          zeromq
          capnp-shim
          cr-math
        ];
        buildPhase = ''
          runHook preBuild
          export HOME=$TMPDIR
          mkdir -p build
          # -o:speed, like `odinw.py build`: same results as unoptimized
          # (docs/performance.md O1), checked against the C++ in CI.
          for t in monica-run monica-zmq-server monica-zmq-proxy monica-capnp-server monica-capnp-fbp-component monica-module; do
            odin build src/cmd/$t -o:speed -out:build/$t
          done
          # the AMEI modules as a plugin library (docs/module-plugins.md)
          odin build src/plugins/amei -build-mode:shared -o:speed -out:build/amei.so
          runHook postBuild
        '';
        installPhase = ''
          runHook preInstall
          install -Dm755 build/monica-* -t $out/bin
          install -Dm755 build/amei.so -t $out/lib/monica/plugins
          # the Cap'n Proto schemas are built into the binaries
          # (src/support/capnp/odin/zalfmas_schemas) - nothing to install
          # the AMEI plugin for every run, as when its modules were built in
          for t in $out/bin/monica-*; do
            wrapProgram $t --set-default MONICA_MODULE_PLUGINS $out/lib/monica/plugins/amei.so
          done
          runHook postInstall
        '';
      };
    in
    {
      packages.${system} = {
        inherit
          odin
          capnproto
          capnp-shim
          cr-math
          monica
          ;
        default = monica;
      };

      # For the pixi build (pixi.toml), which brings its own clang, python
      # and zeromq; this shell supplies what pixi doesn't: cmake/ninja and a C++
      # compiler for vcpkg's source build of Cap'n Proto, plus editor tooling.
      # clangStdenv: clang/clang++ als Standard-Compiler in der Shell
      devShells.${system}.default = pkgs.mkShell.override { stdenv = pkgs.clangStdenv; } {
        packages = with pkgs; [
          # Odin, same version as odinw.py's
          odin
          ols
          # C++
          cmake
          ninja
          pkg-config
          clang-tools # clangd, clang-format
          gdb
          lldb
        ];
        shellHook = ''
          export VCPKG_ROOT="''${VCPKG_ROOT:-$HOME/GitHub/vcpkg}"
        '';
      };
    };
}
