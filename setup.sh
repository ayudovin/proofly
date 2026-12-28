#!/bin/sh
# Installs llama.cpp (with Homebrew) and downloads the model, about 2.7 GB. Safe to run again.
set -e
FILE=Qwen3.5-4B-Q4_K_M.gguf
REVISION=e87f176479d0855a907a41277aca2f8ee7a09523
SHA256=00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4
DIR="$HOME/Library/Application Support/Proofly/models"

if [ ! -x /opt/homebrew/bin/llama-server ] && [ ! -x /usr/local/bin/llama-server ]; then
    command -v brew >/dev/null || { echo "Homebrew is required: https://brew.sh" >&2; exit 1; }
    brew install llama.cpp
fi

mkdir -p "$DIR"
if [ ! -f "$DIR/$FILE" ]; then
    echo "Downloading $FILE"
    curl -fL -C - -o "$DIR/$FILE.part" "https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/$REVISION/$FILE"
    echo "$SHA256  $DIR/$FILE.part" | shasum -a 256 -c - || {
        echo "Checksum mismatch. Delete the .part file in $DIR and try again." >&2
        exit 1
    }
    mv "$DIR/$FILE.part" "$DIR/$FILE"
fi
echo "Ready. Next: ./build.sh && open build/Proofly.app"
