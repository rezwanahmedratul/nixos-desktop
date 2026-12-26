{
  lib,
  stdenv,
  makeWrapper,
  python3,
  dnsmasq,
  hostapd,
  iptables,
  iw,
  iproute2,
  systemd,
  networkmanager,
  coreutils,
}:
stdenv.mkDerivation {
  pname = "nixos-hotspot";
  version = "0.1.0";

  src = ./.;

  nativeBuildInputs = [makeWrapper];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    shareDir="$out/share/nixos-hotspot"
    mkdir -p "$out/bin" "$shareDir"

    cp hotspot_common.py hotspot_cli.py hotspot_daemon.py "$shareDir/"

    makeWrapper ${python3}/bin/python3 "$out/bin/nixos-hotspot" \
      --set PYTHONDONTWRITEBYTECODE 1 \
      --add-flags "$shareDir/hotspot_cli.py"

    makeWrapper ${python3}/bin/python3 "$out/bin/nixos-hotspotd" \
      --set PYTHONDONTWRITEBYTECODE 1 \
      --prefix PATH : "${lib.makeBinPath [
      coreutils
      dnsmasq
      hostapd
      iproute2
      iptables
      iw
      networkmanager
      systemd
    ]}" \
      --add-flags "$shareDir/hotspot_daemon.py"

    runHook postInstall
  '';

  meta = {
    description = "Concurrent P2P-GO Hotspot CLI and privileged controller daemon for nixos";
    mainProgram = "nixos-hotspot";
    platforms = lib.platforms.linux;
  };
}
