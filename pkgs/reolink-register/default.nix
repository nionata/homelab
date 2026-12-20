{ writers, python3Packages }:

writers.writePython3Bin "reolink-register" {
  libraries = [ python3Packages.reolink-aio ];
  flakeIgnore = [ "E501" ];
} (builtins.readFile ./reolink-register.py)
