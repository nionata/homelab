# Tests for the alarm in ../alarm.md. They run the repo's alarm config in a test
# Home Assistant: the panel and sensor groups as the host renders them, plus
# ../automations.yaml and ../scripts.yaml. ../default.nix adds them to the
# host's system.checks.
{
  runCommand,
  writeText,
  home-assistant,
  # services.home-assistant.config of the host under test
  haConfig,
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
    builtins.toJSON { inherit (haConfig) alarm_control_panel binary_sensor; }
  );
in
# In `nix develop` on this derivation none of these variables are set, and
# conftest.py reads the working tree instead.
runCommand "smart-house-tests" { nativeBuildInputs = [ python ]; } ''
  export ALARM_CONFIG=${alarmConfig}
  export AUTOMATIONS=${../automations.yaml}
  export SCRIPTS=${../scripts.yaml}
  export HOME=$TMPDIR

  cp -r ${./.} tests
  chmod -R u+w tests
  cd tests
  pytest -p no:cacheprovider -v
  touch $out
''
