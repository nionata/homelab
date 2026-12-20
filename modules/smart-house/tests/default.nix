# Tests for the alarm in ../alarm.md. They run the host's alarm panel config,
# ../automations.yaml, and ../scripts.yaml in a test Home Assistant.
# ../default.nix adds them to the host's system.checks.
{
  runCommand,
  writeText,
  home-assistant,
  # services.home-assistant.config of the host under test
  haConfig,
  # ../automations.yaml and its includes, as the host loads them
  smartHouseYaml,
}:
let
  python = home-assistant.python3Packages.python.withPackages (
    ps:
    [
      ps.pytest
      ps.pytest-freezer
      ps.pytest-homeassistant-custom-component
    ]
    # ZHA's device triggers and the SNZB-01M quirk's button map
    ++ home-assistant.getPackages "zha" ps
  );

  alarmConfig = writeText "alarm-config.json" (
    builtins.toJSON { inherit (haConfig) alarm_control_panel; }
  );
in
# Unset in `nix develop`, where conftest.py reads the working tree
runCommand "smart-house-tests" { nativeBuildInputs = [ python ]; } ''
  export ALARM_CONFIG=${alarmConfig}
  export AUTOMATIONS=${smartHouseYaml}/automations.yaml
  export SCRIPTS=${smartHouseYaml}/scripts.yaml
  export HOME=$TMPDIR

  cp -r ${./.} tests
  chmod -R u+w tests
  cd tests
  pytest -p no:cacheprovider -v
  touch $out
''
