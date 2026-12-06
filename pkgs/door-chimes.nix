# Door chimes, synthesized with sox so no audio file is checked in. Outputs
# door-open.flac (falling E6 -> C6) and door-closed.flac (rising G5 -> C6).
# Both are two quick sine notes. The second starts 0.15s after the first.
#
# Each FLAC embeds a door icon as cover art. After a play, HA's mpd
# integration asks MPD for artwork. MPD first reads embedded art from the file
# (readpicture). Only when there is none does it probe for cover.* next to the
# file (albumart). Those probes lack the signature of HA's /media URL, so each
# one is logged as a failed login. See home-assistant/core#77997.
{
  runCommand,
  sox,
  flac,
  imagemagick,
  material-design-icons,
}:

runCommand "door-chimes"
  {
    nativeBuildInputs = [
      sox
      flac
      imagemagick
    ];
  }
  ''
    mkdir $out

    # chime <name> <first Hz> <second Hz> <icon glyph as UTF-8 bytes>
    chime() {
      sox -n -r 48000 -c 1 first.wav synth 0.5 sine "$2" fade h 0.02 0.5 0.46
      sox -n -r 48000 -c 1 second.wav synth 0.7 sine "$3" pad 0.15 0 fade h 0.02 0.7 0.644
      # The leading 0.3s of silence covers the codec waking from power save,
      # which can swallow the start of a sound.
      sox -m first.wav second.wav "$1.flac" pad 0.3 0 gain -n -1

      # MDI icon, white on HA blue. The glyph is passed as raw UTF-8 bytes
      # because printf's \U escape needs a UTF-8 locale, which the build
      # sandbox lacks.
      printf "$4" > glyph.txt
      magick -background "#03a9f4" -fill white \
        -font ${material-design-icons}/share/fonts/truetype/materialdesignicons-webfont.ttf \
        -size 160x160 -gravity center label:@glyph.txt \
        -extent 256x256 -depth 8 icon.png
      metaflac --import-picture-from=icon.png "$1.flac"

      cp "$1.flac" $out/
    }

    # mdi:door-open is U+F081C. mdi:door-closed is U+F081B.
    chime door-open 1318.5 1046.5 '\xf3\xb0\xa0\x9c'
    chime door-closed 783.99 1046.5 '\xf3\xb0\xa0\x9b'
  ''
