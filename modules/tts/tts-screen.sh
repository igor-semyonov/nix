image=$(mktemp --suffix=.png)
trap 'rm -f "$image"' EXIT
spectacle -nbfo "$image"
echo "$image" | ocr | tts
