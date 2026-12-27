image=$(mktemp --suffix=.png)
trap 'rm -f "$image"' EXIT
grim "$image"
echo "$image" | ocr | tts
