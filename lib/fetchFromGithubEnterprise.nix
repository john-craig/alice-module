# fetchFromGithubEnterprise — fetch private source from a GitHub
# Enterprise host (github.ibm.com and friends) as a hash-pinned
# derivation, authenticated through the invoking user's gh CLI.
#
# The returned derivation is a fixed-output fetchzip equivalent: the
# repository content unpacked at the top level (GitHub's
# <owner>-<repo>-<sha> archive root stripped), pinned by the SRI sha256
# `hash`.
#
# Impurity contract: the first build needs the invoking user's gh
# authentication for `domain`'s host — the builder runs outside the
# build sandbox (`__noChroot`, which Nix permits only on fixed-output
# derivations) and resolves the invoking user's gh config from the real
# passwd entry.  Once fetched, the hash pins the content for any
# machine (or CI with a binary cache).  On multi-user Nix where builds
# run as nixbld*, pass `ghConfigDir` (e.g. "~/.config/gh" expanded) to
# point at the credentials explicitly.
#
# `gh` and `ghConfigDir` are overridable so hermetic flake checks can
# drive the exact same code with a mock gh and a local file:// fixture.

{ nixpkgs }:

{ domain
, owner
, repo
, rev
, hash
, pkgs ? import nixpkgs { system = builtins.currentSystem; }
, gh ? pkgs.gh
, ghConfigDir ? null
, name ? "${owner}-${repo}-${rev}"
}:

