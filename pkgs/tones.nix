# Notification tones, synthesized with sox so no audio file is checked in.
# HA sees the output as the media folder `tones`.
#
#   door-open.flac    falling E6 -> C6
#   door-closed.flac  rising G5 -> C6
#   arpeggio.flac     quick rising C6 -> E6 -> G6, not used by anything yet
#
# Each FLAC embeds an icon as cover art. After a play, HA's mpd integration
# asks MPD for artwork. MPD first reads embedded art from the file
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

runCommand "tones"
  {
    nativeBuildInputs = [
      sox
      flac
      imagemagick
    ];
  }
  ''
    mkdir $out

    # note <wav> <seconds> <fade-in seconds> <Hz> <delay seconds>
    # A sine that fades in, then fades out over most of its length. The fade is
    # applied after the delay padding, so a delayed note ends early and is
    # mostly fade-out. The chosen tones were tuned by ear with this shape.
    note() {
      sox -n -r 48000 -c 1 "$1" synth "$2" sine "$4" pad "$5" 0 \
        fade h "$3" "$2" "$(awk "BEGIN { print $2 * 0.92 }")"
    }

    # tone <name> <icon glyph as UTF-8 bytes> <wav>...
    tone() {
      name=$1
      glyph=$2
      shift 2
      if [ $# -gt 1 ]; then sox -m "$@" mix.wav; else cp "$1" mix.wav; fi
      # The leading 0.3s of silence covers the codec waking from power save,
      # which can swallow the start of a sound.
      sox mix.wav "$name.flac" pad 0.3 0 gain -n -1

      # MDI icon, white on HA blue. The glyph is passed as raw UTF-8 bytes
      # because printf's \U escape needs a UTF-8 locale, which the build
      # sandbox lacks.
      printf "$glyph" > glyph.txt
      magick -background "#03a9f4" -fill white \
        -font ${material-design-icons}/share/fonts/truetype/materialdesignicons-webfont.ttf \
        -size 160x160 -gravity center label:@glyph.txt \
        -extent 256x256 -depth 8 icon.png
      metaflac --import-picture-from=icon.png "$name.flac"

      cp "$name.flac" $out/
      rm -f ./*.wav
    }

    # Icons: mdi:door-open U+F081C, mdi:door-closed U+F081B, mdi:bell-ring U+F009E

    note a.wav 0.5 0.02 1318.5 0
    note b.wav 0.7 0.02 1046.5 0.15
    tone door-open '\xf3\xb0\xa0\x9c' a.wav b.wav

    note a.wav 0.5 0.02 783.99 0
    note b.wav 0.7 0.02 1046.5 0.15
    tone door-closed '\xf3\xb0\xa0\x9b' a.wav b.wav

    note a.wav 0.4 0.01 1046.5 0
    note b.wav 0.4 0.01 1318.5 0.09
    note c.wav 0.6 0.01 1568 0.18
    tone arpeggio '\xf3\xb0\x82\x9e' a.wav b.wav c.wav
  ''
