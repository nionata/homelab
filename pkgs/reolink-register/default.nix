{ writers, python3Packages }:

writers.writePython3Bin "reolink-register" {
  libraries = [ python3Packages.reolink-aio ];
} (builtins.readFile ./reolink-register.py)
