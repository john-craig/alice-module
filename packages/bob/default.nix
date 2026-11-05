# packages/bob/default.nix
#
# @ibm/bob — the Bob Shell harness CLI.
#
# Bob (https://bob.ibm.com/) is the agent harness this repository's
# `workspace.bob.*` / `workspace.agent.*` (with `workspace.harnesses = [ "bob" ]`)
# options provision for: rules land in .bob/rules/, skills in .bob/skills/,
# and MCP servers in .bob/mcp.json.  Packaging the CLI lets flake checks
# verify — with the real Bob — that alice-deployed assets are registered.
#
# Packaging notes:
#   - The npm tarball ships prebuilt ESM JavaScript (dist/); there is no
#     build step and no shrinkwrap.  package.json must sit next to dist/
#     because it carries "type": "module" — node needs it to load bob.js
#     as ESM.
#   - The tarball contains no license file (package.json points at a
#     license.txt that is not published); Bob presents the IBM license
#     agreement at runtime (`bob --show-license`, `bob --accept-license`),
#     so the package is marked unfree.  The flake's nixpkgs imports set
#     allowUnfree = true.
#   - optionalDependencies (@vscode/ripgrep, @lydell/node-pty,
#     @officecli/officecli) are intentionally absent: Bob runs without them
#     and falls back to system tools where applicable.
#
{ lib, stdenv, fetchurl, makeWrapper, nodejs_22 }:

stdenv.mkDerivation (finalAttrs: {
  pname = "bob";
  version = "2.0.9";

  src = fetchurl {
    url = "https://registry.npmjs.org/@ibm/bob/-/bob-${finalAttrs.version}.tgz";
    hash = "sha512-o/au6XXaXynhl9ictqIkxwlBVOHg7v6Anvv67SufUvQGDb26qfUcktH/PiMhvQ0zn41bxspiw83QAGU6ERSdiw==";
  };

  sourceRoot = "package";

  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall

    install -Dm644 package.json "$out/lib/bob/package.json"
    cp -r dist "$out/lib/bob/dist"
    install -Dm644 README.md "$out/lib/bob/README.md"
    install -Dm644 ACP.md    "$out/lib/bob/ACP.md"

    mkdir -p "$out/bin"
    makeWrapper "${nodejs_22}/bin/node" "$out/bin/bob" \
      --add-flags "$out/lib/bob/dist/bob.js"

    runHook postInstall
  '';

  meta = {
    description = "IBM Bob Shell — the Bob AI coding assistant harness CLI";
    homepage = "https://bob.ibm.com/";
    license = lib.licenses.unfree;
    mainProgram = "bob";
    platforms = lib.platforms.unix;
  };
})
