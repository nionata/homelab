# Short single-note door-open chime, synthesized with sox so no audio file is
# checked in. One C6 with a little of its 2nd harmonic, decaying over 0.6s. A
# 20ms fade-in and no upper harmonics keep it soft rather than sharp.
#
# The FLAC embeds a door-open icon as cover art. After a play, HA's mpd
# integration asks MPD for artwork. MPD first reads embedded art from the file
# (readpicture). Only when there is none does it probe for cover.* next to the
# file (albumart). Those probes lack the signature of HA's /media URL, so each
# one is logged as a failed login.
{
  runCommand,
  sox,
  flac,
  imagemagick,
  material-design-icons,
}:

runCommand "door-chime.flac"
  {
    nativeBuildInputs = [
      sox
      flac
      imagemagick
    ];
  }
  ''
    # The leading 0.3s of silence covers the codec waking from power save, which
    # can swallow the start of a sound.
    sox -n -r 48000 -c 1 chime.flac synth 0.6 sine 1046.5 sine 2093 \
      remix 1v0.85,2v0.15 fade h 0.02 0.6 0.55 pad 0.3 0 gain -n -1

    # mdi:door-open (U+F081C), white on HA blue. The glyph is written as raw
    # UTF-8 bytes because printf's \U escape needs a UTF-8 locale, which the
    # build sandbox lacks.
    printf '\xf3\xb0\xa0\x9c' > glyph.txt
    magick -background "#03a9f4" -fill white \
      -font ${material-design-icons}/share/fonts/truetype/materialdesignicons-webfont.ttf \
      -size 160x160 -gravity center label:@glyph.txt \
      -extent 256x256 -depth 8 door.png

    metaflac --import-picture-from=door.png chime.flac
    cp chime.flac $out
  ''
