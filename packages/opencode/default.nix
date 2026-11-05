# packages/opencode/default.nix
#
# opencode — the OpenCode harness CLI (opencode-ai), v1 npm line (1.19.5).
#
# OpenCode (https://opencode.ai/) is the agent harness this repository's
# `workspace.opencode.*` / `workspace.agent.*` (with
# `workspace.harnesses = [ "opencode" ]`) options provision for: rules land
# in .opencode/rule/ (each referenced from the generated
# .opencode/opencode.json's `instructions` array), skills in
# .opencode/skills/, and MCP servers in .opencode/opencode.json's `mcp`
# object.  Packaging the CLI lets flake checks verify — with the real
# OpenCode — that alice-deployed assets are registered.
#
# Packaging notes:
#   - The `opencode-linux-x64` npm tarball ships a single Bun-compiled
#     x86_64-linux ELF.  It is installed byte-for-byte UNMODIFIED: every
#     stdenv fixup that rewrites the ELF (strip, patchELF, RPATH-shrink)
#     silently corrupts the Bun payload — the binary degrades to a
#     launcher that reports version 1.4.4 and cannot find its scripts
#     (`error: Script not found "mcp"`).  Hence dontStrip/dontPatchELF,
#     and invocation through the nix glibc loader, which bypasses the
#     embedded /lib64 interpreter path without touching the file.
#   - v1 (1.19.5) is the npm-published line.  OpenCode v2 is not on npm
#     and depends on a background service, which would break hermetic
#     checks; the config contract alice renders (`mcp` key,
#     `instructions` array, `.opencode/opencode.json` placement) is
#     shared via the live schema.
#   - The platform tarball ships no license file; meta.license is MIT per
#     opencode-ai's package metadata, and the LICENSE text is installed
#     from the main opencode-ai tarball as documentation.
#   - x86_64-linux only — the flake exposes this package on that single
#     system.
#
{ lib, stdenv, fetchurl, makeWrapper, glibc }:

stdenv.mkDerivation (finalAttrs: {
  pname = "opencode";
  version = "1.19.5";

  src = fetchurl {
    url = "https://registry.npmjs.org/opencode-linux-x64/-/opencode-linux-x64-${finalAttrs.version}.tgz";
    hash = "sha512-i1qh7VooLGML9xX6ud93y0JA8j/1aPeDYRKjsmYXrJX1TjIWHgBBMkEbEJPZthpWbsJg//XfBgR6Kb7+NPaJiQ==";
  };

  # The main opencode-ai tarball carries the LICENSE the platform tarball
  # omits (MIT).
  licenseSrc = fetchurl {
    url = "https://registry.npmjs.org/opencode-ai/-/opencode-ai-${finalAttrs.version}.tgz";
    hash = "sha512-tEqMvQahfhdDj8vceYpXtoIrvjPXm5XRfetWnPN5YISueU7adNx9JcUA3zZ+2GKuDVgDpGdQe1ZLtCZDjqodvA==";
  };

  sourceRoot = "package";

  nativeBuildInputs = [ makeWrapper ];

  # Keep every stdenv fixup hook from mutating the Bun-compiled ELF (see
  # the header note).
  dontStrip = true;
  dontPatchELF = true;

  installPhase = ''
    runHook preInstall

    # The ELF is installed unmodified.
    install -Dm755 bin/opencode "$out/libexec/opencode/opencode"

    # Invoke it through the nix glibc loader: the loader replaces the
    # embedded /lib64 interpreter path at invocation time, and
    # --library-path supplies the dynamic libraries.
    makeWrapper "${glibc}/lib64/ld-linux-x86-64.so.2" "$out/bin/opencode" \
      --add-flags "--library-path ${glibc}/lib" \
      --add-flags "$out/libexec/opencode/opencode"

    tar -xzf "$licenseSrc" package/LICENSE
    install -Dm644 package/LICENSE "$out/share/doc/opencode/LICENSE"

    runHook postInstall
  '';

  meta = {
    description = "OpenCode — the open-source AI coding agent harness CLI";
    homepage = "https://opencode.ai/";
    license = lib.licenses.mit;
    mainProgram = "opencode";
    platforms = [ "x86_64-linux" ];
  };
})
