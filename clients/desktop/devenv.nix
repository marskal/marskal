{ pkgs, ... }:
{
  # The desktop capture widget (ADR 0036).
  # nixpkgs' Rust, and the Tauri CLI (`cargo tauri dev`).
  languages.rust.enable = true;

  packages = [ pkgs.cargo-tauri ];

  # Point sign-in at the local web app (web/, `devenv up`), not the server
  # you use day to day. The config file's server wins when this is unset.
  env.MARSKAL_SERVER = "http://marskal.localhost:8275";
}
