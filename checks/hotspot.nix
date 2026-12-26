{
  lib,
  pkgs,
  self,
}:
pkgs.runCommand "hotspot-contract" {
  nativeBuildInputs = [pkgs.python3];
} ''
  set -euo pipefail
  export PYTHONDONTWRITEBYTECODE=1
  export HOTSPOT_SRC=${self}/pkgs/nixos-hotspot
  export HOTSPOT_TEST_DIR=$(mktemp -d)
  trap 'rm -rf "$HOTSPOT_TEST_DIR"' EXIT
  python3 -m unittest discover -s ${self}/checks/hotspot -p 'test_*.py' -v
  touch $out
''
