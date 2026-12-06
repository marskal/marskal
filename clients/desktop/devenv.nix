{ pkgs, lib, ... }:
{
  # The desktop capture widget (ADR 0036).
  # nixpkgs' Rust, and the Tauri CLI. It ships as a Cargo subcommand only:
  # `cargo tauri dev`, not `tauri dev`.
  languages.rust.enable = true;

  # On Linux, Tauri links GTK and WebKitGTK; the tray links libappindicator,
  # and the menus libxdo. macOS uses the system frameworks.
  packages = [
    pkgs.cargo-tauri
  ]
  ++ lib.optionals pkgs.stdenv.isLinux [
    pkgs.pkg-config
    pkgs.gtk3
    pkgs.webkitgtk_4_1
    pkgs.libsoup_3
    pkgs.librsvg
    pkgs.libayatana-appindicator
    pkgs.xdotool
    pkgs.openssl
  ];

  # libappindicator is opened at run time, not linked.
  env.LD_LIBRARY_PATH = lib.optionalString pkgs.stdenv.isLinux (
    lib.makeLibraryPath [ pkgs.libayatana-appindicator ]
  );

  # Point sign-in at the local web app (web/, `devenv up`), not the server
  # you use day to day. The config file's server wins when this is unset.
  env.MARSKAL_SERVER = "http://marskal.localhost:8275";
}
