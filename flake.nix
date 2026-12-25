{
  # The repository's ONE nixpkgs pin. Every image here (images/*) is a flake
  # that declares `inputs.nixpkgs`, and caos' flake-builder places this lock
  # beside it (`--lock:@=DEEP-DEPS/flake.lock`). Move the pin with caos'
  # flake-update tool on this directory, and every image follows.
  #
  # This flake has no outputs of its own: it exists to be locked.
  description = "caos-android: the nixpkgs pin for every image in this repository";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs = { self, nixpkgs }: { };
}
