{
  description = "TTY-themed desktop rice";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    ly-lock = {
      url = "github:rugbedbugg/ly-lock/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      home-manager,
      ly-lock,
      ...
    }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };
      palette = import ./palette.nix;
      mpvTheme = import ./home/mpv-theme.nix { inherit palette; };
      nixosRice = {
        imports = [
          ly-lock.nixosModules.default
          ./nixos
        ];
        _module.args.palette = palette;
      };
      rice = {
        imports = [
          ./home
          ./home/options.nix
        ];
        _module.args.palette = palette;
      };
      fixture =
        extraModules:
        nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [
            home-manager.nixosModules.home-manager
            nixosRice
            ./examples/workstation.nix
            { home-manager.users.example.imports = [ rice ]; }
          ]
          ++ extraModules;
        };
      minimal = fixture [ ];
      themed = fixture [ ./examples/themed-apps.nix ];
    in
    {
      nixosModules.default = nixosRice;
      homeManagerModules.default = rice;
      lib.mkMpvHome =
        {
          pkgs,
          name ? "mpv-home",
          appId ? null,
          extraConfig ? "",
        }:
        pkgs.symlinkJoin {
          inherit name;
          paths = [
            (pkgs.writeTextDir "mpv.conf" (
              mpvTheme.config
              + nixpkgs.lib.optionalString (appId != null) ''
                wayland-app-id=${appId}
              ''
              + extraConfig
            ))
            (pkgs.writeTextDir "script-opts/osc.conf" mpvTheme.osc)
          ];
        };
      formatter.${system} = pkgs.nixfmt;
      checks.${system} = import ./checks {
        inherit pkgs minimal themed;
        host = minimal;
        home = minimal.config.home-manager.users.example;
      };
    };
}
