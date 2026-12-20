# The smart house's declarative HA YAML in one store dir, so automations.yaml's
# !include of door_classes.yaml resolves next to it.
{ lib }:

let
  root = ../modules/smart-house;
in
lib.fileset.toSource {
  inherit root;
  fileset = lib.fileset.unions [
    (root + "/automations.yaml")
    (root + "/door_classes.yaml")
    (root + "/scenes.yaml")
    (root + "/scripts.yaml")
  ];
}
