{
  description = "Any-Sync NixOS flake";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";
    nixpkgs-darwin.url = "github:nixos/nixpkgs/nixpkgs-26.05-darwin";
  };

  outputs =
    {
      self,
      nixpkgs,
      nixpkgs-darwin,
      ...
    }:
    let
      # System types to support.
      supportedSystems = [
        "x86_64-linux"
        "x86_64-darwin"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      # Helper function to generate an attrset '{ x86_64-linux = f "x86_64-linux"; ... }'.
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;

      # Import consolidated overlays and packages
      localOverlays = import ./overlays;
      localPackages = import ./pkgs;
      localModules = import ./nixos/modules;

      # Define the overlay by merging all overlay components
      overlay = final: prev: (localOverlays final prev) // (localPackages final prev);

      # Get overlay package names via fake-evaluation (lazy evaluation allows this)
      # We use a dummy overlay context - since we only evaluate keys, the RHS is never forced
      packageNames = builtins.attrNames (overlay null null);

      expectedSystems = [
        "aarch64-darwin"
        "aarch64-linux"
        "x86_64-darwin"
        "x86_64-linux"
      ];
      expectedNixpkgsPaths = {
        aarch64-darwin = nixpkgs;
        aarch64-linux = nixpkgs;
        x86_64-darwin = nixpkgs-darwin;
        x86_64-linux = nixpkgs;
      };
      nixpkgsInputs = {
        aarch64-darwin = nixpkgs;
        aarch64-linux = nixpkgs;
        x86_64-darwin = nixpkgs-darwin;
        x86_64-linux = nixpkgs;
      };
      requiredPackages = [
        "any-sync-tools"
        "any-sync-node"
        "any-sync-coordinator"
        "any-sync-consensus"
        "any-sync-filenode"
      ];

      # Nixpkgs instantiated for supported system types.
      nixpkgsFor = forAllSystems (
        system:
        import nixpkgsInputs.${system} {
          inherit system;
          overlays = [ overlay ];
          config = {
            allowUnfree = true;
            allowUnfreePredicate = _: true;
          };
        }
      );
    in
    {
      inherit overlay;
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgsFor.${system};
          allPackages = nixpkgs.lib.genAttrs packageNames (name: pkgs.${name});
        in
        nixpkgs.lib.filterAttrs (
          _: package:
          nixpkgs.lib.meta.availableOn { inherit system; } package && !(package.meta.broken or false)
        ) allPackages
      );

      checks =
        let
          generatedChecks = forAllSystems (
            system:
            let
              pkgs = nixpkgsFor.${system};
            in
            {
              anytype-cli = pkgs.anytype-cli;
              any-sync-test = pkgs.callPackage ./nixos/tests/any-sync-test.nix {
                inherit pkgs;
                nixosModules = localModules;
              };
            }
          );
        in
        generatedChecks
        // {
          x86_64-linux = (generatedChecks.x86_64-linux or { }) // {
            package-system-contract =
              if
                builtins.attrNames self.packages != expectedSystems
                || builtins.attrNames nixpkgsFor != expectedSystems
              then
                throw "package-system-contract: system-key mismatch"
              else if
                !(builtins.all (
                  system: toString nixpkgsFor.${system}.path == toString expectedNixpkgsPaths.${system}
                ) expectedSystems)
              then
                throw "package-system-contract: input-path mismatch"
              else if
                !(builtins.all (
                  system: builtins.all (name: builtins.hasAttr name self.packages.${system}) requiredPackages
                ) expectedSystems)
              then
                throw "package-system-contract: missing package"
              else
                nixpkgsFor.x86_64-linux.runCommand "package-system-contract" { } "touch $out";
          };
        };

      nixosModules = localModules;

      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgsFor.${system};
        in
        {
          default = pkgs.mkShell {
            nativeBuildInputs = with pkgs; [
              nixfmt
              nixd
            ];
          };
        }
      );
    };
}
