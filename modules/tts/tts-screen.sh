image=$(mktemp --suffix=.tif)
trap 'rm -f "$image" "$image.txt"' EXIT
spectacle -nbfo "$image"
tesseract -l eng "$image" "$image" # writes $image.txt
tts <"$image.txt"
