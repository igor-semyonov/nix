image=$(mktemp --suffix=.png)
trap 'rm -f "$image"' EXIT
spectacle -nbro "$image"
echo "$image" | ocr | tts
