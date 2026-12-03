# Prebuilt oh-my-pi (`omp`) release binary, patched for NixOS.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeBinaryWrapper,
}:
let
  version = "19.4.2";
  arch = {
    x86_64-linux = {
      suffix = "linux-x64";
      hash = "sha256-XsDfOVWWiuALRgK5UxY1RWMd/rO8dT4ljaCl9f6AzTA=";
    };
    aarch64-linux = {
      suffix = "linux-arm64";
      hash = "sha256-l2AStKr2Gw/KUX5/DwMijwVJJhJvM4XHqadlhGLGEyk=";
    };
  }.${stdenv.hostPlatform.system} or (throw "Unsupported system for oh-my-pi: ${stdenv.hostPlatform.system}");

  bin = fetchurl {
    url = "https://github.com/can1357/oh-my-pi/releases/download/v${version}/omp-${arch.suffix}";
    inherit (arch) hash;
  };

  runtimeNativeLibraries = [
    stdenv.cc.cc.lib
  ] ++ lib.optional (stdenv.cc.cc ? libgcc) stdenv.cc.cc.libgcc;
in
stdenv.mkDerivation {
  pname = "omp";
  inherit version;

  dontUnpack = true;
  dontStrip = true;

  nativeBuildInputs = [
    autoPatchelfHook
    makeBinaryWrapper
  ];

  buildInputs = [ stdenv.cc.cc.lib ];

  installPhase = ''
    runHook preInstall
    install -Dm755 ${bin} "$out/bin/omp"
    runHook postInstall
  '';

  postFixup = ''
    wrapProgram "$out/bin/omp" \
      --set-default OMP_NATIVE_LIBRARY_PATH "${lib.makeLibraryPath runtimeNativeLibraries}"
  '';

  meta = {
    description = "Terminal-based coding agent with multi-model support (oh-my-pi)";
    homepage = "https://omp.sh";
    changelog = "https://github.com/can1357/oh-my-pi/releases/tag/v${version}";
    license = lib.licenses.mit;
    mainProgram = "omp";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
  };
}
