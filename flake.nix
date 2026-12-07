# SPDX-License-Identifier: AGPL-3.0-or-later
{
  description = "AnkiBlock: build environment";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    # The dev shells, formatter and pinned toolchains of every AnkiQuest
    # repository.
    ankiquest-dev = {
      url = "github:AnkiQuest/Infra";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = {
    self,
    nixpkgs,
    ankiquest-dev,
  }: let
    forAllSystems = nixpkgs.lib.genAttrs ankiquest-dev.lib.systems;
  in {
    inherit (ankiquest-dev) formatter;

    # AnkiQuest/Infra's flutter shell: Flutter, JBR 21 and the Android SDK.
    # Run Flutter in it: nix develop -c flutter test
    devShells = forAllSystems (system: {
      default = ankiquest-dev.devShells.${system}.flutter;
    });

    checks = forAllSystems (system: {
      format = ankiquest-dev.lib.formatCheck nixpkgs.legacyPackages.${system} self;
    });
  };
}
