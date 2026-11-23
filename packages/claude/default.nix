# packages/claude/default.nix
#
# claude — the Claude Code harness CLI (Anthropic), 2.1.318.
#
# Claude Code is the agent harness this repository's `workspace.claude.*` /
# `workspace.agent.*` (with `workspace.harnesses = [ "claude" ]`) options
# provision for: rules land in .claude/rules/, skills in .claude/skills/,
# and MCP servers in the .mcp.json at the workspace root.  Packaging the
# CLI lets flake checks verify — with the real Claude Code — that
# alice-deployed assets are registered.
#
# Packaging notes:
#   - The main `@anthropic-ai/claude-code` npm package is an install.cjs
#     stub; the platform package `@anthropic-ai/claude-code-linux-x64`
#     carries the real binary (plus LICENSE.md) and is what is fetched
#     here.
#   - The tarball ships a single Bun-compiled x86_64-linux ELF.  It is
#     installed byte-for-byte UNMODIFIED: like opencode, every stdenv
#     fixup that rewrites the ELF (strip, patchELF, RPATH-shrink)
#     silently corrupts the Bun payload.  Hence dontStrip/dontPatchELF,
#     and invocation through the nix glibc loader, which bypasses the
#     embedded interpreter path without touching the file.
#   - Unfree: the tarball's LICENSE.md is "© Anthropic PBC. All rights
#     reserved."  The flake's nixpkgs imports already allow unfree
#     (the bob package set the precedent), so flake checks are
#     unaffected.
#   - x86_64-linux only — the flake exposes this package on that single
#     system.
#
{ lib, stdenv, fetchurl, makeWrapper, glibc }:

stdenv.mkDerivation (finalAttrs: {
  pname = "claude";
  version = "2.1.318";

  src = fetchurl {
    url = "https://registry.npmjs.org/@anthropic-ai/claude-code-linux-x64/-/claude-code-linux-x64-${finalAttrs.version}.tgz";
    hash = "sha512-GX+7CUng2R5f7SsA2w0LaXlH2f62fRCFD/Z2SUexoeH3B0KfulKQt5DtY9NeD2Yp3VEBz6/k/xWSbGPUi6NV2A==";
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
    install -Dm755 claude "$out/libexec/claude/claude"

    # Invoke it through the nix glibc loader: the loader replaces the
    # embedded interpreter path at invocation time, and --library-path
    # supplies the dynamic libraries.
    makeWrapper "${glibc}/lib64/ld-linux-x86-64.so.2" "$out/bin/claude" \
      --add-flags "--library-path ${glibc}/lib" \
      --add-flags "$out/libexec/claude/claude"

    # The platform tarball carries the license the stub package's
    # metadata only names.
    install -Dm644 LICENSE.md "$out/share/doc/claude/LICENSE.md"

    runHook postInstall
  '';

  meta = {
    description = "Claude Code — Anthropic's agentic coding tool CLI";
    homepage = "https://github.com/anthropics/claude-code";
    license = lib.licenses.unfree;
    mainProgram = "claude";
    platforms = [ "x86_64-linux" ];
  };
})
