# Runs Home Assistant's check_config on the host's full generated config.
# ./default.nix adds it to the host's system.checks.
{
  lib,
  runCommand,
  # services.home-assistant of the host under test
  haCfg,
  configuration,
}:
let
  hass = haCfg.finalPackage;

  # `hass --script check_config` tries to pip-install colorlog, so
  # ./config_check.py calls check_config.run directly instead.
  python = hass.python3Packages.python.withPackages (ps: [
    (ps.toPythonModule hass)
    ps.colorlog
  ]);

  # UI-managed files that only exist on the host
  uiFiles = [
    "automations.yaml"
    "scenes.yaml"
    "scripts.yaml"
  ];
in
runCommand "ha-config-check" { nativeBuildInputs = [ python ]; } ''
  export HOME=$TMPDIR
  # The integrations' requirements, as the service gets them
  export PYTHONPATH=${hass.pythonPath}

  config=$TMPDIR/config
  mkdir -p $config
  touch ${lib.concatMapStringsSep " " (f: "$config/${f}") uiFiles}
  substitute ${configuration} $config/configuration.yaml \
    --replace-quiet ${lib.escapeShellArg "${haCfg.configDir}/"} "$config/"

  python ${./config_check.py} -c $config --fail-on-warnings
  touch $out
''
