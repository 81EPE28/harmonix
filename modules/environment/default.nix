{ pkgs, lib, ... }:
let
  harmonix-logo = pkgs.runCommand "harmonix-logo" { } ''
    install -Dm644 ${../../assets/harmonix-logo.svg} $out/share/icons/hicolor/scalable/apps/harmonix-logo.svg
  '';
in
{
  imports = [
    ./etc
    ./path
    ./shells
  ];

  config = {
    environment.systemPackages = [ harmonix-logo ];
    environment.etc."nsswitch.conf".text = ''
      # /etc/nsswitch.conf
      #
      # Example configuration of GNU Name Service Switch functionality.
      # If you have the `glibc-doc-reference' and `info' packages installed, try:
      # `info libc "Name Service Switch"' for information about this file.

      passwd:         files
      group:          files
      shadow:         files
      gshadow:        files

      hosts:          files dns
      networks:       files

      protocols:      db files
      services:       db files
      ethers:         db files
      rpc:            db files

      netgroup:       nis
    '';

    environment.etc.os-release.text = ''
      ANSI_COLOR="0;38;2;231;56;71"
      BUG_REPORT_URL="https://github.com/harmonix-community/harmonix/issues/"
      DEFAULT_HOSTNAME=harmonix
      HOME_URL="https://github.com/harmonix-community/harmonix/"
      ID=harmonix
      LOGO=harmonix-logo
      NAME=harmonix
      PRETTY_NAME="harmonix"
      VENDOR_NAME=harmonix
      VENDOR_URL="https://github.com/harmonix-community/harmonix/"
      VERSION="rolling"
      VERSION_ID="rolling"
    '';
  };
}