let
  lib = pkgs.lib;

  # Normalize the domain: accept scheme://host, a bare host, and
  # trailing slashes.  The host feeds the gh auth check, the netrc
  # machine line, and the fetch URL (${scheme}://${host}/api/v3/…).
  # A file:// domain (scheme + absolute path, empty host component) is
  # accepted so hermetic checks can stand a local fixture in for the
  # enterprise host.
  normalized =
    let
      trimmed = lib.removeSuffix "/" domain;
      m = builtins.match "([a-zA-Z][a-zA-Z0-9+.-]*)://(.*)" trimmed;
      scheme = if m == null then "https" else builtins.head m;
      rest = if m == null then trimmed else builtins.elemAt m 1;
    in
    { inherit scheme; host = rest; };

  url = "${normalized.scheme}://${normalized.host}/api/v3/repos/${owner}/${repo}/tarball/${rev}";

  # An empty hash is the one call-site mistake worth a dedicated
  # message: point at the pinning workflow instead of letting Nix fail
  # with a cryptic SRI parse error.
  hashValue =
    if hash == "" then throw ''
      fetchFromGithubEnterprise: `hash` must be a valid SRI sha256
      (e.g. "sha256-…"), got an empty string.  To pin a new source,
      pass a placeholder hash (nixpkgs lib.fakeHash), build once,
      read the `got: sha256-…` value from the hash-mismatch error,
      and pass that as `hash`.
    '' else hash;

  # The fetch pipeline as a standalone script, parameterized by
  # environment so flake checks can drive it directly with mock gh /
  # curl binaries (the derivation below runs it unchanged):
  #
  #   GHE_URL            tarball URL to fetch
  #   GHE_HOST           host for the gh auth check and netrc machine
  #   GHE_OUT            output directory for the unpacked source
  #   GHE_GH             gh command (default: gh, from PATH)
  #   GHE_GH_CONFIG_DIR  optional gh config dir (skips invoking-user
  #                      resolution; used by hermetic checks)
  #
  # curl, jq, tar, and coreutils are resolved from PATH.
  fetchScript = pkgs.writeShellScript "fetch-from-github-enterprise" ''
    set -euo pipefail

    gh_cmd=''${GHE_GH:-gh}

    # Locate gh's config: an explicit override wins (hermetic checks),
    # then an ambient GH_CONFIG_DIR, then the invoking user's real
    # home — no-chroot fixed-output builds run as the invoking user
    # with a sanitized HOME and no /usr/bin on PATH, so getent is
    # called by absolute path.  Failure to resolve is not fatal here;
    # gh's own error surfaces in step 1 if it matters.
    if [ -z "''${GH_CONFIG_DIR:-}" ]; then
      if [ -n "''${GHE_GH_CONFIG_DIR:-}" ]; then
        export GH_CONFIG_DIR="$GHE_GH_CONFIG_DIR"
      elif [ -x /usr/bin/getent ]; then
        ghe_user="$(id -un)"
        ghe_home="$(/usr/bin/getent passwd "$ghe_user" | cut -d: -f6)"
        if [ -n "$ghe_home" ] && [ -d "$ghe_home/.config/gh" ]; then
          export GH_CONFIG_DIR="$ghe_home/.config/gh"
        fi
      fi
    fi

    # 1) The domain's host must be an authenticated gh host — bail
    #    before any fetch if it is not.
    if ! ghe_auth_json="$("$gh_cmd" auth status --json hosts 2>/dev/null)" \
       || ! printf '%s' "$ghe_auth_json" \
            | jq -e --arg h "$GHE_HOST" \
                '(.hosts[$h]? // []) | map(select(.state == "success")) | length > 0' \
                > /dev/null; then
      echo "fetchFromGithubEnterprise: host '$GHE_HOST' is not an authenticated gh host." >&2
      echo "Log in first:  gh auth login --hostname $GHE_HOST" >&2
      exit 1
    fi

    # 2) Assemble the netrc credentials: login from gh api user,
    #    password from gh auth token — both for this host.
    ghe_login="$(GH_HOST="$GHE_HOST" "$gh_cmd" api user -q .login)" || {
      echo "fetchFromGithubEnterprise: gh api user failed for host '$GHE_HOST'." >&2
      exit 1
    }
    ghe_password="$("$gh_cmd" auth token --hostname "$GHE_HOST")" || {
      echo "fetchFromGithubEnterprise: gh auth token failed for host '$GHE_HOST'." >&2
      exit 1
    }

    # 3) Temporary netrc (mktemp → 0600, inside TMPDIR), removed by an
    #    exit trap — on success and failure alike — so the token only
    #    ever exists in the build's private temp dir.  It is never
    #    echoed and never becomes a store input.
    ghe_work="$(mktemp -d)"
    ghe_netrc="$(mktemp)"
    trap 'rm -rf "$ghe_work" "$ghe_netrc"' EXIT
    printf 'machine %s\nlogin %s\npassword %s\n' \
      "$GHE_HOST" "$ghe_login" "$ghe_password" > "$ghe_netrc"

    # 4) Fetch the API tarball with the netrc, unpack, strip the
    #    GitHub archive root, install.  The single root directory is
    #    renamed into place so member mtimes — and the root's own
    #    mtime — carry over byte-for-byte from the tarball, keeping
    #    the output hash deterministic.
    curl -sSfL --netrc-file "$ghe_netrc" -o "$ghe_work/src.tar.gz" "$GHE_URL"
    mkdir "$ghe_work/unpacked"
    tar -xzf "$ghe_work/src.tar.gz" -C "$ghe_work/unpacked"
    if [ -e "$GHE_OUT" ]; then
      echo "fetchFromGithubEnterprise: GHE_OUT already exists: $GHE_OUT" >&2
      exit 1
    fi
    ghe_entries="$(cd "$ghe_work/unpacked" && ls -A)"
    if [ -n "$ghe_entries" ] \
       && [ "$(printf '%s\n' "$ghe_entries" | wc -l)" -eq 1 ] \
       && [ -d "$ghe_work/unpacked/$ghe_entries" ]; then
      mv "$ghe_work/unpacked/$ghe_entries" "$GHE_OUT"
    else
      # Not a single-root archive (GitHub always produces one):
      # install the entries as-is.
      mkdir "$GHE_OUT"
      ( cd "$ghe_work/unpacked" && mv ./* "$GHE_OUT"/ )
    fi
  '';

in

pkgs.stdenv.mkDerivation {
  inherit name;

  # Fixed-output derivation: network use is permitted, and running
  # outside the build sandbox (as the invoking user, so the gh
  # credentials are reachable) is what Nix's __noChroot escape hatch
  # is for.  Nix allows it only on fixed-output derivations.
  __noChroot = true;

  nativeBuildInputs = [ gh pkgs.curl pkgs.jq pkgs.gnutar ];

  # stdenv points NIX_SSL_CERT_FILE at curl's hard-fail default
  # (/no-cert-file.crt); the patched curl honors its native variable.
  CURL_CA_BUNDLE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";

  # A source fetcher must not mutate what it fetched.
  dontFixup = true;

  outputHashAlgo = "sha256";
  outputHashMode = "recursive";
  outputHash = hashValue;

  passthru = {
    inherit fetchScript;
    url = url;
    host = normalized.host;
  };

  buildCommand = ''
    export GHE_URL='${url}'
    export GHE_HOST='${normalized.host}'
    export GHE_OUT="$out"
    ${lib.optionalString (ghConfigDir != null) "export GHE_GH_CONFIG_DIR='${ghConfigDir}'\n"}${fetchScript}
  '';
}
