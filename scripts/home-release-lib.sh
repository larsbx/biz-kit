# Helpers for the gates that run homes from the `home` release (N1, N3).
# Sourced from the repository root after the caller has set `work` (a fresh
# directory) and defined `fail`.

export MIX_ENV=prod RELEASE_DISTRIBUTION=none

# Builds the release and unpacks it into $work/rel; sets `home` to its script.
build_home_release() {
  mix release home --overwrite >/dev/null
  mkdir "$work/rel"
  local tarballs=(_build/prod/home-*.tar.gz)
  [ "${#tarballs[@]}" = 1 ] || fail "expected one home tarball, found: ${tarballs[*]}"
  tar -xzf "${tarballs[0]}" -C "$work/rel"
  home="$work/rel/bin/home"
}

# Runs StorefrontHost.CLI.main with the given arguments in the release.
cli() { "$home" eval "StorefrontHost.CLI.main($(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:]))' "$@"))"; }
field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$1" "$2"; }
free_port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'; }
