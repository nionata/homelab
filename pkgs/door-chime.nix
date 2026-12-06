# Short single-note door-open chime, synthesized with sox so no audio file is
# checked in. One C6 with a little of its 2nd harmonic, decaying over 0.6s. A
# 20ms fade-in and no upper harmonics keep it soft rather than sharp.
{ runCommand, sox }:

runCommand "door-chime.flac" { nativeBuildInputs = [ sox ]; } ''
  # The leading 0.3s of silence covers the codec waking from power save, which
  # can swallow the start of a sound.
  sox -n -r 48000 -c 1 $out synth 0.6 sine 1046.5 sine 2093 \
    remix 1v0.85,2v0.15 fade h 0.02 0.6 0.55 pad 0.3 0 gain -n -1
''
