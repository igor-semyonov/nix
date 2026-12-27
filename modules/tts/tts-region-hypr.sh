image=$(mktemp --suffix=.png)
trap 'rm -f "$image"' EXIT
# slurp exits non-zero on Esc, which ends the script before anything is spoken.
region=$(slurp)
grim -g "$region" "$image"
echo "$image" | ocr | tts
